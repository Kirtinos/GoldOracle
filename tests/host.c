#include <stdio.h>
#include <stddef.h>
typedef struct lua_State lua_State;
extern lua_State *luaL_newstate(void);
extern void luaL_openlibs(lua_State *L);
extern int luaL_loadfilex(lua_State *L, const char *f, const char *mode);
extern int lua_pcallk(lua_State *L, int na, int nr, int ef, ptrdiff_t ctx, void *k);
extern const char *lua_tolstring(lua_State *L, int idx, size_t *len);
int main(int argc, char **argv){
  lua_State *L = luaL_newstate(); luaL_openlibs(L);
  if (luaL_loadfilex(L, argv[1], NULL) || lua_pcallk(L, 0, 0, 0, 0, NULL)) {
    fprintf(stderr, "ERROR: %s\n", lua_tolstring(L, -1, NULL)); return 1; }
  return 0; }
