//
//  SharedVersionsMain.cpp
//  foo_simplaylist_mac
//
//  The other side of Scripts/check_shared_versions.sh (p7-design K16): loads dylibs built from Tests/SharedVersionsLib.cpp
//  (the router), Tests/SharedVersionsPasteboardLib.mm (the pasteboard) or Tests/SharedVersionsKindsLib.cpp (the playlist
//  kinds), in the order given, into one process with RTLD_NOW | RTLD_GLOBAL (the load under which this system's loader
//  coalesces weak definitions across images), and asks each for its version: the folded constant
//  (jl_shared_versions_constant) and a name an inline function of the header made (jl_shared_versions_name), which ends
//  in "(<tag> <version>)": the router's lock name, the pasteboard's entity v, the kinds contract's versionName().
//
//  Usage: shared_versions_main own|mixed <tag> <dylib> <version> [<dylib> <version> ...]
//    own    every dylib's name carries its own version (the header's hygiene holds)
//    mixed  at least one carries another's (the control: with the visibility pragmas taken out, the loader mixes them)
//  Either way every constant must be the dylib's own: the compiler folds it, so a mismatch means a wrong build.
//  Exits 0 when the expectation holds, 1 when it doesn't, 2 on bad usage.
//
//  No "Tests" suffix in the name, so run_tests.sh doesn't make a suite binary of it.
//

#include <dlfcn.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

int main(int argc, char **argv) {
    if (argc < 5 || (argc - 3) % 2 != 0) {
        fprintf(stderr, "Usage: %s own|mixed <tag> <dylib> <version> [<dylib> <version> ...]\n", argv[0]);
        return 2;
    }
    const std::string mode = argv[1];
    if (mode != "own" && mode != "mixed") {
        fprintf(stderr, "ERROR: mode is own or mixed, not %s\n", argv[1]);
        return 2;
    }
    const std::string tag = argv[2];
    int other = 0;  // dylibs whose name carries another version
    for (int arg = 3; arg + 1 < argc; arg += 2) {
        const char *path = argv[arg];
        const char *slash = strrchr(path, '/');
        const char *file = slash ? slash + 1 : path;
        const int version = atoi(argv[arg + 1]);
        void *image = dlopen(path, RTLD_NOW | RTLD_GLOBAL);
        if (image == nullptr) {
            printf("    FAIL dlopen %s: %s\n", path, dlerror());
            return 1;
        }
        const auto constant = reinterpret_cast<int (*)()>(dlsym(image, "jl_shared_versions_constant"));
        const auto nameOf = reinterpret_cast<const char *(*)()>(dlsym(image, "jl_shared_versions_name"));
        if (constant == nullptr || nameOf == nullptr) {
            printf("    FAIL %s exports no version functions\n", path);
            return 1;
        }
        const std::string name = nameOf();
        const std::string suffix = "(" + tag + " " + std::to_string(version) + ")";
        const bool nameOwn = name.size() >= suffix.size() &&
                             name.compare(name.size() - suffix.size(), suffix.size(), suffix) == 0;
        printf("    %s %s: built as %d, constant %d, name \"%s\"\n", nameOwn ? "own  " : "other", file, version,
               constant(), name.c_str());
        if (constant() != version) {
            printf("    FAIL %s: the constant isn't the version it was built with\n", path);
            return 1;
        }
        if (!nameOwn) other++;
    }
    if (mode == "own") return other == 0 ? 0 : 1;
    return other > 0 ? 0 : 1;
}
