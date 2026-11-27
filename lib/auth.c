/* Non-blocking password authentication helper for ht-shell lock screen.
 * Spawns unix_chkpwd directly via pipe (password never appears in argv or shell).
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <pwd.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#include <lua.h>
#include <lauxlib.h>

static const char *find_chkpwd(void) {
    static const char *candidates[] = {
        "/run/wrappers/bin/unix_chkpwd",
        "/sbin/unix_chkpwd",
        "/usr/sbin/unix_chkpwd",
        "/usr/bin/unix_chkpwd",
        NULL
    };
    for (int i = 0; candidates[i]; i++) {
        if (access(candidates[i], X_OK) == 0)
            return candidates[i];
    }
    return NULL;
}

static const char *current_username(void) {
    struct passwd *pw = getpwuid(geteuid());
    if (pw && pw->pw_name && pw->pw_name[0])
        return pw->pw_name;
    const char *env = getenv("USER");
    if (env && env[0])
        return env;
    return NULL;
}

static int l_available(lua_State *L) {
    lua_pushboolean(L, find_chkpwd() != NULL && current_username() != NULL);
    return 1;
}

/* auth.start(password) -> pid | nil, err */
static int l_start(lua_State *L) {
    size_t pw_len = 0;
    const char *pw = luaL_checklstring(L, 1, &pw_len);

    const char *chkpwd = find_chkpwd();
    if (!chkpwd) {
        lua_pushnil(L);
        lua_pushliteral(L, "unix_chkpwd not found");
        return 2;
    }

    const char *user = current_username();
    if (!user) {
        lua_pushnil(L);
        lua_pushliteral(L, "could not determine username");
        return 2;
    }

    int pfd[2];
    if (pipe2(pfd, O_CLOEXEC) < 0) {
        lua_pushnil(L);
        lua_pushstring(L, strerror(errno));
        return 2;
    }

    pid_t pid = fork();
    if (pid < 0) {
        int e = errno;
        close(pfd[0]);
        close(pfd[1]);
        lua_pushnil(L);
        lua_pushstring(L, strerror(e));
        return 2;
    }

    if (pid == 0) {
        /* Child: wire pipe read end to stdin, silence stdout/stderr, exec unix_chkpwd. */
        close(pfd[1]);
        if (dup2(pfd[0], STDIN_FILENO) < 0)
            _exit(127);
        close(pfd[0]);

        int devnull = open("/dev/null", O_WRONLY);
        if (devnull >= 0) {
            dup2(devnull, STDOUT_FILENO);
            dup2(devnull, STDERR_FILENO);
            if (devnull > 2) close(devnull);
        }

        execl(chkpwd, "unix_chkpwd", user, "nullok", (char *)NULL);
        _exit(127);
    }

    /* Parent: write password + NUL terminator, then close pipe so child gets EOF. */
    close(pfd[0]);

    size_t total = pw_len + 1;
    char *buf = (char *)malloc(total);
    if (buf) {
        if (pw_len > 0) memcpy(buf, pw, pw_len);
        buf[pw_len] = '\0';

        size_t sent = 0;
        while (sent < total) {
            ssize_t n = write(pfd[1], buf + sent, total - sent);
            if (n < 0) {
                if (errno == EINTR) continue;
                break;
            }
            if (n == 0) break;
            sent += (size_t)n;
        }
        explicit_bzero(buf, total);
        free(buf);
    }
    close(pfd[1]);

    lua_pushinteger(L, (lua_Integer)pid);
    return 1;
}

/* auth.poll(pid) -> "pending" | "ok" | "fail" */
static int l_poll(lua_State *L) {
    pid_t pid = (pid_t)luaL_checkinteger(L, 1);
    if (pid <= 0) {
        lua_pushliteral(L, "fail");
        return 1;
    }
    int status = 0;
    pid_t r;
    do {
        r = waitpid(pid, &status, WNOHANG);
    } while (r < 0 && errno == EINTR);

    if (r == 0) {
        lua_pushliteral(L, "pending");
        return 1;
    }
    if (r == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0) {
        lua_pushliteral(L, "ok");
        return 1;
    }
    lua_pushliteral(L, "fail");
    return 1;
}

/* auth.cancel(pid) */
static int l_cancel(lua_State *L) {
    pid_t pid = (pid_t)luaL_checkinteger(L, 1);
    if (pid > 0) {
        kill(pid, SIGTERM);
        waitpid(pid, NULL, WNOHANG);
    }
    return 0;
}

static const luaL_Reg auth_funcs[] = {
    { "available", l_available },
    { "start",     l_start },
    { "poll",      l_poll },
    { "cancel",    l_cancel },
    { NULL,        NULL }
};

int luaopen_auth(lua_State *L) {
    luaL_newlib(L, auth_funcs);
    return 1;
}
