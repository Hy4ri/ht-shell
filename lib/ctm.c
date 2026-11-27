/* Native Wayland hyprland_ctm_control_manager_v1 helper for ht-shell (Lua 5.5).
 * Controls per-output 3x3 Color Transformation Matrix (CTM) directly in Hyprland
 * without requiring an external hyprsunset daemon.
 * Compiles with only Lua headers and -ldl (resolves libwayland-client from host). */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <lua.h>
#include <lauxlib.h>

/* Minimal stable Wayland client ABI declarations. */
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

struct ctm_manager_listener {
    void (*blocked)(void *data, struct wl_proxy *manager);
};

#define WL_MARSHAL_FLAG_DESTROY (1u << 0)
#define MAX_OUTPUTS 32

typedef struct wl_display *(*fn_wl_display_connect)(const char *);
typedef void (*fn_wl_display_disconnect)(struct wl_display *);
typedef int (*fn_wl_display_roundtrip)(struct wl_display *);
typedef int (*fn_wl_display_flush)(struct wl_display *);
typedef int (*fn_wl_display_get_error)(struct wl_display *);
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
    fn_wl_display_get_error display_get_error;
    fn_wl_proxy_marshal_flags proxy_marshal_flags;
    fn_wl_proxy_add_listener proxy_add_listener;
    fn_wl_proxy_destroy proxy_destroy;
    fn_wl_proxy_get_version proxy_get_version;
    const struct wl_interface *registry_interface;
    const struct wl_interface *output_interface;
} wl;

/* hyprland_ctm_control_manager_v1 protocol descriptor */
static const struct wl_interface *set_ctm_types[10] = {
    NULL, /* populated at runtime with wl_output_interface */
    NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL
};

static const struct wl_message ctm_mgr_requests[3] = {
    { "set_ctm_for_output", "offfffffff", set_ctm_types },
    { "commit", "", NULL },
    { "destroy", "", NULL },
};

static const struct wl_message ctm_mgr_events[1] = {
    { "blocked", "", NULL },
};

static const struct wl_interface hyprland_ctm_control_manager_v1_iface = {
    "hyprland_ctm_control_manager_v1", 2,
    3, ctm_mgr_requests,
    1, ctm_mgr_events,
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
    wl.display_get_error = (fn_wl_display_get_error)resolve_sym("wl_display_get_error");
    wl.proxy_marshal_flags = (fn_wl_proxy_marshal_flags)resolve_sym("wl_proxy_marshal_flags");
    wl.proxy_add_listener = (fn_wl_proxy_add_listener)resolve_sym("wl_proxy_add_listener");
    wl.proxy_destroy = (fn_wl_proxy_destroy)resolve_sym("wl_proxy_destroy");
    wl.proxy_get_version = (fn_wl_proxy_get_version)resolve_sym("wl_proxy_get_version");
    wl.registry_interface = (const struct wl_interface *)resolve_sym("wl_registry_interface");
    wl.output_interface = (const struct wl_interface *)resolve_sym("wl_output_interface");

    if (!wl.display_connect || !wl.display_disconnect || !wl.display_roundtrip ||
        !wl.display_flush || !wl.proxy_marshal_flags || !wl.proxy_add_listener ||
        !wl.proxy_destroy || !wl.proxy_get_version ||
        !wl.registry_interface || !wl.output_interface) {
        wl.loaded = -1;
        return 0;
    }

    set_ctm_types[0] = wl.output_interface;
    wl.loaded = 1;
    return 1;
}

typedef struct {
    uint32_t name;
    struct wl_proxy *proxy;
} OutputEntry;

static struct wl_display *g_dpy = NULL;
static struct wl_proxy *g_registry = NULL;
static struct wl_proxy *g_manager = NULL;
static uint32_t g_manager_name = 0;
static int g_blocked = 0;
static int g_available = -1; /* -1 unknown, 0 unavailable, 1 available */
static double g_r = 1.0, g_g = 1.0, g_b = 1.0;
static OutputEntry g_outputs[MAX_OUTPUTS];
static int g_output_count = 0;

static void on_ctm_blocked(void *data, struct wl_proxy *manager) {
    (void)data;
    (void)manager;
    g_blocked = 1;
}

static const struct ctm_manager_listener g_mgr_listener = {
    on_ctm_blocked,
};

static void on_reg_global(void *data, struct wl_proxy *registry, uint32_t name,
                          const char *interface, uint32_t version) {
    (void)data;
    if (strcmp(interface, "hyprland_ctm_control_manager_v1") == 0) {
        g_available = 1;
        if (!g_manager) {
            uint32_t ver = version >= 2 ? 2 : 1;
            g_manager = wl.proxy_marshal_flags(
                registry, 0 /* wl_registry.bind */, &hyprland_ctm_control_manager_v1_iface,
                ver, 0, name, interface, ver, NULL);
            if (g_manager) {
                g_manager_name = name;
                g_blocked = 0;
                wl.proxy_add_listener(g_manager, (void (**)(void))&g_mgr_listener, NULL);
            }
        }
    } else if (strcmp(interface, "wl_output") == 0) {
        if (g_output_count < MAX_OUTPUTS) {
            struct wl_proxy *out = wl.proxy_marshal_flags(
                registry, 0 /* wl_registry.bind */, wl.output_interface,
                1, 0, name, interface, 1, NULL);
            if (out) {
                g_outputs[g_output_count].name = name;
                g_outputs[g_output_count].proxy = out;
                g_output_count++;
            }
        }
    }
}

static void on_reg_remove(void *data, struct wl_proxy *registry, uint32_t name) {
    (void)data;
    (void)registry;
    if (g_manager && name == g_manager_name) {
        wl.proxy_destroy(g_manager);
        g_manager = NULL;
        g_manager_name = 0;
        return;
    }
    for (int i = 0; i < g_output_count; i++) {
        if (g_outputs[i].name == name) {
            if (g_outputs[i].proxy) wl.proxy_destroy(g_outputs[i].proxy);
            g_outputs[i] = g_outputs[g_output_count - 1];
            g_output_count--;
            return;
        }
    }
}

static const struct wl_registry_listener_min g_reg_listener = {
    on_reg_global,
    on_reg_remove,
};

static void ctm_disconnect_internal(void) {
    if (g_manager) {
        /* Opcode 2: destroy (resets all CTMs to identity on compositor side). */
        wl.proxy_marshal_flags(
            g_manager, 2, NULL, wl.proxy_get_version(g_manager), WL_MARSHAL_FLAG_DESTROY);
        g_manager = NULL;
        g_manager_name = 0;
    }
    for (int i = 0; i < g_output_count; i++) {
        if (g_outputs[i].proxy) wl.proxy_destroy(g_outputs[i].proxy);
        g_outputs[i].proxy = NULL;
        g_outputs[i].name = 0;
    }
    g_output_count = 0;
    if (g_registry) {
        wl.proxy_destroy(g_registry);
        g_registry = NULL;
    }
    if (g_dpy) {
        wl.display_flush(g_dpy);
        wl.display_disconnect(g_dpy);
        g_dpy = NULL;
    }
    g_blocked = 0;
    g_r = 1.0;
    g_g = 1.0;
    g_b = 1.0;
}

static int ctm_connect_internal(const char **err_out) {
    if (g_dpy && g_manager) {
        if (wl.display_get_error && wl.display_get_error(g_dpy) != 0) {
            ctm_disconnect_internal();
        } else {
            return 1;
        }
    }

    if (!ensure_wayland_syms()) {
        if (err_out) *err_out = "libwayland-client symbols unavailable";
        g_available = 0;
        return 0;
    }

    ctm_disconnect_internal();

    g_dpy = wl.display_connect(NULL);
    if (!g_dpy) {
        if (err_out) *err_out = "wl_display_connect failed";
        return 0;
    }

    g_registry = wl.proxy_marshal_flags(
        (struct wl_proxy *)g_dpy, 1 /* wl_display.get_registry */,
        wl.registry_interface, 1, 0, NULL);
    if (!g_registry) {
        ctm_disconnect_internal();
        if (err_out) *err_out = "wl_display_get_registry failed";
        return 0;
    }

    wl.proxy_add_listener(g_registry, (void (**)(void))&g_reg_listener, NULL);
    if (wl.display_roundtrip(g_dpy) < 0) {
        ctm_disconnect_internal();
        if (err_out) *err_out = "wl_display_roundtrip failed";
        return 0;
    }

    if (!g_manager) {
        g_available = 0;
        ctm_disconnect_internal();
        if (err_out) *err_out = "hyprland_ctm_control_manager_v1 not advertised";
        return 0;
    }

    /* Second roundtrip to receive any immediate v2 'blocked' event. */
    if (wl.display_roundtrip(g_dpy) < 0) {
        ctm_disconnect_internal();
        if (err_out) *err_out = "wl_display_roundtrip failed";
        return 0;
    }

    g_available = 1;
    return 1;
}

static double clamp_val(double v) {
    if (v < 0.0) return 0.0;
    if (v > 2.0) return 2.0;
    return v;
}

static int32_t to_wl_fixed(double v) {
    double c = clamp_val(v);
    return (int32_t)(c * 256.0 + 0.5);
}

static int ctm_apply_rgb(double r, double g, double b, const char **err_out) {
    if (!ctm_connect_internal(err_out)) return 0;

    /* Pick up any hotplugged/removed outputs before applying. */
    if (wl.display_roundtrip(g_dpy) < 0) {
        ctm_disconnect_internal();
        if (err_out) *err_out = "wl_display_roundtrip failed";
        return 0;
    }

    if (g_blocked) {
        if (err_out) *err_out = "CTM control blocked by another client (e.g. hyprsunset)";
        return 0;
    }

    int32_t fr = to_wl_fixed(r);
    int32_t fg = to_wl_fixed(g);
    int32_t fb = to_wl_fixed(b);
    uint32_t ver = wl.proxy_get_version(g_manager);

    for (int i = 0; i < g_output_count; i++) {
        if (!g_outputs[i].proxy) continue;
        /* Opcode 0: set_ctm_for_output(output, mat0..mat8) - diagonal 3x3 matrix */
        wl.proxy_marshal_flags(
            g_manager, 0, NULL, ver, 0,
            g_outputs[i].proxy,
            fr, (int32_t)0, (int32_t)0,
            (int32_t)0, fg, (int32_t)0,
            (int32_t)0, (int32_t)0, fb);
    }

    /* Opcode 1: commit */
    wl.proxy_marshal_flags(g_manager, 1, NULL, ver, 0);

    if (wl.display_roundtrip(g_dpy) < 0) {
        ctm_disconnect_internal();
        if (err_out) *err_out = "CTM commit roundtrip failed";
        return 0;
    }

    if (g_blocked) {
        if (err_out) *err_out = "CTM control blocked by another client (e.g. hyprsunset)";
        return 0;
    }

    g_r = clamp_val(r);
    g_g = clamp_val(g);
    g_b = clamp_val(b);
    return 1;
}

static void push_status(lua_State *L, const char *err) {
    lua_newtable(L);
    lua_pushboolean(L, g_dpy != NULL && g_manager != NULL);
    lua_setfield(L, -2, "connected");
    lua_pushboolean(L, g_available != 0);
    lua_setfield(L, -2, "available");
    lua_pushboolean(L, g_blocked != 0);
    lua_setfield(L, -2, "blocked");
    lua_pushinteger(L, g_output_count);
    lua_setfield(L, -2, "outputs");
    lua_pushnumber(L, g_r);
    lua_setfield(L, -2, "r");
    lua_pushnumber(L, g_g);
    lua_setfield(L, -2, "g");
    lua_pushnumber(L, g_b);
    lua_setfield(L, -2, "b");
    if (err) {
        lua_pushstring(L, err);
        lua_setfield(L, -2, "err");
    }
}

static int l_set(lua_State *L) {
    double r = luaL_checknumber(L, 1);
    double g = luaL_checknumber(L, 2);
    double b = luaL_checknumber(L, 3);
    const char *err = NULL;
    int ok = ctm_apply_rgb(r, g, b, &err);
    lua_pushboolean(L, ok);
    push_status(L, err);
    return 2;
}

static int l_reset(lua_State *L) {
    /* Disconnecting destroys the manager, which resets all output CTMs to identity
     * and frees CTM control so other tools (like hyprsunset) are not blocked. */
    ctm_disconnect_internal();
    lua_pushboolean(L, 1);
    push_status(L, NULL);
    return 2;
}

static int l_probe(lua_State *L) {
    const char *err = NULL;
    int was_connected = (g_dpy != NULL && g_manager != NULL);
    int ok = ctm_connect_internal(&err);
    int outputs = g_output_count;
    int blocked = g_blocked;
    if (!was_connected && ok) {
        /* Release manager immediately after probing so we don't block other clients while OFF. */
        ctm_disconnect_internal();
    }
    lua_pushboolean(L, ok);
    lua_newtable(L);
    lua_pushboolean(L, was_connected && ok);
    lua_setfield(L, -2, "connected");
    lua_pushboolean(L, g_available == 1);
    lua_setfield(L, -2, "available");
    lua_pushboolean(L, blocked != 0);
    lua_setfield(L, -2, "blocked");
    lua_pushinteger(L, outputs);
    lua_setfield(L, -2, "outputs");
    lua_pushnumber(L, g_r);
    lua_setfield(L, -2, "r");
    lua_pushnumber(L, g_g);
    lua_setfield(L, -2, "g");
    lua_pushnumber(L, g_b);
    lua_setfield(L, -2, "b");
    if (err) {
        lua_pushstring(L, err);
        lua_setfield(L, -2, "err");
    }
    return 2;
}

static int l_status(lua_State *L) {
    if (g_dpy && g_manager) {
        wl.display_roundtrip(g_dpy);
    }
    push_status(L, NULL);
    return 1;
}

__attribute__((destructor))
static void ctm_cleanup(void) {
    ctm_disconnect_internal();
}

static const luaL_Reg funcs[] = {
    { "set",        l_set },
    { "reset",      l_reset },
    { "probe",      l_probe },
    { "status",     l_status },
    { "disconnect", l_reset },
    { NULL, NULL }
};

int luaopen_ctm(lua_State *L) {
    luaL_newlib(L, funcs);
    return 1;
}
