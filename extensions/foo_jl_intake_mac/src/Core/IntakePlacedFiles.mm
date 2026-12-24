//
//  IntakePlacedFiles.mm
//  foo_jl_intake
//

#include "IntakePlacedFiles.h"

#include "IntakeSettingsParse.h"

namespace intake JL_HIDDEN {

namespace {

std::string joinPath(const std::string &directory, const std::string &name) {
    return directory + (directory.empty() || directory.back() != '/' ? "/" : "") + name;
}

} // anonymous namespace

bool libraryPathFor(const PlacedRootFiles &root, size_t index, std::string &out) {
    out.clear();
    if (index >= root.files.size()) return false;
    const std::string target = lexicalAbsolutePath(root.targetPath);
    if (target.empty()) return false;
    out = lexicalAbsolutePath(joinPath(target, root.files[index].path));
    return !out.empty();
}

} // namespace intake
