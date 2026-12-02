/* Edit the same Pango description that hyprtoolkit passes to its text renderer.
 * Pango is already loaded by the runner; no additional build inputs are needed. */
#include <dlfcn.h>
#include <lua.h>
#include <lauxlib.h>

typedef struct PangoFontDescription Font;
static Font *(*parse)(const char *);
static void (*set_weight)(Font *, int);
static char *(*serialize)(const Font *);
static void (*free_font)(Font *);
static void (*free_string)(void *);

static int with_weight(lua_State *L) {
    const char *description = luaL_checkstring(L, 1);
    int weight = luaL_checkinteger(L, 2);
    Font *font = parse(description);
    set_weight(font, weight);
    char *result = serialize(font);
    free_font(font);
    lua_pushstring(L, result);
    free_string(result);
    return 1;
}

int luaopen_font_description(lua_State *L) {
#define LOAD(member, symbol) \
    if (!(member = dlsym(RTLD_DEFAULT, #symbol))) \
        return luaL_error(L, "font_description: missing %s", #symbol)
    LOAD(parse, pango_font_description_from_string);
    LOAD(set_weight, pango_font_description_set_weight);
    LOAD(serialize, pango_font_description_to_string);
    LOAD(free_font, pango_font_description_free);
    LOAD(free_string, g_free);
#undef LOAD
    lua_pushcfunction(L, with_weight);
    return 1;
}
