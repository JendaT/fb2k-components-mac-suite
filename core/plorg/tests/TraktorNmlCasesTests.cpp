//
//  TraktorNmlCasesTests.cpp
//  foo_plorg
//
//  Random edits and damaged files against tests/fixtures/nml.txt, a line for
//  each of NmlCases.h:
//
//    edit done|refused <hash of the collection and of what the edit makes of it, or why not>
//    damaged <hash of what 1,000 damaged files read as, or why not>
//

#include "common/Codec.h"
#include "common/Numbers.h"
#include "common/tests/Check.h"
#include "plorg/TraktorNml.h"

using namespace jl::plorg;
#include "plorg/tests/NmlCases.h"

#include <fstream>
#include <string>

namespace {

std::string shownHash(const std::string &s) {
    jl::Fnv1a64 h;
    h.add(jl::ByteView(reinterpret_cast<const uint8_t *>(s.data()), s.size()));
    return jl::num::hex(h.state, 16);
}

std::ifstream &recorded() {
    static std::ifstream file(JL_FIXTURES "/nml.txt", std::ios::binary);
    return file;
}

std::string nextLine() {
    std::string line;
    CHECK(static_cast<bool>(std::getline(recorded(), line)));
    return line;
}

} // namespace

TEST(edits) {
    for (uint32_t i = 0; i < nml_cases::kEdits; i++) {
        nml_cases::Random random(i + 1);
        const nml_cases::Document d = nml_cases::document(random);
        std::string err, out, why;
        const auto doc = NmlDocument::parse(NmlBytes::fromString(d.xml), err);
        CHECK(doc != nullptr);
        if (!doc) return;
        const NmlEdit edit = nml_cases::edit<NmlEdit, NmlNewEntry, NmlNewNode>(random, *doc);
        const bool done = applyEdit(*doc, edit, out, err);
        CHECK_EQ("edit " + std::string(done ? "done " : "refused ") + shownHash(d.xml + (done ? out : err)), nextLine());
        if (done) CHECK(verifyEdit(*doc, edit, NmlBytes::fromString(out), [](std::string_view) { return true; }, why));
    }
}

TEST(damagedFiles) {
    for (uint32_t g = 0; g < nml_cases::kDamagedGroups; g++) {
        nml_cases::Random random(5000 + g);
        std::string all;
        for (uint32_t i = 0; i < nml_cases::kDamagedPerGroup; i++) {
            const nml_cases::Document d = nml_cases::document(random);
            const std::string xml = nml_cases::damaged(random, d.xml);
            std::string err;
            const auto doc = NmlDocument::parse(NmlBytes::fromString(xml), err);
            all += doc ? nml_cases::shown(*doc) : "refused: " + err + "\n";
        }
        CHECK_EQ("damaged " + shownHash(all), nextLine());
    }
    std::string more;
    CHECK(!std::getline(recorded(), more));
}
