#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include <lua.h>
#include <lauxlib.h>

#define HANDLE "ht-shell.subprocess"
#define MAX_ARGS 128
#define CHUNK_SIZE 32768

extern char **environ;

typedef struct {
    pid_t pid;
    int fd;
    int status;
} Process;

static void close_pipe(Process *p) {
    if (p->fd >= 0) close(p->fd);
    p->fd = -1;
}

static int terminate(Process *p) {
    close_pipe(p);
    if (p->pid > 0) {
        /* The direct child stays unreaped until poll(), so its PID cannot be reused. */
        if (kill(-p->pid, SIGKILL) < 0 && errno != ESRCH) return errno;
    }
    return 0;
}

static int fail(lua_State *L, int err) {
    lua_pushnil(L);
    lua_pushstring(L, strerror(err));
    return 2;
}

static int l_spawn(lua_State *L) {
    luaL_checktype(L, 1, LUA_TTABLE);
    lua_Integer count = luaL_len(L, 1);
    luaL_argcheck(L, count > 0 && count <= MAX_ARGS, 1, "invalid argument count");
    luaL_checkstack(L, (int)count + 2, "subprocess arguments");
    char *argv[MAX_ARGS + 1];
    for (lua_Integer i = 0; i < count; ++i) {
        size_t len;
        lua_rawgeti(L, 1, i + 1);
        const char *arg = luaL_checklstring(L, -1, &len);
        luaL_argcheck(L, !memchr(arg, '\0', len), 1, "argument contains NUL");
        argv[i] = (char *)arg;
    }
    argv[count] = NULL;
    Process *p = lua_newuserdatauv(L, sizeof(*p), 0);
    *p = (Process){ .pid = -1, .fd = -1, .status = -1 };
    luaL_setmetatable(L, HANDLE);

    int fds[2];
    if (pipe2(fds, O_CLOEXEC) < 0) return fail(L, errno);

    /* Keep both ends above stdio, even when the shell was launched without it. */
    int err = 0;
    for (int i = 0; i < 2; ++i) {
        if (fds[i] <= STDERR_FILENO) {
            int fd = fcntl(fds[i], F_DUPFD_CLOEXEC, STDERR_FILENO + 1);
            if (fd < 0) { err = errno; goto pipes; }
            close(fds[i]);
            fds[i] = fd;
        }
    }
    if (fcntl(fds[0], F_SETFL, O_NONBLOCK) < 0) { err = errno; goto pipes; }

    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attr;
    if ((err = posix_spawn_file_actions_init(&actions))) goto pipes;
    if ((err = posix_spawnattr_init(&attr))) goto actions;
    sigset_t empty, defaults;
    sigemptyset(&empty);
    sigemptyset(&defaults);
    sigaddset(&defaults, SIGPIPE);
    if (!(err = posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)) &&
        !(err = posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)) &&
        !(err = posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO)) &&
        !(err = posix_spawn_file_actions_addclosefrom_np(&actions, STDERR_FILENO + 1)) &&
        !(err = posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK |
                                             POSIX_SPAWN_SETSIGDEF)) &&
        !(err = posix_spawnattr_setpgroup(&attr, 0)) &&
        !(err = posix_spawnattr_setsigmask(&attr, &empty)) &&
        !(err = posix_spawnattr_setsigdefault(&attr, &defaults))) {
        pid_t pid;
        err = posix_spawnp(&pid, argv[0], &actions, &attr, argv, environ);
        if (!err) p->pid = pid;
    }
    posix_spawnattr_destroy(&attr);
actions:
    posix_spawn_file_actions_destroy(&actions);
pipes:
    close(fds[1]);
    if (err) {
        close(fds[0]);
        return fail(L, err);
    }
    p->fd = fds[0];
    return 1;
}

static int l_read(lua_State *L) {
    Process *p = luaL_checkudata(L, 1, HANDLE);
    lua_Integer limit = luaL_checkinteger(L, 2);
    luaL_argcheck(L, limit > 0 && limit <= CHUNK_SIZE, 2, "invalid read size");
    if (p->fd < 0) { lua_pushliteral(L, ""); return 1; }
    char buffer[CHUNK_SIZE];
    ssize_t n;
    do { n = read(p->fd, buffer, (size_t)limit); } while (n < 0 && errno == EINTR);
    if (n < 0) {
        if (errno != EAGAIN && errno != EWOULDBLOCK) return fail(L, errno);
        lua_pushboolean(L, 0);
    } else {
        if (!n) close_pipe(p);
        lua_pushlstring(L, buffer, (size_t)n);
    }
    return 1;
}

static int l_poll(lua_State *L) {
    Process *p = luaL_checkudata(L, 1, HANDLE);
    if (p->pid > 0) {
        int status;
        pid_t result;
        do { result = waitpid(p->pid, &status, WNOHANG); } while (result < 0 && errno == EINTR);
        if (result == 0) { lua_pushboolean(L, 0); return 1; }
        p->pid = -1;
        if (result < 0) return fail(L, errno);
        p->status = WIFEXITED(status) ? WEXITSTATUS(status) : (WIFSIGNALED(status) ? -WTERMSIG(status) : -1);
    }
    lua_pushinteger(L, p->status);
    return 1;
}

static int l_kill(lua_State *L) {
    Process *p = luaL_checkudata(L, 1, HANDLE);
    int err = terminate(p);
    if (err) return fail(L, err);
    return 0;
}

static int l_gc(lua_State *L) {
    Process *p = luaL_checkudata(L, 1, HANDLE);
    terminate(p);
    if (p->pid > 0) waitpid(p->pid, NULL, WNOHANG);
    return 0;
}

/* Raw stdout fd for long-lived children attached via backend:add_fd.
 * Ownership stays with the Process userdata; callers must not close it. */
static int l_fd(lua_State *L) {
    Process *p = luaL_checkudata(L, 1, HANDLE);
    lua_pushinteger(L, p->fd);
    return 1;
}

static int l_now(lua_State *L) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) < 0) return luaL_error(L, "monotonic clock unavailable");
    lua_pushinteger(L, (lua_Integer)ts.tv_sec * 1000 + ts.tv_nsec / 1000000);
    return 1;
}

int luaopen_subprocess(lua_State *L) {
    luaL_newmetatable(L, HANDLE);
    lua_pushcfunction(L, l_gc);
    lua_setfield(L, -2, "__gc");
    lua_pop(L, 1);
    const luaL_Reg funcs[] = {
        {"spawn", l_spawn}, {"read", l_read}, {"poll", l_poll}, {"kill", l_kill}, {"now", l_now}, {"fd", l_fd}, {NULL, NULL},
    };
    luaL_newlib(L, funcs);
    return 1;
}
