#define _POSIX_C_SOURCE 200809L
/* Small Linux filesystem helpers for runtime files and sysfs discovery. */
#include <dirent.h>
#include <errno.h>
#include <limits.h>
#include <string.h>
#include <sys/inotify.h>
#include <unistd.h>

#include <lua.h>
#include <lauxlib.h>

#define WATCH "ht-shell.filewatch"

static int l_close(lua_State *L) {
    int *fd = luaL_checkudata(L, 1, WATCH);
    if (*fd >= 0) {
        close(*fd);
        *fd = -1;
    }
    return 0;
}

static int l_open(lua_State *L) {
    const char *dir = luaL_checkstring(L, 1);
    const int trigger_events = lua_toboolean(L, 2);
    int *fd = lua_newuserdatauv(L, sizeof(*fd), 0);
    luaL_setmetatable(L, WATCH);
    *fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (*fd < 0) return luaL_fileresult(L, 0, dir);
    /* Triggers are consumed on close/rename. Snapshot readers also watch
     * for deletes, but do not need to wake for arbitrary file writes. */
    unsigned int mask = IN_ONLYDIR | IN_MOVED_TO | IN_DELETE_SELF | IN_MOVE_SELF;
    mask |= trigger_events ? IN_CLOSE_WRITE : (IN_MOVED_FROM | IN_DELETE);
    if (inotify_add_watch(*fd, dir, mask) < 0) {
        int saved = errno;
        close(*fd);
        *fd = -1;
        errno = saved;
        return luaL_fileresult(L, 0, dir);
    }
    lua_pushinteger(L, *fd);
    return 2;
}

/* Return changed, or nil on watch loss. Overflow invalidates the snapshot
 * even if we didn't see its name. One batch bounds work per loop iteration. */
static int l_drain(lua_State *L) {
    int *fd = luaL_checkudata(L, 1, WATCH);
    const char *name = luaL_checkstring(L, 2);
    _Alignas(struct inotify_event) char buf[4096];
    ssize_t len;
    do {
        len = read(*fd, buf, sizeof(buf));
    } while (len < 0 && errno == EINTR);
    if (len == 0 || (len < 0 && errno != EAGAIN)) {
        lua_pushnil(L);
        return 1;
    }

    int changed = 0;
    for (ssize_t i = 0; i < len;) {
        const struct inotify_event *event = (const void *)(buf + i);
        if (event->mask & (IN_IGNORED | IN_MOVE_SELF | IN_DELETE_SELF | IN_UNMOUNT)) {
            lua_pushnil(L);
            return 1;
        }
        if (event->mask & IN_Q_OVERFLOW) changed = 1;
        if (event->len && strcmp(name, event->name) == 0) changed = 1;
        i += sizeof(*event) + event->len;
    }
    lua_pushboolean(L, changed);
    return 1;
}

/* Return (events_table, overflow), or nil on watch loss.
 * One batch bounds work per loop iteration. */
static int l_drain_events(lua_State *L) {
    int *fd = luaL_checkudata(L, 1, WATCH);
    _Alignas(struct inotify_event) char buf[4096];
    ssize_t len;
    do {
        len = read(*fd, buf, sizeof(buf));
    } while (len < 0 && errno == EINTR);
    if (len == 0 || (len < 0 && errno != EAGAIN)) {
        lua_pushnil(L);
        return 1;
    }

    lua_newtable(L);
    int n = 0;
    int overflow = 0;
    for (ssize_t i = 0; i < len;) {
        const struct inotify_event *event = (const void *)(buf + i);
        if (event->mask & (IN_IGNORED | IN_MOVE_SELF | IN_DELETE_SELF | IN_UNMOUNT)) {
            lua_pushnil(L);
            return 1;
        }
        if (event->mask & IN_Q_OVERFLOW) overflow = 1;
        if (event->len && (event->mask & (IN_CLOSE_WRITE | IN_MOVED_TO))) {
            lua_pushstring(L, event->name);
            lua_rawseti(L, -2, ++n);
        }
        i += sizeof(*event) + event->len;
    }
    lua_pushboolean(L, overflow);
    return 2;
}

static int l_list_dir(lua_State *L) {
    const char *path = luaL_checkstring(L, 1);
    lua_newtable(L);
    DIR *dir = opendir(path);
    if (!dir) return luaL_fileresult(L, 0, path);
    int n = 0, err;
    for (;;) {
        errno = 0;
        struct dirent *entry = readdir(dir);
        if (!entry) { err = errno; break; }
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) continue;
        lua_pushstring(L, entry->d_name);
        lua_rawseti(L, -2, ++n);
    }
    closedir(dir);
    if (err) { errno = err; return luaL_fileresult(L, 0, path); }
    return 1;
}

static int l_read_link(lua_State *L) {
    const char *path = luaL_checkstring(L, 1);
    char target[PATH_MAX];
    ssize_t n = readlink(path, target, sizeof(target));
    if (n < 0) return luaL_fileresult(L, 0, path);
    if ((size_t)n == sizeof(target)) { errno = ENAMETOOLONG; return luaL_fileresult(L, 0, path); }
    lua_pushlstring(L, target, (size_t)n);
    return 1;
}

int luaopen_filewatch(lua_State *L) {
    luaL_newmetatable(L, WATCH);
    lua_pushcfunction(L, l_close);
    lua_setfield(L, -2, "__gc");
    lua_pop(L, 1);
    const luaL_Reg funcs[] = {
        { "open", l_open }, { "close", l_close },
        { "drain", l_drain }, { "drain_events", l_drain_events },
        { "list_dir", l_list_dir }, { "read_link", l_read_link },
        { NULL, NULL },
    };
    luaL_newlib(L, funcs);
    return 1;
}
