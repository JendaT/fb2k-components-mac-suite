//
//  ImportPathsTests.cpp
//  foo_simplaylist_mac
//
//  What an import reads for a URL, as the Mac recorded it (fixtures/import-locations.tsv), the same with Windows paths, and
//  the order by name.
//

#define _CRT_SECURE_NO_WARNINGS     // getenv
#include "FixtureFile.h"
#include "TestHarness.h"
#include "simplaylist/ImportPaths.h"

using namespace jl::simplaylist;
using jl::path::Style;

namespace {

std::vector<std::string> planned(const std::vector<std::string> &urls, bool keepOrder, Style style = Style::Posix) {
    std::vector<ImportSource> sources;
    for (const std::string &url : urls) {
        if (auto source = importSourceOfUrl(url, style)) sources.push_back(std::move(*source));
    }
    std::vector<std::string> out;
    for (const ImportSource &source : planImportSources(std::move(sources), keepOrder, orderByNumericName)) out.push_back(source.location);
    return out;
}

}  // namespace

int main() {
    using List = std::vector<std::string>;
    g_context = "locations";
    fixture::checkTable("import-locations.tsv", 1, [](const fixture::Fields &in) -> fixture::Fields {
        const auto source = importSourceOfUrl(in[0], Style::Posix);
        return {!source || source->location.empty() ? "(none)" : source->location, source && source->name ? *source->name : "(none)"};
    });

    g_context = "web and file";
    const auto web = importSourceOfUrl("Tidal://track/1");
    CHECK(web && web->isWeb && web->scheme == "Tidal", "a web URL's scheme, as written");
    CHECK(!importSourceOfUrl("file:///m/x.mp3", Style::Posix)->isWeb && !importSourceOfUrl("/m/x.mp3", Style::Posix)->isWeb, "files");

    g_context = "Windows";
    const auto drive = importSourceOfUrl("file:///C:/Music/10%20b.flac", Style::Windows);
    CHECK(drive && drive->location == "C:\\Music\\10 b.flac" && drive->name == "10 b.flac", "a drive");
    const auto share = importSourceOfUrl("file://server/share/x.mp3", Style::Windows);
    CHECK(share && share->location == "\\\\server\\share\\x.mp3" && share->name == "x.mp3", "a share");
    CHECK(importSourceOfPath("file://C:\\a\\b.mp3", Style::Windows)->name == "b.mp3", "the host's own path");

    g_context = "order";
    CHECK((planned({"file:///m/10.mp3", "https://x.org/9.mp3", "file:///m/%FF", "bad url \xff", "file:///m/a.mp3", "file:///m/B.mp3"}, false) ==
           List{"https://x.org/9.mp3", "/m/10.mp3", "/m/a.mp3", "/m/B.mp3"}), "by name, numbers as numbers, no case");
    CHECK((planned({"tidal://track/2", "tidal://track/1"}, true) == List{"tidal://track/2", "tidal://track/1"}), "as given");
    CHECK((orderByNumericName({"b", std::nullopt, "a", "a"}) == std::vector<size_t>{1, 2, 3, 0}), "equal names stay in order");
    int asked = 0;
    const auto reversed = planImportSources({*importSourceOfPath("a"), *importSourceOfPath("b")}, false, [&](const auto &names) {
        asked += (int)names.size();
        return std::vector<size_t>{1, 0};
    });
    CHECK(asked == 2 && reversed.size() == 2 && reversed[0].location == "b", "the system's own order");

    g_context = "the host's paths";
    CHECK(importSourceOfPath("mac-volume://X/a/1.mp3")->name == "1.mp3", "its name");
    CHECK(!importSourceOfPath("bad \xff"), "not text");
    CHECK(planImportSources({*importSourceOfPath("")}, true, nullptr).empty(), "an empty one goes nowhere");
    TEST_MAIN_END();
}
