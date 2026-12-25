//
//  IntakeTagWriteFormTests.cpp
//  foo_jl_intake
//

#include "intake/IntakeTagWriteForm.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

TEST(words) {
    const struct {
        TagWriteForm form;
        const char *word;
    } forms[] = {{TagWriteForm::Store, "store"},
                 {TagWriteForm::Write, "write"},
                 {TagWriteForm::Undo, "undo"},
                 {TagWriteForm::Clear, "clear"},
                 {TagWriteForm::Recover, "recover"}};
    for (const auto &each : forms) {
        TagWriteForm back = each.form == TagWriteForm::Store ? TagWriteForm::Write : TagWriteForm::Store;
        CHECK(std::string(tagWriteFormWord(each.form)) == each.word, each.word);
        CHECK(parseTagWriteFormWord(each.word, back) && back == each.form, each.word);
    }
    TagWriteForm kept = TagWriteForm::Undo;
    for (const char *other : {"", "Store", "store ", "all-better"}) {
        CHECK(!parseTagWriteFormWord(other, kept) && kept == TagWriteForm::Undo, "no other word");
    }
}
