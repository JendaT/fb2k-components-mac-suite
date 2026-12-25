#include <dlfcn.h>
#include <unistd.h>
#include <filesystem>
#include <fstream>
#include <iterator>
#include "common/tests/Check.h"

// Two components bring different versions of the core's inline headers into one process: each has to run its own. The
// loader merges exported weak functions of different bundles, so this rests on JL_HIDDEN in core/common/Base.h.
// Libraries are built from the headers as they are and from a copy with other texts; a second pair, with JL_HIDDEN
// emptied, has to get mixed up, or the first pair shows nothing.
namespace fs = std::filesystem;

namespace {
const fs::path kRepo = fs::path(JL_FIXTURES).parent_path().parent_path().parent_path().parent_path();

const char* const kLibrary = R"(
#include "../../shared/JLPlayRouterCore.h"
#include "common/DependencyGate.h"
#include "common/DragEntities.h"
#include "common/LinkPaths.h"
#include "common/PlaylistKinds.h"
extern "C" __attribute__((visibility("default"))) const char* texts() {
    static std::string all;
    all = jl_router::lockName() + "|" + jl::link_paths::ownSyncKey("x.") + "|" + jl::dependency::releaseAssetURL("r", "t", "a") + "|" +
          std::string(jl::drag::keyName(jl::drag::Key::Contents)) + "|" +
          jl::kinds::format({{"01234567-89AB-CDEF-0123-456789ABCDEF", "a:b"}});
    return all.c_str();
}
)";
const std::string kTexts = "JL Browser: plays in Now Playing (router 1)|x.link_paths.sync|https://github.com/r/releases/download/t/a|locs|01234567-89AB-CDEF-0123-456789ABCDEF a:b\n";
const std::string kOtherTexts = "JL Browser: plays in Now Playing (other 1)|x.link_paths.other|https://github.com/r/releases/other/t/a|other|01234567-89AB-CDEF-0123-456789ABCDEF=a:b\n";

std::string readAll(const fs::path& file) {
    std::ifstream in(file, std::ios::binary);
    return {std::istreambuf_iterator<char>(in), {}};
}
void replaceIn(const fs::path& file, const std::string& from, const std::string& to) {
    std::string text = readAll(file);
    const std::size_t at = text.find(from);
    CHECK(at != std::string::npos);
    if (at == std::string::npos) return;
    std::ofstream(file, std::ios::binary) << text.replace(at, from.size(), to);
}
bool run(const std::string& command) { return std::system(command.c_str()) == 0; }

struct Folder {
    fs::path path;
    Folder() {
        std::string name = (fs::temp_directory_path() / "jl_versions.XXXXXX").string();
        if (mkdtemp(name.data())) path = name;
    }
    ~Folder() {
        std::error_code ignored;
        if (!path.empty()) fs::remove_all(path, ignored);
    }
};

// The library's path. At -O0, so that a call to an inline function stays one.
fs::path build(const fs::path& folder, bool other, bool hidden) {
    const fs::path root = folder / (std::string(other ? "other" : "own") + (hidden ? "" : "_exported"));
    const fs::path common = root / "core/common";
    fs::create_directories(common);
    fs::create_directories(root / "shared");
    for (const auto& entry : fs::directory_iterator(kRepo / "core/common")) {
        if (entry.path().extension() == ".h") fs::copy_file(entry.path(), common / entry.path().filename());
    }
    fs::copy_file(kRepo / "shared/JLPlayRouterCore.h", root / "shared/JLPlayRouterCore.h");
    if (other) {
        replaceIn(common / "PlayRouterCore.h", "Now Playing (router \" +", "Now Playing (other \" +");
        replaceIn(common / "LinkPaths.h", "prefix + \"link_paths.sync\"", "prefix + \"link_paths.other\"");
        replaceIn(common / "DependencyGate.h", "\"/releases/download/\"", "\"/releases/other/\"");
        replaceIn(common / "DragEntities.h", "\"locs\"}", "\"other\"}");
        replaceIn(common / "PlaylistKinds.h", "text += ' '", "text += '='");
    }
    if (!hidden) replaceIn(common / "Base.h", "__attribute__((visibility(\"hidden\")))", "");
    fs::create_directories(root / "source/library");
    const fs::path source = root / "source/library/library.cpp", library = root / "library.dylib";
    std::ofstream(source) << kLibrary;
    CHECK(run("clang++ -std=c++20 -O0 -mmacosx-version-min=12.0 -dynamiclib -I'" + (root / "core").string() + "' '" + source.string() +
              "' -o '" + library.string() + "'"));
    return library;
}

std::string textsOf(const fs::path& library) {
    void* image = dlopen(library.c_str(), RTLD_NOW | RTLD_GLOBAL);
    if (!image) return dlerror();
    const auto texts = reinterpret_cast<const char* (*)()>(dlsym(image, "texts"));
    return texts ? texts() : "no function";
}
// Whether it exports a name of the namespace jl, by the mangled names.
bool exportsCore(const fs::path& library) { return run("nm -gU '" + library.string() + "' | grep -q 'N[A-Z]*2jl'"); }
}

TEST(eachRunsItsOwn) {
    const Folder folder;
    CHECK(!folder.path.empty());
    if (folder.path.empty()) return;
    const fs::path own = build(folder.path, false, true), other = build(folder.path, true, true);
    CHECK(!exportsCore(own) && !exportsCore(other));
    CHECK_EQ(textsOf(own), kTexts);
    CHECK_EQ(textsOf(other), kOtherTexts);

    const fs::path mixed = build(folder.path, false, false), mixedOther = build(folder.path, true, false);
    CHECK(exportsCore(mixed) && exportsCore(mixedOther));
    CHECK_EQ(textsOf(mixed), kTexts);
    CHECK_EQ(textsOf(mixedOther), kTexts);             // the first one's code
}
