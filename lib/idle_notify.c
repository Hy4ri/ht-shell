/* Wayland idle deadlines and Hyprland's compositor-confirmed lock state.
 * Owns a separate connection; the Lua host watches its fd without polling. */
#include <dlfcn.h>
#include <errno.h>
#include <poll.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#include <lauxlib.h>
#include <lua.h>

struct wl_display;
struct wl_proxy;
struct wl_interface;

struct wl_message {
    const char *name, *signature;
    const struct wl_interface **types;
};

struct wl_interface {
    const char *name;
    int version, method_count;
    const struct wl_message *methods;
    int event_count;
    const struct wl_message *events;
};

#define WATCH "ht-shell.idle_notify"
#define STAGES 10
#define MARSHAL_DESTROY 1u

static struct {
    struct wl_display *(*connect)(const char *);
    void (*disconnect)(struct wl_display *);
    int (*roundtrip)(struct wl_display *);
    int (*get_fd)(struct wl_display *);
    int (*flush)(struct wl_display *);
    int (*dispatch)(struct wl_display *);
    int (*dispatch_pending)(struct wl_display *);
    struct wl_proxy *(*marshal)(struct wl_proxy *, uint32_t, const struct wl_interface *,
                               uint32_t, uint32_t, ...);
    int (*listen)(struct wl_proxy *, void (**)(void), void *);
    void (*destroy)(struct wl_proxy *);
    const struct wl_interface *registry, *seat;
} wl;

static const struct wl_message destroy_request[] = {{"destroy", "", NULL}};
static const struct wl_message idle_events[] = {{"idled", "", NULL}, {"resumed", "", NULL}};
static const struct wl_message lock_events[] = {{"locked", "", NULL}, {"unlocked", "", NULL}};
static const struct wl_interface idle_notification = {
    "ext_idle_notification_v1", 1, 1, destroy_request, 2, idle_events,
};
static const struct wl_interface lock_notification = {
    "hyprland_lock_notification_v1", 1, 1, destroy_request, 2, lock_events,
};
static const struct wl_interface *idle_args[] = {&idle_notification, NULL, NULL};
static const struct wl_interface *lock_args[] = {&lock_notification};
static const struct wl_message idle_requests[] = {
    {"destroy", "", NULL}, {"get_idle_notification", "nuo", idle_args},
};
static const struct wl_message lock_requests[] = {
    {"destroy", "", NULL}, {"get_lock_notification", "n", lock_args},
};
static const struct wl_interface idle_notifier = {
    "ext_idle_notifier_v1", 1, 2, idle_requests, 0, NULL,
};
static const struct wl_interface lock_notifier = {
    "hyprland_lock_notifier_v1", 1, 2, lock_requests, 0, NULL,
};

struct watch;
struct stage {
    struct watch *owner;
    struct wl_proxy *proxy;
    unsigned bit;
};

struct watch {
    struct wl_display *display;
    struct wl_proxy *registry, *seat, *idle_manager, *lock_manager, *lock;
    struct stage stages[STAGES];
    unsigned reached, resumed;
    bool locked;
};

static bool load_wayland(void) {
    static int loaded;
    if (loaded) return loaded > 0;
    loaded = -1;
    void *lib = dlopen("libwayland-client.so.0", RTLD_NOW | RTLD_LOCAL);
    if (!lib) return false;
#define LOAD(field, name) if (!(wl.field = dlsym(lib, "wl_" name))) return false
    LOAD(connect, "display_connect");
    LOAD(disconnect, "display_disconnect");
    LOAD(roundtrip, "display_roundtrip");
    LOAD(get_fd, "display_get_fd");
    LOAD(flush, "display_flush");
    LOAD(dispatch, "display_dispatch");
    LOAD(dispatch_pending, "display_dispatch_pending");
    LOAD(marshal, "proxy_marshal_flags");
    LOAD(listen, "proxy_add_listener");
    LOAD(destroy, "proxy_destroy");
    LOAD(registry, "registry_interface");
    LOAD(seat, "seat_interface");
#undef LOAD
    idle_args[2] = wl.seat;
    loaded = 1;
    return true;
}

static struct wl_proxy *bind_v1(struct wl_proxy *registry, uint32_t name,
                                const struct wl_interface *iface) {
    return wl.marshal(registry, 0, iface, 1, 0, name, iface->name, 1u, NULL);
}

static void global(void *data, struct wl_proxy *registry, uint32_t name,
                   const char *interface, uint32_t version) {
    struct watch *w = data;
    if (version < 1) return;
    if (!w->seat && strcmp(interface, wl.seat->name) == 0)
        w->seat = bind_v1(registry, name, wl.seat);
    else if (!w->idle_manager && strcmp(interface, idle_notifier.name) == 0)
        w->idle_manager = bind_v1(registry, name, &idle_notifier);
    else if (!w->lock_manager && strcmp(interface, lock_notifier.name) == 0)
        w->lock_manager = bind_v1(registry, name, &lock_notifier);
}

static void global_remove(void *data, struct wl_proxy *proxy, uint32_t name) {
    (void)data; (void)proxy; (void)name;
}

static void idled(void *data, struct wl_proxy *proxy) {
    (void)proxy;
    struct stage *s = data;
    s->owner->reached |= s->bit;
}

static void resumed(void *data, struct wl_proxy *proxy) {
    (void)proxy;
    struct stage *s = data;
    s->owner->reached &= ~s->bit;
    s->owner->resumed |= s->bit;
}

static void locked(void *data, struct wl_proxy *proxy) {
    (void)proxy;
    ((struct watch *)data)->locked = true;
}

static void unlocked(void *data, struct wl_proxy *proxy) {
    (void)proxy;
    ((struct watch *)data)->locked = false;
}

static const struct {
    void (*added)(void *, struct wl_proxy *, uint32_t, const char *, uint32_t);
    void (*removed)(void *, struct wl_proxy *, uint32_t);
} registry_listener = {global, global_remove};

static const struct {
    void (*a)(void *, struct wl_proxy *);
    void (*b)(void *, struct wl_proxy *);
} idle_listener = {idled, resumed}, lock_listener = {locked, unlocked};

static void close_watch(struct watch *w) {
    if (!w->display) return;
    for (int i = 0; i < STAGES; i++)
        if (w->stages[i].proxy) wl.destroy(w->stages[i].proxy);
    if (w->lock) wl.destroy(w->lock);
    if (w->lock_manager) wl.destroy(w->lock_manager);
    if (w->idle_manager) wl.destroy(w->idle_manager);
    if (w->seat) wl.destroy(w->seat);
    if (w->registry) wl.destroy(w->registry);
    wl.disconnect(w->display);
    memset(w, 0, sizeof(*w));
}

static int fail(lua_State *L, const char *message) {
    lua_pushnil(L);
    lua_pushstring(L, message);
    return 2;
}

static int open_watch(lua_State *L) {
    if (!load_wayland()) return fail(L, "libwayland-client unavailable");
    struct watch *w = lua_newuserdatauv(L, sizeof(*w), 0);
    memset(w, 0, sizeof(*w));
    luaL_setmetatable(L, WATCH);
    w->display = wl.connect(NULL);
    if (!w->display) return fail(L, "cannot connect to Wayland");
    w->registry = wl.marshal((struct wl_proxy *)w->display, 1, wl.registry, 1, 0, NULL);
    if (!w->registry || wl.listen(w->registry, (void (**)(void))&registry_listener, w) < 0 ||
        wl.roundtrip(w->display) < 0 || !w->seat || !w->idle_manager) {
        close_watch(w);
        return fail(L, "Wayland seat or ext-idle-notify unavailable");
    }

    if (w->lock_manager) {
        w->lock = wl.marshal(w->lock_manager, 1, &lock_notification, 1, 0, NULL);
        if (!w->lock || wl.listen(w->lock, (void (**)(void))&lock_listener, w) < 0) {
            close_watch(w);
            return fail(L, "cannot subscribe to Hyprland lock events");
        }
    }
    if (wl.flush(w->display) < 0) {
        close_watch(w);
        return fail(L, "cannot flush Wayland registry requests");
    }
    lua_pushinteger(L, wl.get_fd(w->display));
    lua_pushboolean(L, w->lock != NULL);
    return 3;
}

static int arm(lua_State *L) {
    struct watch *w = luaL_checkudata(L, 1, WATCH);
    luaL_checktype(L, 2, LUA_TTABLE);
    size_t count = lua_rawlen(L, 2);
    luaL_argcheck(L, count <= STAGES, 2, "too many idle timers");
    uint32_t delay[STAGES] = {0};
    for (size_t i = 0; i < count; i++) {
        lua_rawgeti(L, 2, (lua_Integer)i + 1);
        int is_integer;
        lua_Integer ms = lua_tointegerx(L, -1, &is_integer);
        luaL_argcheck(L, is_integer && ms >= 1 && ms <= UINT32_MAX, 2, "invalid timeout in milliseconds");
        delay[i] = (uint32_t)ms;
        lua_pop(L, 1);
    }
    if (!w->display) return fail(L, "Wayland watcher is closed");

    w->reached = w->resumed = 0;
    for (int i = 0; i < STAGES; i++) {
        struct stage *s = &w->stages[i];
        if (s->proxy) wl.marshal(s->proxy, 0, NULL, 1, MARSHAL_DESTROY);
        s->proxy = NULL;
        if (!delay[i]) continue;
        s->owner = w;
        s->bit = 1u << i;
        s->proxy = wl.marshal(w->idle_manager, 1, &idle_notification, 1, 0, NULL, delay[i], w->seat);
        if (!s->proxy || wl.listen(s->proxy, (void (**)(void))&idle_listener, s) < 0)
            return fail(L, "cannot subscribe to a Wayland idle deadline");
    }
    if (wl.flush(w->display) < 0) return fail(L, "cannot flush Wayland idle requests");
    lua_pushboolean(L, true);
    return 1;
}

static int drain(lua_State *L) {
    struct watch *w = luaL_checkudata(L, 1, WATCH);
    if (!w->display) return fail(L, "Wayland watcher is closed");
    if (wl.dispatch_pending(w->display) < 0) return fail(L, "Wayland idle connection lost");

    /* The event loop can also call us on hangup, or after earlier queued work.
     * Never block in wl_display_dispatch if there is nothing left to read. */
    struct pollfd fd = {.fd = wl.get_fd(w->display), .events = POLLIN};
    int ready;
    do { ready = poll(&fd, 1, 0); } while (ready < 0 && errno == EINTR);
    if (ready < 0 || (ready > 0 && wl.dispatch(w->display) < 0))
        return fail(L, "Wayland idle connection lost");

    lua_pushinteger(L, w->reached);
    lua_pushinteger(L, w->resumed);
    lua_pushboolean(L, w->locked);
    w->resumed = 0;
    return 3;
}

static int close_lua(lua_State *L) {
    close_watch(luaL_checkudata(L, 1, WATCH));
    return 0;
}

int luaopen_idle_notify(lua_State *L) {
    luaL_newmetatable(L, WATCH);
    lua_pushcfunction(L, close_lua);
    lua_setfield(L, -2, "__gc");
    lua_pop(L, 1);
    const luaL_Reg api[] = {
        {"open", open_watch}, {"arm", arm}, {"drain", drain}, {"close", close_lua}, {NULL, NULL},
    };
    luaL_newlib(L, api);
    return 1;
}
