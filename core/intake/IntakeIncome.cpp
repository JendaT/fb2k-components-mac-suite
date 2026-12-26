//
//  IntakeIncome.cpp
//  foo_jl_intake
//

#include "intake/IntakeIncome.h"

#include "intake/IntakeJson.h"

JL_COMPONENT_BEGIN(intake)

IncomeParseResult parseIncomeFolders(const Json &data, path::Style style) {
    IncomeParseResult out;
    const Json::Array *list = data.asArray();
    if (!list) {
        out.error = data.isNull() ? "income data is null" : "income data is not an array";
        return out;
    }
    out.ok = true;
    for (const Json &entry : *list) {
        const std::string *path = stringOf(entry.find("path"));
        if (!path || !path::isAbsolute(*path, style)) {
            out.skipped++;
            continue;
        }
        IncomeFolder folder;
        folder.path = *path;
        folder.name = entry.stringOr("name");
        const Json *exists = entry.find("exists");
        if (exists && exists->asBool()) folder.exists = *exists->asBool();
        out.folders.push_back(std::move(folder));
    }
    return out;
}

JL_COMPONENT_END
