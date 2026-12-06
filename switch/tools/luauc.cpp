// luauc: compiles .luau files to Luau bytecode the way modkit does (optimization 1, debug 1), for hosts that can't
// compile at run time (the Switch module: no C++ exceptions there, which Luau's compiler needs).
// usage: luauc <in.luau> <out.luauc>   (exit 1 and the error on stderr when it doesn't compile)
#include <cstdio>
#include <cstdlib>
#include <string>

#include "luacode.h"

int main(int argc, char** argv) {
    if (argc != 3) {
        std::fprintf(stderr, "usage: luauc <in.luau> <out.luauc>\n");
        return 2;
    }
    FILE* in = std::fopen(argv[1], "rb");
    if (!in) {
        std::fprintf(stderr, "luauc: can't read %s\n", argv[1]);
        return 2;
    }
    std::string source;
    char buf[65536];
    for (size_t n; (n = std::fread(buf, 1, sizeof buf, in)) > 0;) source.append(buf, n);
    std::fclose(in);
    if (source.rfind("\xEF\xBB\xBF", 0) == 0) source.erase(0, 3);  // as modkit's read_file

    lua_CompileOptions options{};
    options.optimizationLevel = 1;
    options.debugLevel = 1;
    size_t size = 0;
    char* code = luau_compile(source.data(), source.size(), &options, &size);
    if (size == 0 || code[0] == 0) {
        std::fprintf(stderr, "%s%s\n", argv[1], size > 1 ? std::string(code + 1, size - 1).c_str() : ": error");
        std::free(code);
        return 1;
    }
    FILE* out = std::fopen(argv[2], "wb");
    if (!out || std::fwrite(code, 1, size, out) != size) {
        std::fprintf(stderr, "luauc: can't write %s\n", argv[2]);
        return 2;
    }
    std::fclose(out);
    std::free(code);
    return 0;
}
