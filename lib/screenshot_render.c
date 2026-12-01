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

static const luaL_Reg funcs[] = {
    { "image_size", l_image_size },
    { "composite", l_composite },
    { NULL, NULL }
};

int luaopen_screenshot_render(lua_State *L) {
    luaL_newlib(L, funcs);
    return 1;
}
