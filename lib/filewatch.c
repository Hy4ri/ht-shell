/* Nonblocking inotify watches for atomically replaced runtime files. */
#include <errno.h>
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
    int *fd = lua_newuserdatauv(L, sizeof(*fd), 0);
    luaL_setmetatable(L, WATCH);
    *fd = inotify_init1(IN_NONBLOCK | IN_CLOEXEC);
    if (*fd < 0) return luaL_fileresult(L, 0, dir);
    if (inotify_add_watch(*fd, dir, IN_ONLYDIR | IN_MOVED_TO | IN_MOVED_FROM
                         | IN_DELETE | IN_DELETE_SELF | IN_MOVE_SELF) < 0) {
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

int luaopen_filewatch(lua_State *L) {
    luaL_newmetatable(L, WATCH);
    lua_pushcfunction(L, l_close);
    lua_setfield(L, -2, "__gc");
    lua_pop(L, 1);
    const luaL_Reg funcs[] = {
        { "open", l_open }, { "close", l_close }, { "drain", l_drain },
        { NULL, NULL },
    };
    luaL_newlib(L, funcs);
    return 1;
}
