//
//  IntakeTagWriteForm.cpp
//  foo_jl_intake
//

#include "intake/IntakeTagWriteForm.h"

JL_COMPONENT_BEGIN(intake)

const char *tagWriteFormWord(TagWriteForm form) {
    switch (form) {
        case TagWriteForm::Store: return "store";
        case TagWriteForm::Write: return "write";
        case TagWriteForm::Undo: return "undo";
        case TagWriteForm::Clear: return "clear";
        case TagWriteForm::Recover: return "recover";
    }
    return "write";
}

bool parseTagWriteFormWord(std::string_view word, TagWriteForm &out) {
    static const TagWriteForm kForms[] = {TagWriteForm::Store, TagWriteForm::Write, TagWriteForm::Undo,
                                          TagWriteForm::Clear, TagWriteForm::Recover};
    for (TagWriteForm f : kForms) {
        if (word == tagWriteFormWord(f)) {
            out = f;
            return true;
        }
    }
    return false;
}

JL_COMPONENT_END
