//
//  IntakePlacedFiles.cpp
//  foo_jl_intake
//

#include "intake/IntakePlacedFiles.h"

#include "intake/IntakePath.h"
#include "intake/IntakeSettingsParse.h"

JL_COMPONENT_BEGIN(intake)

bool libraryPathFor(const PlacedRootFiles &root, size_t index, std::string &out, path::Style style) {
    out.clear();
    if (index >= root.files.size()) return false;
    const std::string target = lexicalAbsolutePath(root.targetPath, style);
    if (target.empty()) return false;
    out = lexicalAbsolutePath(pathInFolder(target, root.files[index].path, style), style);
    return !out.empty();
}

JL_COMPONENT_END
