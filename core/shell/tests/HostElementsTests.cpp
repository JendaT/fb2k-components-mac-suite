//
//  HostElementsTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "shell/HostElements.h"

#include <algorithm>
#include <stdexcept>

using namespace jl;
using namespace jl::shell;

namespace {

struct Element final : HostElement {
    std::vector<std::string> names;
    std::string id, title;
    bool shell = false, throwsOnMatch = false, throwsOnName = false;
    Element(std::vector<std::string> n, std::string i, std::string t) : names(std::move(n)), id(std::move(i)), title(std::move(t)) {}
    bool answersTo(const std::string& name) override {
        if (throwsOnMatch) throw 1;
        return std::find(names.begin(), names.end(), name) != names.end();
    }
    bool isShell() override { return shell; }
    std::string identity() override { return id; }
    std::string displayName() override {
        if (throwsOnName) throw std::runtime_error("no name");
        return title;
    }
};

struct Registry final : HostElements {
    std::vector<Element> all;
    int visited = 0;
    void each(const std::function<bool(HostElement&)>& visit) override {
        for (Element& element : all) {
            ++visited;
            if (!visit(element)) return;
        }
    }
};

/// The shell first, so that it answers before the other element of its name.
Registry sample() {
    Registry r;
    r.all.push_back({{"jl_shell", "both"}, "S", "JL Shell"});
    r.all.back().shell = true;
    r.all.push_back({{"plorg", "both"}, "P", "Playlist Organizer"});
    r.all.push_back({{"plorg", "playlist"}, "Q", ""});
    return r;
}

const auto yes = [](HostElement&) { return true; };

}  // namespace

TEST(theFirstOtherThanTheShellCounts) {
    Registry r = sample();
    CHECK(elementResolves(r, "plorg"));
    CHECK_EQ(r.visited, 2);
    CHECK_EQ(elementIdentity(r, "plorg"), "P");
    CHECK_EQ(elementIdentity(r, "playlist"), "Q");
    CHECK(!elementResolves(r, "jl_shell"));
    CHECK_EQ(elementIdentity(r, "jl_shell"), "");
    CHECK(elementResolves(r, "both"));
    CHECK_EQ(elementIdentity(r, "both"), "P");
}

TEST(namesCompareByteByByte) {
    Registry r = sample();
    CHECK(!elementResolves(r, "Plorg"));
    CHECK(!elementResolves(r, " plorg"));
    CHECK(!elementResolves(r, ""));
    CHECK_EQ(elementIdentity(r, ""), "");
}

TEST(theDisplayNameIsAlsoTheShells) {
    Registry r = sample();
    CHECK_EQ(elementDisplayName(r, "both"), "JL Shell");
    CHECK_EQ(elementDisplayName(r, "plorg"), "Playlist Organizer");
    CHECK_EQ(elementDisplayName(r, "playlist"), "");
    CHECK_EQ(elementDisplayName(r, "none"), "");
    CHECK_EQ(elementDisplayName(r, ""), "");
}

TEST(anElementThatThrowsEndsTheSearch) {
    Registry r = sample();
    r.all[1].throwsOnMatch = true;
    CHECK(!elementResolves(r, "playlist"));
    CHECK_EQ(elementIdentity(r, "playlist"), "");
    CHECK_EQ(elementDisplayName(r, "playlist"), "");
    CHECK_EQ(elementDisplayName(r, "both"), "JL Shell");  // found before it
}

TEST(hostingAndItsReasons) {
    Registry r = sample();
    std::string made;
    const auto make = [&](HostElement& e) { made += e.identity(); return true; };
    CHECK_EQ(hostElement(r, "plorg", make), "");
    CHECK_EQ(made, "P");
    CHECK_EQ(hostElement(r, "", make), "no element name");
    CHECK_EQ(hostElement(r, "tidal", make), "not installed");
    CHECK_EQ(hostElement(r, "both", make), "the shell cannot host itself");  // doesn't go on to plorg
    CHECK_EQ(made, "P");
    CHECK_EQ(hostElement(r, "plorg", [](HostElement&) { return false; }), "the element returned no view controller");
    CHECK_EQ(hostElement(r, "plorg", [](HostElement&) -> bool { throw std::runtime_error("bad view"); }), "the element threw: bad view");
    bool wentThrough = false;
    try {
        (void)hostElement(r, "plorg", [](HostElement&) -> bool { throw 1; });
    } catch (int) {
        wentThrough = true;
    }
    CHECK(wentThrough);
    Registry none;
    CHECK_EQ(hostElement(none, "plorg", yes), "not installed");
}

TEST(census) {
    Registry r = sample();
    r.all[2].throwsOnName = true;
    const auto sort = [](std::vector<std::string>& v) { std::sort(v.begin(), v.end()); };
    const std::vector<std::string> lines = elementCensus(r, sort);
    CHECK_EQ(lines.size(), 3);
    CHECK_EQ(lines[0], "census: 3 ui_element_mac services: (unnamed), JL Shell, Playlist Organizer");
    CHECK_EQ(lines[1], "census: hostable by the shell: playlist -> (unnamed)");
    CHECK(lines[2].starts_with("census: no ui_element_mac (core-internal or not installed): splitter, h-splitter, tabs, playlist-picker, "));
    CHECK(lines[2].ends_with("Spectrum Analyzer, visualisation, visualization, projectM"));
    Registry none;
    CHECK_EQ(elementCensus(none, sort)[0], "census: 0 ui_element_mac services: ");
    CHECK_EQ(elementCensus(none, sort)[1], "census: hostable by the shell: none");
}
