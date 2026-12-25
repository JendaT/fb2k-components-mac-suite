//
//  IntakeTagWriteForm.h
//  foo_jl_intake
//
//  The forms of a real tag-apply (tag plan "CLI calls") and their words in
//  a run file.
//

#pragma once

#include <string_view>

#include "common/Base.h"

JL_COMPONENT_BEGIN(intake)

// Store and Write are --choices before and after placement.
enum class TagWriteForm { Store, Write, Undo, Clear, Recover };

const char *tagWriteFormWord(TagWriteForm form);  // "store", "write", "undo", "clear", "recover"
bool parseTagWriteFormWord(std::string_view word, TagWriteForm &out);

JL_COMPONENT_END
