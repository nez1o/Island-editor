"""Makes the Switch copy of modkit.cpp from Project Horizons': the same mod loader, with what it takes from the PC's C++
library (files, std::thread, std::mutex, steady_clock, the Luau compiler) swapped for modkit_switch.hpp's.
usage: python port_modkit.py <Horizons/modkit/src/modkit.cpp> <out modkit.cpp>
Each change must match exactly: when Horizons' modkit.cpp changes there, this stops and says which one."""
import sys

src, out = sys.argv[1], sys.argv[2]
text = open(src, encoding="utf-8", newline="").read()
nl = "\r\n" if "\r\n" in text else "\n"
text = text.replace("\r\n", "\n")


def swap(old, new, count=1):
    global text
    found = text.count(old)
    if found != count:
        sys.exit(f"port_modkit: expected {count} of this in modkit.cpp, found {found}:\n{old}")
    text = text.replace(old, new)


swap("#include <filesystem>\n#include <fstream>\n", "")
swap("#include <sstream>\n", "")
swap("#include <thread>\n", "")
swap('#include "lualib.h"\n', '#include "lualib.h"\n#include "modkit_switch.hpp"\n')

swap("using Clock = std::chrono::steady_clock;", "using Clock = mkswitch::Clock;")
swap("    std::mutex lock;  // all but the ui's", "    mkswitch::Mutex lock;  // all but the ui's")
swap("    std::mutex ui_lock;  // the rest", "    mkswitch::Mutex ui_lock;  // the rest")
swap("    std::map<std::thread::id, Thread> threads;", "    std::map<uintptr_t, Thread> threads;  // by nn::os::ThreadType")

# A thread's Lua stack is kept for as long as the game runs: its nn::os::ThreadType is known, not when it ends
swap("    thread_local Life life;", "    static Life life;  // Switch: one for all, never ended")
# The deadline check reads the clock on every 256th call only: one counter for all, as one thread runs Luau at a time
swap("    static thread_local uint32_t calls = 0;", "    static uint32_t calls = 0;")
swap("    const auto id = std::this_thread::get_id();", "    const auto id = mkswitch::thread_id();")

swap("    for (std::istringstream trace(lua_debugtrace(L)); std::getline(trace, line);)",
     "    for (mkswitch::Parts trace(lua_debugtrace(L), '\\n'); trace.next(line);)")
swap("    for (std::istringstream all(folder + name); std::getline(all, part, '/');) {",
     "    for (mkswitch::Parts all(folder + name, '/'); all.next(part);) {")

# The mods come as bytecode (tools/luauc): Luau's compiler needs C++ exceptions, which the module has none of
swap("""std::string compile(const std::string& source) {
    lua_CompileOptions options{};
    options.optimizationLevel = 1;
    options.debugLevel = 1;
    size_t size = 0;
    char* code = luau_compile(source.data(), source.size(), &options, &size);
    std::string text(code, size);
    std::free(code);
    return text;
}""", """const std::string& compile(const std::string& source) { return source; }  // Switch: bytecode already (tools/luauc)""")
swap("const std::string& source) {\n    const std::string code = compile(source);\n",
     "const std::string& source) {\n    const std::string& code = compile(source);\n")

# The module's own heap is small (Lua's memory is the game's): a library's bytecode loads from where it is, not a copy
swap("    if (lib && found != end) source.assign(found->source, found->size);\n",
     "    if (lib && found != end) {}  // Switch: loaded from the library's own bytes, below\n")
swap("    const bool good = load_chunk(T, lib ? name : mod + \"/\" + path, source) && traced_pcall(T, 0, 1) == LUA_OK;\n",
     "    const bool good = (lib ? luau_load(T, (\"=\" + name).c_str(), found->source, found->size, 0) == 0\n"
     "                           : load_chunk(T, mod + \"/\" + path, source)) && traced_pcall(T, 0, 1) == LUA_OK;\n")

swap("""std::filesystem::path path_of(const mk_state* s, const std::string& path) {
    const std::string full = std::string(s->host.mods_dir) + "/" + path;
    return std::u8string(full.begin(), full.end());
}

bool read_file(const std::filesystem::path& path, std::string* text) {
    std::ifstream file(path, std::ios::binary);
    if (!file) return false;

    text->assign(std::istreambuf_iterator<char>(file), {});
    if (text->starts_with("\\xEF\\xBB\\xBF")) text->erase(0, 3);
    return true;
}""", """std::string path_of(const mk_state* s, const std::string& path) { return std::string(s->host.mods_dir) + "/" + path; }

bool read_file(const std::string& path, std::string* text) { return mkswitch::read_file(path.c_str(), text); }""")

# Only to load a mod again while the game runs, which the console doesn't: its files were checked when they were built
swap("""    std::error_code ec;
    for (const auto& file : std::filesystem::recursive_directory_iterator(path_of(s, mod), ec)) {
        std::string source;
        if (file.path().extension() != ".luau" || !read_file(file.path(), &source)) continue;

        const std::string code = compile(source);
        if (code[0]) continue;  // 0: an error, ":line: what"
        const auto name = file.path().lexically_relative(path_of(s, mod)).generic_u8string();
        report(s, mod, mod + "/" + std::string(name.begin(), name.end()) + code.substr(1));
        return false;
    }
    return true;""", """    return true;  // Switch: tools/luauc checked them""")

# Lua's memory comes from the game's own heap (a real Switch leaves the module's .bss too little room): host.cpp's
swap("""    if (!size) {
        std::free(p);
        return nullptr;
    }
    const ModUse* use = s->current ? s->current->mod : nullptr;""", """    if (!size) {
        mkswitch::lua_free(p, before);
        return nullptr;
    }
    const ModUse* use = s->current ? s->current->mod : nullptr;""")
swap("""        s->refused = true;
        return nullptr;
    }
    return std::realloc(p, size);""", """        s->refused = true;
        return nullptr;
    }
    return mkswitch::lua_realloc(p, before, size);""")

for left in ("std::filesystem", "std::ifstream", "std::istringstream", "std::this_thread", "std::thread::", "thread_local",
             "std::mutex", "luau_compile", "steady_clock"):
    if left in text:
        sys.exit(f"port_modkit: {left} is still used in modkit.cpp")

header = ("// Made by switch-lua/tools/port_modkit.py from Project Horizons' modkit/src/modkit.cpp: change that one, or the script.\n")
open(out, "w", encoding="utf-8", newline="").write((header + text).replace("\n", nl))
print("port_modkit: wrote", out)
