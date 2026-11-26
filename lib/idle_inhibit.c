/* Native Wayland zwp_idle_inhibit_manager_v1 + systemd-inhibit helper for ht-shell (Lua 5.5).
 * Compiles with only Lua headers and -ldl (resolves libwayland-client from the host process). */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>

#include <lua.h>
#include <lauxlib.h>

/* Minimal stable Wayland client ABI declarations (since Wayland 1.0 / 1.20). */
struct wl_display;
struct wl_proxy;
struct wl_interface;

struct wl_message {
    const char *name;
    const char *signature;
    const struct wl_interface **types;
};

struct wl_interface {
    const char *name;
    int version;
    int method_count;
    const struct wl_message *methods;
    int event_count;
    const struct wl_message *events;
};

struct wl_registry_listener_min {
    void (*global)(void *data, struct wl_proxy *registry, uint32_t name,
                   const char *interface, uint32_t version);
    void (*global_remove)(void *data, struct wl_proxy *registry, uint32_t name);
};

#define WL_MARSHAL_FLAG_DESTROY (1u << 0)

typedef struct wl_display *(*fn_wl_display_connect)(const char *);
typedef void (*fn_wl_display_disconnect)(struct wl_display *);
typedef int (*fn_wl_display_roundtrip)(struct wl_display *);
typedef int (*fn_wl_display_flush)(struct wl_display *);
typedef struct wl_proxy *(*fn_wl_proxy_marshal_flags)(
    struct wl_proxy *, uint32_t, const struct wl_interface *, uint32_t, uint32_t, ...);
typedef int (*fn_wl_proxy_add_listener)(struct wl_proxy *, void (**)(void), void *);
typedef void (*fn_wl_proxy_destroy)(struct wl_proxy *);
typedef uint32_t (*fn_wl_proxy_get_version)(struct wl_proxy *);

static struct {
    int loaded;
    void *dl;
    fn_wl_display_connect display_connect;
    fn_wl_display_disconnect display_disconnect;
    fn_wl_display_roundtrip display_roundtrip;
    fn_wl_display_flush display_flush;
    fn_wl_proxy_marshal_flags proxy_marshal_flags;
    fn_wl_proxy_add_listener proxy_add_listener;
    fn_wl_proxy_destroy proxy_destroy;
    fn_wl_proxy_get_version proxy_get_version;
    const struct wl_interface *registry_interface;
    const struct wl_interface *compositor_interface;
    const struct wl_interface *surface_interface;
} wl;

/* zwp_idle_inhibit_manager_v1 & zwp_idle_inhibitor_v1 protocol descriptors */
static const struct wl_interface zwp_idle_inhibitor_v1_iface;
static const struct wl_interface *create_inhibitor_types[2] = {
    &zwp_idle_inhibitor_v1_iface,
    NULL /* populated at runtime with wl_surface_interface */
};

static const struct wl_message idle_mgr_requests[2] = {
    { "destroy", "", NULL },
    { "create_inhibitor", "no", create_inhibitor_types },
};

static const struct wl_interface zwp_idle_inhibit_manager_v1_iface = {
    "zwp_idle_inhibit_manager_v1", 1,
    2, idle_mgr_requests,
    0, NULL,
};

static const struct wl_message idle_inh_requests[1] = {
    { "destroy", "", NULL },
};

static const struct wl_interface zwp_idle_inhibitor_v1_iface = {
    "zwp_idle_inhibitor_v1", 1,
    1, idle_inh_requests,
    0, NULL,
};

static void *resolve_sym(const char *name) {
    void *sym = dlsym(RTLD_DEFAULT, name);
    if (!sym && wl.dl) sym = dlsym(wl.dl, name);
    return sym;
}

static int ensure_wayland_syms(void) {
    if (wl.loaded > 0) return 1;
    if (wl.loaded < 0) return 0;

    if (!dlsym(RTLD_DEFAULT, "wl_display_connect")) {
        wl.dl = dlopen("libwayland-client.so.0", RTLD_LAZY | RTLD_LOCAL);
    }

    wl.display_connect = (fn_wl_display_connect)resolve_sym("wl_display_connect");
    wl.display_disconnect = (fn_wl_display_disconnect)resolve_sym("wl_display_disconnect");
    wl.display_roundtrip = (fn_wl_display_roundtrip)resolve_sym("wl_display_roundtrip");
    wl.display_flush = (fn_wl_display_flush)resolve_sym("wl_display_flush");
    wl.proxy_marshal_flags = (fn_wl_proxy_marshal_flags)resolve_sym("wl_proxy_marshal_flags");
    wl.proxy_add_listener = (fn_wl_proxy_add_listener)resolve_sym("wl_proxy_add_listener");
    wl.proxy_destroy = (fn_wl_proxy_destroy)resolve_sym("wl_proxy_destroy");
    wl.proxy_get_version = (fn_wl_proxy_get_version)resolve_sym("wl_proxy_get_version");
    wl.registry_interface = (const struct wl_interface *)resolve_sym("wl_registry_interface");
    wl.compositor_interface = (const struct wl_interface *)resolve_sym("wl_compositor_interface");
    wl.surface_interface = (const struct wl_interface *)resolve_sym("wl_surface_interface");

    if (!wl.display_connect || !wl.display_disconnect || !wl.display_roundtrip ||
        !wl.display_flush || !wl.proxy_marshal_flags || !wl.proxy_add_listener ||
        !wl.proxy_destroy || !wl.proxy_get_version || !wl.registry_interface ||
        !wl.compositor_interface || !wl.surface_interface) {
        wl.loaded = -1;
        return 0;
    }

    create_inhibitor_types[1] = wl.surface_interface;
    wl.loaded = 1;
    return 1;
}

/* Active inhibitor state */
static struct wl_display *g_display = NULL;
static struct wl_proxy *g_registry = NULL;
static struct wl_proxy *g_compositor = NULL;
static struct wl_proxy *g_idle_mgr = NULL;
static struct wl_proxy *g_surface = NULL;
static struct wl_proxy *g_inhibitor = NULL;

static pid_t g_logind_pid = -1;
static int g_logind_pipe = -1;

static void registry_global(void *data, struct wl_proxy *registry, uint32_t name,
                            const char *interface, uint32_t version) {
    (void)data;
    if (strcmp(interface, "wl_compositor") == 0 && !g_compositor) {
        uint32_t v = version < 4 ? version : 4;
        g_compositor = wl.proxy_marshal_flags(
            registry, 0 /* wl_registry.bind */, wl.compositor_interface, v, 0,
            name, wl.compositor_interface->name, v, NULL);
    } else if (strcmp(interface, "zwp_idle_inhibit_manager_v1") == 0 && !g_idle_mgr) {
        uint32_t v = version < 1 ? version : 1;
        g_idle_mgr = wl.proxy_marshal_flags(
            registry, 0 /* wl_registry.bind */, &zwp_idle_inhibit_manager_v1_iface, v, 0,
            name, zwp_idle_inhibit_manager_v1_iface.name, v, NULL);
    }
}

static void registry_global_remove(void *data, struct wl_proxy *registry, uint32_t name) {
    (void)data;
    (void)registry;
    (void)name;
}

static const struct wl_registry_listener_min g_reg_listener = {
    registry_global,
    registry_global_remove,
};

static void wayland_release(void) {
    if (!wl.loaded || wl.loaded < 0) return;
    if (g_inhibitor) {
        wl.proxy_marshal_flags(g_inhibitor, 0 /* destroy */, NULL,
                               wl.proxy_get_version(g_inhibitor), WL_MARSHAL_FLAG_DESTROY);
        g_inhibitor = NULL;
    }
    if (g_surface) {
        wl.proxy_marshal_flags(g_surface, 0 /* destroy */, NULL,
                               wl.proxy_get_version(g_surface), WL_MARSHAL_FLAG_DESTROY);
        g_surface = NULL;
    }
    if (g_idle_mgr) {
        wl.proxy_marshal_flags(g_idle_mgr, 0 /* destroy */, NULL,
                               wl.proxy_get_version(g_idle_mgr), WL_MARSHAL_FLAG_DESTROY);
        g_idle_mgr = NULL;
    }
    if (g_compositor) {
        wl.proxy_destroy(g_compositor);
        g_compositor = NULL;
    }
    if (g_registry) {
        wl.proxy_destroy(g_registry);
        g_registry = NULL;
    }
    if (g_display) {
        wl.display_flush(g_display);
        wl.display_disconnect(g_display);
        g_display = NULL;
    }
}

static int wayland_acquire(const char **err_out) {
    if (g_inhibitor) return 1;
    if (!ensure_wayland_syms()) {
        if (err_out) *err_out = "libwayland-client symbols unavailable";
        return 0;
    }

    g_display = wl.display_connect(NULL);
    if (!g_display) {
        if (err_out) *err_out = "wl_display_connect failed";
        return 0;
    }

    g_registry = wl.proxy_marshal_flags(
        (struct wl_proxy *)g_display, 1 /* wl_display.get_registry */,
        wl.registry_interface, 1, 0, NULL);
    if (!g_registry) {
        wayland_release();
        if (err_out) *err_out = "wl_display_get_registry failed";
        return 0;
    }

    wl.proxy_add_listener(g_registry, (void (**)(void))&g_reg_listener, NULL);
    if (wl.display_roundtrip(g_display) < 0) {
        wayland_release();
        if (err_out) *err_out = "wl_display_roundtrip failed";
        return 0;
    }

    if (!g_compositor || !g_idle_mgr) {
        wayland_release();
        if (err_out) *err_out = "zwp_idle_inhibit_manager_v1 not advertised";
        return 0;
    }

    g_surface = wl.proxy_marshal_flags(
        g_compositor, 0 /* wl_compositor.create_surface */,
        wl.surface_interface, wl.proxy_get_version(g_compositor), 0, NULL);
    if (!g_surface) {
        wayland_release();
        if (err_out) *err_out = "wl_compositor_create_surface failed";
        return 0;
    }

    g_inhibitor = wl.proxy_marshal_flags(
        g_idle_mgr, 1 /* create_inhibitor */,
        &zwp_idle_inhibitor_v1_iface, wl.proxy_get_version(g_idle_mgr), 0,
        NULL, g_surface);
    if (!g_inhibitor) {
        wayland_release();
        if (err_out) *err_out = "zwp_idle_inhibit_manager_v1_create_inhibitor failed";
        return 0;
    }

    if (wl.display_roundtrip(g_display) < 0) {
        wayland_release();
        if (err_out) *err_out = "wl_display_roundtrip after create_inhibitor failed";
        return 0;
    }

    return 1;
}

static void logind_reap_nonblock(void) {
    if (g_logind_pid <= 0) return;
    int status = 0;
    pid_t r = waitpid(g_logind_pid, &status, WNOHANG);
    if (r == g_logind_pid || (r < 0 && errno == ECHILD)) {
        g_logind_pid = -1;
        if (g_logind_pipe >= 0) {
            close(g_logind_pipe);
            g_logind_pipe = -1;
        }
    }
}

static void logind_release(void) {
    if (g_logind_pipe >= 0) {
        close(g_logind_pipe);
        g_logind_pipe = -1;
    }
    if (g_logind_pid > 0) {
        kill(g_logind_pid, SIGTERM);
        int status = 0;
        /* Brief non-blocking reap; child exits immediately on pipe EOF / SIGTERM. */
        for (int i = 0; i < 10; i++) {
            pid_t r = waitpid(g_logind_pid, &status, WNOHANG);
            if (r == g_logind_pid || (r < 0 && errno == ECHILD)) {
                g_logind_pid = -1;
                return;
            }
            usleep(2000);
        }
        kill(g_logind_pid, SIGKILL);
        waitpid(g_logind_pid, &status, WNOHANG);
        g_logind_pid = -1;
    }
}

static int logind_acquire(const char *what, const char *who, const char *why, const char **err_out) {
    logind_reap_nonblock();
    if (g_logind_pid > 0) return 1;

    int pfd[2];
    if (pipe2(pfd, O_CLOEXEC) < 0) {
        if (err_out) *err_out = strerror(errno);
        return 0;
    }

    pid_t pid = fork();
    if (pid < 0) {
        int e = errno;
        close(pfd[0]);
        close(pfd[1]);
        if (err_out) *err_out = strerror(e);
        return 0;
    }

    if (pid == 0) {
        /* Child: ensure we die if parent dies, read stdin from pipe until EOF. */
        prctl(PR_SET_PDEATHSIG, SIGTERM);
        close(pfd[1]);
        dup2(pfd[0], STDIN_FILENO);
        close(pfd[0]);
        int devnull = open("/dev/null", O_WRONLY);
        if (devnull >= 0) {
            dup2(devnull, STDOUT_FILENO);
            dup2(devnull, STDERR_FILENO);
            close(devnull);
        }
        char arg_what[128], arg_who[128], arg_why[256];
        snprintf(arg_what, sizeof(arg_what), "--what=%s", what);
        snprintf(arg_who, sizeof(arg_who), "--who=%s", who);
        snprintf(arg_why, sizeof(arg_why), "--why=%s", why);
        execlp("systemd-inhibit", "systemd-inhibit",
               arg_what, arg_who, arg_why, "--mode=block", "cat", (char *)NULL);
        _exit(127);
    }

    close(pfd[0]);
    g_logind_pipe = pfd[1];
    g_logind_pid = pid;
    return 1;
}

static void push_status(lua_State *L, const char *wl_err, const char *ld_err) {
    logind_reap_nonblock();
    int wl_ok = g_inhibitor != NULL;
    int ld_ok = g_logind_pid > 0;
    lua_newtable(L);
    lua_pushboolean(L, wl_ok || ld_ok);
    lua_setfield(L, -2, "active");
    lua_pushboolean(L, wl_ok);
    lua_setfield(L, -2, "wayland");
    lua_pushboolean(L, ld_ok);
    lua_setfield(L, -2, "logind");
    if (wl_err) {
        lua_pushstring(L, wl_err);
        lua_setfield(L, -2, "wayland_err");
    }
    if (ld_err) {
        lua_pushstring(L, ld_err);
        lua_setfield(L, -2, "logind_err");
    }
}

static int l_acquire(lua_State *L) {
    const char *what = "idle:sleep";
    const char *who = "ht-shell";
    const char *why = "Manual idle inhibit";
    int use_wayland = 1;
    int use_logind = 1;

    if (lua_istable(L, 1)) {
        lua_getfield(L, 1, "what");
        if (lua_isstring(L, -1)) what = lua_tostring(L, -1);
        lua_pop(L, 1);

        lua_getfield(L, 1, "who");
        if (lua_isstring(L, -1)) who = lua_tostring(L, -1);
        lua_pop(L, 1);

        lua_getfield(L, 1, "why");
        if (lua_isstring(L, -1)) why = lua_tostring(L, -1);
        lua_pop(L, 1);

        lua_getfield(L, 1, "wayland");
        if (lua_isboolean(L, -1)) use_wayland = lua_toboolean(L, -1);
        lua_pop(L, 1);

        lua_getfield(L, 1, "logind");
        if (lua_isboolean(L, -1)) use_logind = lua_toboolean(L, -1);
        lua_pop(L, 1);
    }

    const char *wl_err = NULL;
    const char *ld_err = NULL;
    if (use_wayland) wayland_acquire(&wl_err);
    if (use_logind) logind_acquire(what, who, why, &ld_err);

    int ok = (g_inhibitor != NULL) || (g_logind_pid > 0);
    lua_pushboolean(L, ok);
    push_status(L, wl_err, ld_err);
    return 2;
}

static int l_release(lua_State *L) {
    wayland_release();
    logind_release();
    lua_pushboolean(L, 1);
    return 1;
}

static int l_status(lua_State *L) {
    push_status(L, NULL, NULL);
    return 1;
}

__attribute__((destructor))
static void idle_inhibit_cleanup(void) {
    wayland_release();
    logind_release();
}

static const luaL_Reg funcs[] = {
    { "acquire", l_acquire },
    { "release", l_release },
    { "status",  l_status  },
    { NULL, NULL }
};

int luaopen_idle_inhibit(lua_State *L) {
    luaL_newlib(L, funcs);
    return 1;
}
