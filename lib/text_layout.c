/* Measure plain popup text with the same Pango font and wrapping as hyprtoolkit.
 * The runner already loads Pango; resolve its API without adding build inputs. */
#include <dlfcn.h>
#include <lua.h>
#include <lauxlib.h>
#include <string.h>

typedef struct PangoFontMap FontMap;
typedef struct PangoContext Context;
typedef struct PangoLayout Layout;
typedef struct PangoLayoutLine Line;
typedef struct PangoFontDescription Font;
typedef struct { int x, y, width, height; } Rect;
typedef struct {
    FontMap *(*font_map)(void);
    Context *(*context)(FontMap *);
    Layout *(*layout)(Context *);
    Font *(*font)(const char *);
    void (*font_size)(Font *, int);
    void (*set_font)(Layout *, const Font *);
    void (*free_font)(Font *);
    void (*text)(Layout *, const char *, int);
    void (*width)(Layout *, int);
    void (*wrap)(Layout *, int);
    int (*count)(Layout *);
    Line *(*line)(Layout *, int);
    int (*start)(Line *);
    int (*length)(Line *);
    void (*line_extents)(Line *, Rect *, Rect *);
    const char *(*get_text)(Layout *);
    void (*unref)(void *);
} Api;
static Api p;

static int fit(lua_State *L) {
    size_t len;
    const char *text = luaL_checklstring(L, 1, &len);
    const char *family = luaL_checkstring(L, 2);
    int pt = luaL_checkinteger(L, 3), width = luaL_checkinteger(L, 4);
    int lines = luaL_checkinteger(L, 5);
    if (len == 0 || lines < 1 || width < 1) {
        lua_newtable(L);
        lua_pushinteger(L, 0);
        return 2;
    }

    enum { SCALE = 1024, WRAP_WORD_CHAR = 2 };
    Context *ctx = p.context(p.font_map());
    Layout *layout = p.layout(ctx);
    Font *font = p.font(family);
    p.font_size(font, pt * SCALE);
    p.set_font(layout, font);
    p.free_font(font);
    p.unref(ctx);

    p.width(layout, width * SCALE);
    p.wrap(layout, WRAP_WORD_CHAR);
    p.text(layout, text, len);
    if (p.count(layout) > lines) {
        Line *last = p.line(layout, lines - 1);
        int end = p.start(last) + p.length(last);
        /* The prefix is UTF-8. Remove whole code points until the ellipsis fits. */
        const char ellipsis[] = "\xe2\x80\xa6";
        luaL_Buffer buf;
        char *preview = luaL_buffinitsize(L, &buf, end + sizeof ellipsis);
        memcpy(preview, text, end);
        do {
            while (end > 0 && strchr(" \t\r\n", text[end - 1])) --end;
            memcpy(preview + end, ellipsis, sizeof ellipsis);
            p.text(layout, preview, end + sizeof ellipsis - 1);
            if (p.count(layout) <= lines || end == 0) break;
            do { --end; } while (end > 0 && (text[end] & 0xc0) == 0x80);
        } while (1);
        luaL_pushresultsize(&buf, end + sizeof ellipsis - 1);
    }
    text = p.get_text(layout);
    int count = p.count(layout), height = 0;
    lua_createtable(L, count, 0);
    for (int i = 0; i < count; i++) {
        Line *line = p.line(layout, i);
        Rect logical;
        p.line_extents(line, NULL, &logical);
        height += logical.height + 1;
        int start = p.start(line), end = start + p.length(line);
        while (end > start && strchr(" \t\r\n", text[end - 1])) --end;
        lua_createtable(L, 2, 0);
        lua_pushlstring(L, text + start, end - start);
        lua_rawseti(L, -2, 1);
        lua_pushinteger(L, logical.height + 1);
        lua_rawseti(L, -2, 2);
        lua_rawseti(L, -2, i + 1);
    }
    p.unref(layout);
    lua_pushinteger(L, height);
    return 2;
}

int luaopen_text_layout(lua_State *L) {
#define LOAD(member, symbol) \
    if (!(p.member = dlsym(RTLD_DEFAULT, #symbol))) \
        return luaL_error(L, "text_layout: missing %s", #symbol)
    LOAD(font_map, pango_cairo_font_map_get_default);
    LOAD(context, pango_font_map_create_context);
    LOAD(layout, pango_layout_new);
    LOAD(font, pango_font_description_from_string);
    LOAD(font_size, pango_font_description_set_size);
    LOAD(set_font, pango_layout_set_font_description);
    LOAD(free_font, pango_font_description_free);
    LOAD(text, pango_layout_set_text);
    LOAD(width, pango_layout_set_width);
    LOAD(wrap, pango_layout_set_wrap);
    LOAD(count, pango_layout_get_line_count);
    LOAD(line, pango_layout_get_line_readonly);
    LOAD(start, pango_layout_line_get_start_index);
    LOAD(length, pango_layout_line_get_length);
    LOAD(line_extents, pango_layout_line_get_pixel_extents);
    LOAD(get_text, pango_layout_get_text);
    LOAD(unref, g_object_unref);
#undef LOAD
    lua_pushcfunction(L, fit);
    return 1;
}
