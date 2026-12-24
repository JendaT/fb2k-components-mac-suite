//
//  IntakePlacedFiles.cpp
//  foo_jl_intake
//

#include "intake/IntakePlacedFiles.h"

#include "intake/IntakeSettingsParse.h"

JL_COMPONENT_BEGIN(intake)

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

JL_COMPONENT_END
