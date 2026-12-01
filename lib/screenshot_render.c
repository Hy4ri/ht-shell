/* Native Cairo/PNG screenshot crop & annotation renderer for ht-shell (Lua 5.5).
 * Resolves libcairo symbols from the host hyprtoolkit-lua process via dlopen,
 * so it compiles with only Lua headers and -ldl -lm. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <lua.h>
#include <lauxlib.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

typedef struct _cairo cairo_t;
typedef struct _cairo_surface cairo_surface_t;

#define CAIRO_STATUS_SUCCESS 0
#define CAIRO_FORMAT_ARGB32 0
#define CAIRO_LINE_CAP_ROUND 1
#define CAIRO_LINE_JOIN_ROUND 1

typedef cairo_surface_t *(*fn_image_surface_create)(int format, int width, int height);
typedef cairo_surface_t *(*fn_image_surface_create_from_png)(const char *filename);
typedef int (*fn_image_surface_get_width)(cairo_surface_t *surface);
typedef int (*fn_image_surface_get_height)(cairo_surface_t *surface);
typedef int (*fn_surface_status)(cairo_surface_t *surface);
typedef int (*fn_surface_write_to_png)(cairo_surface_t *surface, const char *filename);
typedef void (*fn_surface_destroy)(cairo_surface_t *surface);
typedef cairo_t *(*fn_create)(cairo_surface_t *target);
typedef void (*fn_destroy)(cairo_t *cr);
typedef void (*fn_set_source_surface)(cairo_t *cr, cairo_surface_t *surface, double x, double y);
typedef void (*fn_paint)(cairo_t *cr);
typedef void (*fn_scale)(cairo_t *cr, double sx, double sy);
typedef void (*fn_translate)(cairo_t *cr, double tx, double ty);
typedef void (*fn_set_source_rgba)(cairo_t *cr, double r, double g, double b, double a);
typedef void (*fn_set_line_width)(cairo_t *cr, double width);
typedef void (*fn_set_line_cap)(cairo_t *cr, int cap);
typedef void (*fn_set_line_join)(cairo_t *cr, int join);
typedef void (*fn_new_path)(cairo_t *cr);
typedef void (*fn_move_to)(cairo_t *cr, double x, double y);
typedef void (*fn_line_to)(cairo_t *cr, double x, double y);
typedef void (*fn_rectangle)(cairo_t *cr, double x, double y, double w, double h);
typedef void (*fn_arc)(cairo_t *cr, double xc, double yc, double radius, double a1, double a2);
typedef void (*fn_save)(cairo_t *cr);
typedef void (*fn_restore)(cairo_t *cr);
typedef void (*fn_stroke)(cairo_t *cr);

static struct {
    int loaded;
    fn_image_surface_create image_surface_create;
    fn_image_surface_create_from_png image_surface_create_from_png;
    fn_image_surface_get_width image_surface_get_width;
    fn_image_surface_get_height image_surface_get_height;
    fn_surface_status surface_status;
    fn_surface_write_to_png surface_write_to_png;
    fn_surface_destroy surface_destroy;
    fn_create create;
    fn_destroy destroy;
    fn_set_source_surface set_source_surface;
    fn_paint paint;
    fn_scale scale;
    fn_translate translate;
    fn_set_source_rgba set_source_rgba;
    fn_set_line_width set_line_width;
    fn_set_line_cap set_line_cap;
    fn_set_line_join set_line_join;
    fn_new_path new_path;
    fn_move_to move_to;
    fn_line_to line_to;
    fn_rectangle rectangle;
    fn_arc arc;
    fn_save save;
    fn_restore restore;
    fn_stroke stroke;
} C;

static void *resolve_sym(void *h1, void *h2, const char *name) {
    void *s = h1 ? dlsym(h1, name) : NULL;
    if (!s && h2) s = dlsym(h2, name);
    return s;
}

static int ensure_cairo(const char **err_out) {
    if (C.loaded) return 1;
    void *h1 = dlopen(NULL, RTLD_LAZY);
    void *h2 = dlopen("libcairo.so.2", RTLD_LAZY | RTLD_LOCAL);

#define LOAD(field, sym) \
    do { \
        C.field = (typeof(C.field))resolve_sym(h1, h2, sym); \
        if (!C.field) { \
            if (err_out) *err_out = "missing symbol: " sym; \
            return 0; \
        } \
    } while (0)

    LOAD(image_surface_create, "cairo_image_surface_create");
    LOAD(image_surface_create_from_png, "cairo_image_surface_create_from_png");
    LOAD(image_surface_get_width, "cairo_image_surface_get_width");
    LOAD(image_surface_get_height, "cairo_image_surface_get_height");
    LOAD(surface_status, "cairo_surface_status");
    LOAD(surface_write_to_png, "cairo_surface_write_to_png");
    LOAD(surface_destroy, "cairo_surface_destroy");
    LOAD(create, "cairo_create");
    LOAD(destroy, "cairo_destroy");
    LOAD(set_source_surface, "cairo_set_source_surface");
    LOAD(paint, "cairo_paint");
    LOAD(scale, "cairo_scale");
    LOAD(translate, "cairo_translate");
    LOAD(set_source_rgba, "cairo_set_source_rgba");
    LOAD(set_line_width, "cairo_set_line_width");
    LOAD(set_line_cap, "cairo_set_line_cap");
    LOAD(set_line_join, "cairo_set_line_join");
    LOAD(new_path, "cairo_new_path");
    LOAD(move_to, "cairo_move_to");
    LOAD(line_to, "cairo_line_to");
    LOAD(rectangle, "cairo_rectangle");
    LOAD(arc, "cairo_arc");
    LOAD(save, "cairo_save");
    LOAD(restore, "cairo_restore");
    LOAD(stroke, "cairo_stroke");
#undef LOAD

    C.loaded = 1;
    return 1;
}

static int parse_hex(const char *s, double *r, double *g, double *b, double *a) {
    if (!s) return 0;
    if (s[0] == '#') s++;
    size_t n = strlen(s);
    if (n != 6 && n != 8) return 0;
    char *end = NULL;
    unsigned long v = strtoul(s, &end, 16);
    if (!end || *end != '\0') return 0;
    if (n == 6) {
        *r = ((v >> 16) & 0xff) / 255.0;
        *g = ((v >> 8) & 0xff) / 255.0;
        *b = (v & 0xff) / 255.0;
        *a = 1.0;
    } else {
        *r = ((v >> 24) & 0xff) / 255.0;
        *g = ((v >> 16) & 0xff) / 255.0;
        *b = ((v >> 8) & 0xff) / 255.0;
        *a = (v & 0xff) / 255.0;
    }
    return 1;
}

static double get_num_field(lua_State *L, int idx, const char *key, double def) {
    lua_getfield(L, idx, key);
    double v = lua_isnumber(L, -1) ? lua_tonumber(L, -1) : def;
    lua_pop(L, 1);
    return v;
}

/* render.image_size(path) -> w, h | nil, err */
static int l_image_size(lua_State *L) {
    const char *path = luaL_checkstring(L, 1);
    const char *err = NULL;
    if (!ensure_cairo(&err)) {
        lua_pushnil(L);
        lua_pushstring(L, err);
        return 2;
    }
    cairo_surface_t *surf = C.image_surface_create_from_png(path);
    if (!surf || C.surface_status(surf) != CAIRO_STATUS_SUCCESS) {
        if (surf) C.surface_destroy(surf);
        lua_pushnil(L);
        lua_pushstring(L, "failed to load PNG");
        return 2;
    }
    int w = C.image_surface_get_width(surf);
    int h = C.image_surface_get_height(surf);
    C.surface_destroy(surf);
    lua_pushinteger(L, w);
    lua_pushinteger(L, h);
    return 2;
}

/* render.composite(src_png, dst_png, crop_x, crop_y, crop_w, crop_h, win_w, win_h, shapes) */
static int l_composite(lua_State *L) {
    const char *src_path = luaL_checkstring(L, 1);
    const char *dst_path = luaL_checkstring(L, 2);
    double crop_x = luaL_checknumber(L, 3);
    double crop_y = luaL_checknumber(L, 4);
    double crop_w = luaL_checknumber(L, 5);
    double crop_h = luaL_checknumber(L, 6);
    double win_w = luaL_checknumber(L, 7);
    double win_h = luaL_checknumber(L, 8);
    int has_shapes = lua_istable(L, 9);

    const char *err = NULL;
    if (!ensure_cairo(&err)) {
        lua_pushnil(L);
        lua_pushstring(L, err);
        return 2;
    }

    cairo_surface_t *src = C.image_surface_create_from_png(src_path);
    if (!src || C.surface_status(src) != CAIRO_STATUS_SUCCESS) {
        if (src) C.surface_destroy(src);
        lua_pushnil(L);
        lua_pushstring(L, "failed to load source PNG");
        return 2;
    }

    int img_w = C.image_surface_get_width(src);
    int img_h = C.image_surface_get_height(src);
    double sx = (win_w > 0) ? ((double)img_w / win_w) : 1.0;
    double sy = (win_h > 0) ? ((double)img_h / win_h) : 1.0;

    int px_x = (int)llround(crop_x * sx);
    int px_y = (int)llround(crop_y * sy);
    int px_w = (int)llround(crop_w * sx);
    int px_h = (int)llround(crop_h * sy);

    if (px_x < 0) { px_w += px_x; px_x = 0; }
    if (px_y < 0) { px_h += px_y; px_y = 0; }
    if (px_x + px_w > img_w) px_w = img_w - px_x;
    if (px_y + px_h > img_h) px_h = img_h - px_y;

    if (px_w <= 0 || px_h <= 0) {
        C.surface_destroy(src);
        lua_pushnil(L);
        lua_pushstring(L, "empty crop region");
        return 2;
    }

    cairo_surface_t *dst = C.image_surface_create(CAIRO_FORMAT_ARGB32, px_w, px_h);
    if (!dst || C.surface_status(dst) != CAIRO_STATUS_SUCCESS) {
        if (dst) C.surface_destroy(dst);
        C.surface_destroy(src);
        lua_pushnil(L);
        lua_pushstring(L, "failed to allocate output surface");
        return 2;
    }

    cairo_t *cr = C.create(dst);
    C.set_source_surface(cr, src, (double)(-px_x), (double)(-px_y));
    C.paint(cr);

    if (has_shapes) {
        C.save(cr);
        C.scale(cr, sx, sy);
        C.translate(cr, -crop_x, -crop_y);
        C.set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
        C.set_line_join(cr, CAIRO_LINE_JOIN_ROUND);

        lua_Integer n = luaL_len(L, 9);
        for (lua_Integer i = 1; i <= n; i++) {
            lua_geti(L, 9, i);
            if (!lua_istable(L, -1)) { lua_pop(L, 1); continue; }
            int sidx = lua_gettop(L);

            lua_getfield(L, sidx, "kind");
            const char *kind = lua_isstring(L, -1) ? lua_tostring(L, -1) : "";
            lua_pop(L, 1);

            lua_getfield(L, sidx, "color");
            const char *hex = lua_isstring(L, -1) ? lua_tostring(L, -1) : "#e23c3c";
            lua_pop(L, 1);

            double r = 0.89, g = 0.24, b = 0.24, a = 1.0;
            parse_hex(hex, &r, &g, &b, &a);
            double size = get_num_field(L, sidx, "size", 4.0);
            if (size < 1.0) size = 1.0;

            C.set_source_rgba(cr, r, g, b, a);
            C.set_line_width(cr, size);
            C.new_path(cr);

            if (strcmp(kind, "draw") == 0) {
                lua_getfield(L, sidx, "points");
                if (lua_istable(L, -1)) {
                    int pidx = lua_gettop(L);
                    lua_Integer pn = luaL_len(L, pidx);
                    if (pn >= 1) {
                        for (lua_Integer j = 1; j <= pn; j++) {
                            lua_geti(L, pidx, j);
                            if (lua_istable(L, -1)) {
                                lua_geti(L, -1, 1);
                                double px = lua_tonumber(L, -1);
                                lua_pop(L, 1);
                                lua_geti(L, -1, 2);
                                double py = lua_tonumber(L, -1);
                                lua_pop(L, 1);
                                if (j == 1) {
                                    C.move_to(cr, px, py);
                                    if (pn == 1) C.line_to(cr, px + 0.01, py);
                                } else {
                                    C.line_to(cr, px, py);
                                }
                            }
                            lua_pop(L, 1);
                        }
                        C.stroke(cr);
                    }
                }
                lua_pop(L, 1);
            } else if (strcmp(kind, "line") == 0) {
                double x1 = get_num_field(L, sidx, "x1", 0);
                double y1 = get_num_field(L, sidx, "y1", 0);
                double x2 = get_num_field(L, sidx, "x2", 0);
                double y2 = get_num_field(L, sidx, "y2", 0);
                C.move_to(cr, x1, y1);
                C.line_to(cr, x2, y2);
                C.stroke(cr);
            } else if (strcmp(kind, "box") == 0) {
                double x1 = get_num_field(L, sidx, "x1", 0);
                double y1 = get_num_field(L, sidx, "y1", 0);
                double x2 = get_num_field(L, sidx, "x2", 0);
                double y2 = get_num_field(L, sidx, "y2", 0);
                double rx = fmin(x1, x2);
                double ry = fmin(y1, y2);
                double rw = fabs(x2 - x1);
                double rh = fabs(y2 - y1);
                if (rw >= 1.0 && rh >= 1.0) {
                    C.rectangle(cr, rx, ry, rw, rh);
                    C.stroke(cr);
                }
            } else if (strcmp(kind, "circle") == 0) {
                double x1 = get_num_field(L, sidx, "x1", 0);
                double y1 = get_num_field(L, sidx, "y1", 0);
                double x2 = get_num_field(L, sidx, "x2", 0);
                double y2 = get_num_field(L, sidx, "y2", 0);
                double cx = (x1 + x2) * 0.5;
                double cy = (y1 + y2) * 0.5;
                double rx = fabs(x2 - x1) * 0.5;
                double ry = fabs(y2 - y1) * 0.5;
                if (rx >= 0.5 && ry >= 0.5) {
                    C.save(cr);
                    C.translate(cr, cx, cy);
                    C.scale(cr, rx, ry);
                    C.arc(cr, 0.0, 0.0, 1.0, 0.0, 2.0 * M_PI);
                    C.restore(cr);
                    C.stroke(cr);
                }
            }

            lua_pop(L, 1);
        }
        C.restore(cr);
    }

    int st = C.surface_write_to_png(dst, dst_path);
    C.destroy(cr);
    C.surface_destroy(dst);
    C.surface_destroy(src);

    if (st != CAIRO_STATUS_SUCCESS) {
        lua_pushnil(L);
        lua_pushstring(L, "failed to write output PNG");
        return 2;
    }

    lua_pushboolean(L, 1);
    return 1;
}


/* ── Native Wayland zwlr_screencopy_manager_v1 capture (no grim needed) ──── */
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>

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

#define WL_MARSHAL_FLAG_DESTROY (1u << 0)

typedef struct wl_display *(*fn_wl_display_connect)(const char *);
typedef void (*fn_wl_display_disconnect)(struct wl_display *);
typedef int (*fn_wl_display_roundtrip)(struct wl_display *);
typedef int (*fn_wl_display_dispatch)(struct wl_display *);
typedef void (*fn_wl_proxy_destroy)(struct wl_proxy *);
typedef int (*fn_wl_proxy_add_listener)(struct wl_proxy *, void (**)(void), void *);
typedef struct wl_proxy *(*fn_wl_proxy_marshal_flags)(
    struct wl_proxy *, uint32_t, const struct wl_interface *, uint32_t, uint32_t, ...);

static struct {
    int loaded;
    fn_wl_display_connect display_connect;
    fn_wl_display_disconnect display_disconnect;
    fn_wl_display_roundtrip display_roundtrip;
    fn_wl_display_dispatch display_dispatch;
    fn_wl_proxy_destroy proxy_destroy;
    fn_wl_proxy_add_listener proxy_add_listener;
    fn_wl_proxy_marshal_flags proxy_marshal_flags;
} W;

static int ensure_wayland(const char **err_out) {
    if (W.loaded) return 1;
    void *h1 = dlopen(NULL, RTLD_LAZY);
    void *h2 = dlopen("libwayland-client.so.0", RTLD_LAZY | RTLD_LOCAL);
#define WLOAD(field, sym) \
    do { \
        W.field = (typeof(W.field))resolve_sym(h1, h2, sym); \
        if (!W.field) { \
            if (err_out) *err_out = "missing wayland symbol: " sym; \
            return 0; \
        } \
    } while (0)
    WLOAD(display_connect, "wl_display_connect");
    WLOAD(display_disconnect, "wl_display_disconnect");
    WLOAD(display_roundtrip, "wl_display_roundtrip");
    WLOAD(display_dispatch, "wl_display_dispatch");
    WLOAD(proxy_destroy, "wl_proxy_destroy");
    WLOAD(proxy_add_listener, "wl_proxy_add_listener");
    WLOAD(proxy_marshal_flags, "wl_proxy_marshal_flags");
#undef WLOAD
    W.loaded = 1;
    return 1;
}

static cairo_surface_t *(*fn_image_surface_create_for_data)(
    unsigned char *data, int format, int width, int height, int stride) = NULL;
static unsigned char *(*fn_image_surface_get_data)(cairo_surface_t *surface) = NULL;
static int (*fn_image_surface_get_stride)(cairo_surface_t *surface) = NULL;
static void (*fn_surface_mark_dirty)(cairo_surface_t *surface) = NULL;

static int ensure_cairo_extra(const char **err_out) {
    if (!ensure_cairo(err_out)) return 0;
    if (fn_image_surface_create_for_data) return 1;
    void *h1 = dlopen(NULL, RTLD_LAZY);
    void *h2 = dlopen("libcairo.so.2", RTLD_LAZY | RTLD_LOCAL);
    fn_image_surface_create_for_data = (typeof(fn_image_surface_create_for_data))resolve_sym(h1, h2, "cairo_image_surface_create_for_data");
    fn_image_surface_get_data = (typeof(fn_image_surface_get_data))resolve_sym(h1, h2, "cairo_image_surface_get_data");
    fn_image_surface_get_stride = (typeof(fn_image_surface_get_stride))resolve_sym(h1, h2, "cairo_image_surface_get_stride");
    fn_surface_mark_dirty = (typeof(fn_surface_mark_dirty))resolve_sym(h1, h2, "cairo_surface_mark_dirty");
    if (!fn_image_surface_create_for_data || !fn_image_surface_get_data || !fn_image_surface_get_stride || !fn_surface_mark_dirty) {
        if (err_out) *err_out = "missing cairo_image_surface_create_for_data";
        return 0;
    }
    return 1;
}

/* Minimal Wayland interfaces */
static const struct wl_interface *null_types_1[] = { NULL };
static const struct wl_interface *null_types_2[] = { NULL, NULL };
static const struct wl_interface *null_types_5[] = { NULL, NULL, NULL, NULL, NULL };

static const struct wl_message wl_registry_reqs[] = {
    { "bind", "usun", null_types_2 },
};
static const struct wl_message wl_registry_evts[] = {
    { "global", "usu", null_types_2 },
    { "global_remove", "u", null_types_1 },
};
static const struct wl_interface wl_registry_iface = { "wl_registry", 1, 1, wl_registry_reqs, 2, wl_registry_evts };

static const struct wl_message wl_display_reqs[] = {
    { "sync", "n", null_types_1 },
    { "get_registry", "n", null_types_1 },
};
static const struct wl_interface wl_display_iface = { "wl_display", 1, 2, wl_display_reqs, 0, NULL };

static const struct wl_message wl_output_evts[] = {
    { "geometry", "iiiiissi", null_types_5 },
    { "mode", "uiii", null_types_5 },
    { "done", "", NULL },
    { "scale", "i", null_types_1 },
    { "name", "s", null_types_1 },
    { "description", "s", null_types_1 },
};
static const struct wl_interface wl_output_iface = { "wl_output", 4, 0, NULL, 6, wl_output_evts };

static const struct wl_message wl_shm_pool_reqs[] = {
    { "create_buffer", "niiiiu", null_types_5 },
    { "destroy", "", NULL },
    { "resize", "i", null_types_1 },
};
static const struct wl_interface wl_shm_pool_iface = { "wl_shm_pool", 1, 3, wl_shm_pool_reqs, 0, NULL };

static const struct wl_message wl_buffer_reqs[] = {
    { "destroy", "", NULL },
};
static const struct wl_interface wl_buffer_iface = { "wl_buffer", 1, 1, wl_buffer_reqs, 0, NULL };

static const struct wl_message wl_shm_reqs[] = {
    { "create_pool", "nhi", null_types_2 },
};
static const struct wl_message wl_shm_evts[] = {
    { "format", "u", null_types_1 },
};
static const struct wl_interface wl_shm_iface = { "wl_shm", 1, 1, wl_shm_reqs, 1, wl_shm_evts };

static const struct wl_message sc_frame_reqs[] = {
    { "copy", "o", null_types_1 },
    { "destroy", "", NULL },
    { "copy_with_damage", "o", null_types_1 },
};
static const struct wl_message sc_frame_evts[] = {
    { "buffer", "uuuu", null_types_5 },
    { "flags", "u", null_types_1 },
    { "ready", "uuu", null_types_5 },
    { "failed", "", NULL },
    { "damage", "uuuu", null_types_5 },
    { "linux_dmabuf", "uuu", null_types_5 },
    { "buffer_done", "", NULL },
};
static const struct wl_interface sc_frame_iface = { "zwlr_screencopy_frame_v1", 3, 3, sc_frame_reqs, 7, sc_frame_evts };

static const struct wl_message sc_mgr_reqs[] = {
    { "capture_output", "nio", null_types_2 },
    { "capture_output_region", "nioiiii", null_types_5 },
    { "destroy", "", NULL },
};
static const struct wl_interface sc_mgr_iface = { "zwlr_screencopy_manager_v1", 3, 3, sc_mgr_reqs, 0, NULL };

#define MAX_SC_OUTPUTS 16
typedef struct {
    struct wl_proxy *proxy;
    char name[64];
} sc_output_t;

typedef struct {
    struct wl_proxy *registry;
    struct wl_proxy *shm;
    struct wl_proxy *sc_mgr;
    sc_output_t outputs[MAX_SC_OUTPUTS];
    int n_outputs;
} sc_ctx_t;

static void on_output_geometry(void *d, struct wl_proxy *p, int32_t x, int32_t y, int32_t pw, int32_t ph, int32_t sub, const char *mk, const char *md, int32_t tr) {
    (void)d; (void)p; (void)x; (void)y; (void)pw; (void)ph; (void)sub; (void)mk; (void)md; (void)tr;
}
static void on_output_mode(void *d, struct wl_proxy *p, uint32_t fl, int32_t w, int32_t h, int32_t rf) {
    (void)d; (void)p; (void)fl; (void)w; (void)h; (void)rf;
}
static void on_output_done(void *d, struct wl_proxy *p) { (void)d; (void)p; }
static void on_output_scale(void *d, struct wl_proxy *p, int32_t f) { (void)d; (void)p; (void)f; }
static void on_output_name(void *d, struct wl_proxy *p, const char *name) {
    (void)p;
    sc_output_t *o = (sc_output_t *)d;
    if (name) snprintf(o->name, sizeof(o->name), "%s", name);
}
static void on_output_desc(void *d, struct wl_proxy *p, const char *desc) { (void)d; (void)p; (void)desc; }

static void (*output_listener[])(void) = {
    (void (*)(void))on_output_geometry,
    (void (*)(void))on_output_mode,
    (void (*)(void))on_output_done,
    (void (*)(void))on_output_scale,
    (void (*)(void))on_output_name,
    (void (*)(void))on_output_desc,
};

static void on_reg_global(void *d, struct wl_proxy *reg, uint32_t name, const char *iface, uint32_t ver) {
    sc_ctx_t *ctx = (sc_ctx_t *)d;
    if (strcmp(iface, "wl_shm") == 0) {
        ctx->shm = W.proxy_marshal_flags(reg, 0, &wl_shm_iface, 1, 0, name, iface, 1);
    } else if (strcmp(iface, "zwlr_screencopy_manager_v1") == 0) {
        uint32_t v = ver < 3 ? ver : 3;
        ctx->sc_mgr = W.proxy_marshal_flags(reg, 0, &sc_mgr_iface, v, 0, name, iface, v);
    } else if (strcmp(iface, "wl_output") == 0 && ctx->n_outputs < MAX_SC_OUTPUTS) {
        uint32_t v = ver < 4 ? ver : 4;
        sc_output_t *o = &ctx->outputs[ctx->n_outputs++];
        memset(o, 0, sizeof(*o));
        o->proxy = W.proxy_marshal_flags(reg, 0, &wl_output_iface, v, 0, name, iface, v);
        W.proxy_add_listener(o->proxy, output_listener, o);
    }
}
static void on_reg_remove(void *d, struct wl_proxy *reg, uint32_t name) { (void)d; (void)reg; (void)name; }
static void (*reg_listener[])(void) = {
    (void (*)(void))on_reg_global,
    (void (*)(void))on_reg_remove,
};

typedef struct {
    uint32_t format;
    uint32_t width;
    uint32_t height;
    uint32_t stride;
    uint32_t flags;
    int got_buffer;
    int ready;
    int failed;
} sc_frame_state_t;

static void on_frame_buffer(void *d, struct wl_proxy *p, uint32_t fmt, uint32_t w, uint32_t h, uint32_t stride) {
    (void)p;
    sc_frame_state_t *st = (sc_frame_state_t *)d;
    st->format = fmt;
    st->width = w;
    st->height = h;
    st->stride = stride;
    st->got_buffer = 1;
}
static void on_frame_flags(void *d, struct wl_proxy *p, uint32_t flags) {
    (void)p;
    ((sc_frame_state_t *)d)->flags = flags;
}
static void on_frame_ready(void *d, struct wl_proxy *p, uint32_t s_hi, uint32_t s_lo, uint32_t ns) {
    (void)p; (void)s_hi; (void)s_lo; (void)ns;
    ((sc_frame_state_t *)d)->ready = 1;
}
static void on_frame_failed(void *d, struct wl_proxy *p) {
    (void)p;
    ((sc_frame_state_t *)d)->failed = 1;
}
static void on_frame_damage(void *d, struct wl_proxy *p, uint32_t x, uint32_t y, uint32_t w, uint32_t h) {
    (void)d; (void)p; (void)x; (void)y; (void)w; (void)h;
}
static void on_frame_dmabuf(void *d, struct wl_proxy *p, uint32_t fmt, uint32_t w, uint32_t h) {
    (void)d; (void)p; (void)fmt; (void)w; (void)h;
}
static void on_frame_buffer_done(void *d, struct wl_proxy *p) { (void)d; (void)p; }

static void (*frame_listener[])(void) = {
    (void (*)(void))on_frame_buffer,
    (void (*)(void))on_frame_flags,
    (void (*)(void))on_frame_ready,
    (void (*)(void))on_frame_failed,
    (void (*)(void))on_frame_damage,
    (void (*)(void))on_frame_dmabuf,
    (void (*)(void))on_frame_buffer_done,
};

/* render.capture_output(port_or_nil, dst_png) -> true | nil, err */
static int l_capture_output(lua_State *L) {
    const char *port = lua_isstring(L, 1) ? lua_tostring(L, 1) : NULL;
    const char *dst_path = luaL_checkstring(L, 2);
    const char *err = NULL;

    if (!ensure_wayland(&err) || !ensure_cairo_extra(&err)) {
        lua_pushnil(L);
        lua_pushstring(L, err);
        return 2;
    }

    struct wl_display *dpy = W.display_connect(NULL);
    if (!dpy) {
        lua_pushnil(L);
        lua_pushstring(L, "failed to connect to Wayland display");
        return 2;
    }

    sc_ctx_t ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.registry = W.proxy_marshal_flags((struct wl_proxy *)dpy, 1, &wl_registry_iface, 1, 0, NULL);
    W.proxy_add_listener(ctx.registry, reg_listener, &ctx);
    W.display_roundtrip(dpy);
    W.display_roundtrip(dpy);

    if (!ctx.sc_mgr || !ctx.shm || ctx.n_outputs == 0) {
        if (ctx.registry) W.proxy_destroy(ctx.registry);
        W.display_disconnect(dpy);
        lua_pushnil(L);
        lua_pushstring(L, "zwlr_screencopy_manager_v1 or wl_shm unavailable");
        return 2;
    }

    struct wl_proxy *target_out = ctx.outputs[0].proxy;
    if (port && port[0] != '\0') {
        target_out = NULL;
        for (int i = 0; i < ctx.n_outputs; i++) {
            if (strcmp(ctx.outputs[i].name, port) == 0) {
                target_out = ctx.outputs[i].proxy;
                break;
            }
        }
        if (!target_out) {
            W.proxy_destroy(ctx.registry);
            W.display_disconnect(dpy);
            lua_pushnil(L);
            lua_pushfstring(L, "output not found: %s", port);
            return 2;
        }
    }

    sc_frame_state_t st;
    memset(&st, 0, sizeof(st));
    struct wl_proxy *frame = W.proxy_marshal_flags(ctx.sc_mgr, 0, &sc_frame_iface, 1, 0, NULL, 0, target_out);
    W.proxy_add_listener(frame, frame_listener, &st);
    while (!st.got_buffer && !st.failed) {
        if (W.display_dispatch(dpy) < 0) break;
    }

    if (!st.got_buffer || st.failed || st.width == 0 || st.height == 0) {
        W.proxy_marshal_flags(frame, 1, NULL, 1, WL_MARSHAL_FLAG_DESTROY);
        W.proxy_destroy(ctx.registry);
        W.display_disconnect(dpy);
        lua_pushnil(L);
        lua_pushstring(L, "screencopy frame failed");
        return 2;
    }

    size_t size = (size_t)st.stride * (size_t)st.height;
    int fd = (int)syscall(SYS_memfd_create, "ht-screencopy", 0);
    if (fd < 0 || ftruncate(fd, (off_t)size) < 0) {
        if (fd >= 0) close(fd);
        W.proxy_marshal_flags(frame, 1, NULL, 1, WL_MARSHAL_FLAG_DESTROY);
        W.proxy_destroy(ctx.registry);
        W.display_disconnect(dpy);
        lua_pushnil(L);
        lua_pushstring(L, "failed to allocate shm buffer");
        return 2;
    }

    unsigned char *shm_data = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (shm_data == MAP_FAILED) {
        close(fd);
        W.proxy_marshal_flags(frame, 1, NULL, 1, WL_MARSHAL_FLAG_DESTROY);
        W.proxy_destroy(ctx.registry);
        W.display_disconnect(dpy);
        lua_pushnil(L);
        lua_pushstring(L, "mmap failed");
        return 2;
    }

    struct wl_proxy *pool = W.proxy_marshal_flags(ctx.shm, 0, &wl_shm_pool_iface, 1, 0, NULL, fd, (int32_t)size);
    struct wl_proxy *buf = W.proxy_marshal_flags(pool, 0, &wl_buffer_iface, 1, 0, NULL, 0, (int32_t)st.width, (int32_t)st.height, (int32_t)st.stride, st.format);
    W.proxy_marshal_flags(frame, 0, NULL, 1, 0, buf);

    while (!st.ready && !st.failed) {
        if (W.display_dispatch(dpy) < 0) break;
    }

    int ok = 0;
    if (st.ready && !st.failed) {
        int is_bgr = (st.format == 0x34324241u || st.format == 0x34324258u); /* ABGR8888 / XBGR8888 */
        int opaque = (st.format == 1u || st.format == 0x34324258u);         /* XRGB8888 / XBGR8888 */
        int y_inv = (st.flags & 1u) != 0;

        cairo_surface_t *surf = C.image_surface_create(CAIRO_FORMAT_ARGB32, (int)st.width, (int)st.height);
        if (surf && C.surface_status(surf) == CAIRO_STATUS_SUCCESS) {
            unsigned char *dst = fn_image_surface_get_data(surf);
            int dst_stride = fn_image_surface_get_stride(surf);
            for (uint32_t y = 0; y < st.height; y++) {
                uint32_t sy = y_inv ? (st.height - 1 - y) : y;
                const uint32_t *srow = (const uint32_t *)(shm_data + (size_t)sy * st.stride);
                uint32_t *drow = (uint32_t *)(dst + (size_t)y * (size_t)dst_stride);
                for (uint32_t x = 0; x < st.width; x++) {
                    uint32_t p = srow[x];
                    if (is_bgr) {
                        uint32_t r = p & 0xffu;
                        uint32_t g = (p >> 8) & 0xffu;
                        uint32_t b = (p >> 16) & 0xffu;
                        uint32_t a = opaque ? 0xffu : ((p >> 24) & 0xffu);
                        p = (a << 24) | (r << 16) | (g << 8) | b;
                    } else if (opaque) {
                        p |= 0xff000000u;
                    }
                    drow[x] = p;
                }
            }
            fn_surface_mark_dirty(surf);
            ok = (C.surface_write_to_png(surf, dst_path) == CAIRO_STATUS_SUCCESS);
            C.surface_destroy(surf);
        }
    }

    munmap(shm_data, size);
    close(fd);
    W.proxy_marshal_flags(buf, 0, NULL, 1, WL_MARSHAL_FLAG_DESTROY);
    W.proxy_marshal_flags(pool, 1, NULL, 1, WL_MARSHAL_FLAG_DESTROY);
    W.proxy_marshal_flags(frame, 1, NULL, 1, WL_MARSHAL_FLAG_DESTROY);
    W.proxy_destroy(ctx.registry);
    W.display_disconnect(dpy);

    if (!ok) {
        lua_pushnil(L);
        lua_pushstring(L, "failed to capture or write PNG");
        return 2;
    }
    lua_pushboolean(L, 1);
    return 1;
}

static const luaL_Reg funcs[] = {
    { "image_size", l_image_size },
    { "composite", l_composite },
    { "capture_output", l_capture_output },
    { NULL, NULL }
};

int luaopen_screenshot_render(lua_State *L) {
    luaL_newlib(L, funcs);
    return 1;
}
