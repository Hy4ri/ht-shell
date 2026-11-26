/* Minimal Unix domain socket + poll module for Lua 5.5 (ht-shell D-Bus). */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stddef.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#include <lua.h>
#include <lauxlib.h>

static int l_connect(lua_State *L) {
    size_t len = 0;
    const char *path = luaL_checklstring(L, 1, &len);
    int abstract = lua_toboolean(L, 2);

    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) {
        lua_pushnil(L);
        lua_pushstring(L, strerror(errno));
        return 2;
    }

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;

    socklen_t addrlen;
    if (abstract) {
        if (len + 1 > sizeof(addr.sun_path)) {
            close(fd);
            lua_pushnil(L);
            lua_pushliteral(L, "abstract socket name too long");
            return 2;
        }
        addr.sun_path[0] = '\0';
        memcpy(addr.sun_path + 1, path, len);
        addrlen = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + 1 + len);
    } else {
        if (len >= sizeof(addr.sun_path)) {
            close(fd);
            lua_pushnil(L);
            lua_pushliteral(L, "socket path too long");
            return 2;
        }
        memcpy(addr.sun_path, path, len);
        addr.sun_path[len] = '\0';
        addrlen = (socklen_t)(offsetof(struct sockaddr_un, sun_path) + len + 1);
    }

    if (connect(fd, (struct sockaddr *)&addr, addrlen) < 0) {
        int e = errno;
        close(fd);
        lua_pushnil(L);
        lua_pushstring(L, strerror(e));
        return 2;
    }

    lua_pushinteger(L, fd);
    return 1;
}

static int l_set_nonblock(lua_State *L) {
    int fd = (int)luaL_checkinteger(L, 1);
    int nb = lua_toboolean(L, 2);
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags < 0) {
        lua_pushboolean(L, 0);
        return 1;
    }
    if (nb) flags |= O_NONBLOCK;
    else flags &= ~O_NONBLOCK;
    lua_pushboolean(L, fcntl(fd, F_SETFL, flags) == 0);
    return 1;
}

static int l_send(lua_State *L) {
    int fd = (int)luaL_checkinteger(L, 1);
    size_t len = 0;
    const char *data = luaL_checklstring(L, 2, &len);
    size_t total = 0;
    while (total < len) {
        ssize_t n = send(fd, data + total, len - total, MSG_NOSIGNAL);
        if (n < 0) {
            if (errno == EINTR) continue;
            if (errno == EAGAIN || errno == EWOULDBLOCK) {
                struct pollfd pfd = { .fd = fd, .events = POLLOUT };
                if (poll(&pfd, 1, 1000) > 0) continue;
            }
            lua_pushnil(L);
            lua_pushstring(L, strerror(errno));
            return 2;
        }
        if (n == 0) break;
        total += (size_t)n;
    }
    lua_pushinteger(L, (lua_Integer)total);
    return 1;
}

static int l_recv(lua_State *L) {
    int fd = (int)luaL_checkinteger(L, 1);
    lua_Integer maxn = luaL_optinteger(L, 2, 65536);
    if (maxn < 1) maxn = 1;
    if (maxn > 1048576) maxn = 1048576;

    luaL_Buffer b;
    char *buf = luaL_buffinitsize(L, &b, (size_t)maxn);
    ssize_t n;
    do {
        n = recv(fd, buf, (size_t)maxn, 0);
    } while (n < 0 && errno == EINTR);

    if (n < 0) {
        if (errno == EAGAIN || errno == EWOULDBLOCK) {
            lua_pushnil(L);
            lua_pushliteral(L, "EAGAIN");
            return 2;
        }
        lua_pushnil(L);
        lua_pushstring(L, strerror(errno));
        return 2;
    }
    luaL_pushresultsize(&b, (size_t)n);
    return 1;
}

static int l_poll_read(lua_State *L) {
    int fd = (int)luaL_checkinteger(L, 1);
    int timeout_ms = (int)luaL_optinteger(L, 2, 0);
    struct pollfd pfd = { .fd = fd, .events = POLLIN };
    int r;
    do {
        r = poll(&pfd, 1, timeout_ms);
    } while (r < 0 && errno == EINTR);
    lua_pushboolean(L, r > 0 && (pfd.revents & (POLLIN | POLLHUP | POLLERR)));
    return 1;
}

static int l_close(lua_State *L) {
    int fd = (int)luaL_checkinteger(L, 1);
    if (fd >= 0) close(fd);
    return 0;
}

static int l_geteuid(lua_State *L) {
    lua_pushinteger(L, (lua_Integer)geteuid());
    return 1;
}

static int l_getpid(lua_State *L) {
    lua_pushinteger(L, (lua_Integer)getpid());
    return 1;
}

static const luaL_Reg funcs[] = {
    { "connect",      l_connect },
    { "set_nonblock", l_set_nonblock },
    { "send",         l_send },
    { "recv",         l_recv },
    { "poll_read",    l_poll_read },
    { "close",        l_close },
    { "geteuid",      l_geteuid },
    { "getpid",       l_getpid },
    { NULL,           NULL },
};

int luaopen_unixsock(lua_State *L) {
    luaL_newlib(L, funcs);
    return 1;
}
