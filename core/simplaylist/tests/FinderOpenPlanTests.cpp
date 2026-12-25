//
//  FinderOpenPlanTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for FinderOpenPlan: what is asked, changed and said for every state of the two playlists, in order.
//  Run by Scripts/build.sh.
//

#include "simplaylist/FinderOpenPlan.h"
#include "TestHarness.h"

#include <stdexcept>
#include <vector>

using namespace jl::simplaylist;

namespace {

struct Host : FinderOpenHost {
    bool inPlace = true, hasUndo = true, undoes = true, opens = true;
    bool replacedAdd = true, replacedRemove = true, targetAdd = true, throwsOnUndo = false;
    std::string name = "Imports";
    std::vector<std::string> steps, said;

    bool replacementInPlace() override { return steps.push_back("in place?"), inPlace; }
    bool undoAvailable() override { return steps.push_back("undo?"), hasUndo; }
    bool replacedAllows(LockFilter filter) override {
        const bool add = filter == LockFilter::Add;
        return steps.push_back(add ? "add?" : "remove?"), add ? replacedAdd : replacedRemove;
    }
    bool undo() override {
        steps.push_back("undo");
        if (throwsOnUndo) throw std::runtime_error("no");
        return undoes;
    }
    void clear() override { steps.push_back("clear"); }
    void appendToReplaced() override { steps.push_back("append"); }
    std::string targetName() override { return name; }
    bool openTarget(const std::string &wanted) override { return steps.push_back("open " + wanted), opens; }
    bool targetAllows(LockFilter filter) override {
        return steps.push_back(filter == LockFilter::Add ? "target add?" : "target?"), targetAdd;
    }
    void appendToTarget() override { steps.push_back("send"); }
    void say(const std::string &text) override { said.push_back(text); }
};

using Steps = std::vector<std::string>;

void expect(Host host, int64_t behavior, FinderOpenEnd end, const Steps &steps, const std::string &said, const char *what) {
    const FinderOpenResult result = applyFinderOpenOverride(host, behavior);
    CHECK(result.end == end, what);
    CHECK(host.steps == steps, what);
    CHECK(host.said == (said.empty() ? Steps{} : Steps{said}), what);
}

}  // namespace

int main() {
    g_context = "either preference";
    Host host;
    host.inPlace = false;
    for (int64_t behavior : {1, 2}) {
        expect(host, behavior, FinderOpenEnd::Changed, {"in place?"},
               "Finder-open override: the playlist changed before the override could run, leaving it as-is", "it changed");
    }
    expect(Host(), 3, FinderOpenEnd::None, {"in place?"}, "", "a preference nobody knows");

    g_context = "append";
    expect(Host(), 1, FinderOpenEnd::Acted, {"in place?", "undo?", "add?", "undo", "append"}, "", "all well");
    host = Host();
    host.hasUndo = false;
    expect(host, 1, FinderOpenEnd::NoUndo, {"in place?", "undo?"},
           "Finder-open override (append): no undo available, leaving replacement as-is", "no undo");
    host = Host();
    host.replacedAdd = false;
    expect(host, 1, FinderOpenEnd::Locked, {"in place?", "undo?", "add?"},
           "Finder-open override (append): playlist is locked for add, leaving replacement as-is", "locked");
    host = Host();
    host.undoes = false;
    expect(host, 1, FinderOpenEnd::UndoFailed, {"in place?", "undo?", "add?", "undo"},
           "Finder-open override (append): undo failed, leaving replacement as-is", "the undo fails: nothing is added");

    g_context = "send";
    expect(Host(), 2, FinderOpenEnd::Acted, {"in place?", "undo?", "open Imports", "target add?", "undo", "send"}, "", "all well");
    host = Host();
    host.replacedAdd = host.replacedRemove = false;
    expect(host, 2, FinderOpenEnd::Acted, {"in place?", "undo?", "open Imports", "target add?", "undo", "send"}, "",
           "with an undo, the replaced playlist's lock isn't asked");
    host = Host();
    host.name.clear();
    expect(host, 2, FinderOpenEnd::Acted, {"in place?", "undo?", "open Inbox", "target add?", "undo", "send"}, "",
           "no name: the default one");
    host = Host();
    host.hasUndo = false;
    expect(host, 2, FinderOpenEnd::Cleared, {"in place?", "undo?", "remove?", "open Imports", "target add?", "clear", "send"},
           "Finder-open override (send to playlist): no undo available, clearing active playlist", "no undo: cleared");
    host.replacedRemove = false;
    expect(host, 2, FinderOpenEnd::Locked, {"in place?", "undo?", "remove?"},
           "Finder-open override (send to playlist): no undo available and playlist is locked for removal, leaving "
           "replacement as-is", "no undo and no clear: no target is made");
    host = Host();
    host.opens = false;
    expect(host, 2, FinderOpenEnd::NoTarget, {"in place?", "undo?", "open Imports"},
           "Finder-open override: could not find or create target playlist \"Imports\"", "no target");
    host = Host();
    host.targetAdd = false;
    expect(host, 2, FinderOpenEnd::Locked, {"in place?", "undo?", "open Imports", "target add?"},
           "Finder-open override: target playlist \"Imports\" is locked for add, leaving replacement as-is", "target locked");
    CHECK(applyFinderOpenOverride(host, 2).targetLocked, "by the target's lock");
    host = Host();
    host.undoes = false;
    expect(host, 2, FinderOpenEnd::UndoFailed, {"in place?", "undo?", "open Imports", "target add?", "undo"},
           "Finder-open override (send to playlist): undo failed, leaving replacement as-is", "the undo fails: nothing is sent");

    g_context = "a throw";
    host = Host();
    host.throwsOnUndo = true;
    bool threw = false;
    try {
        applyFinderOpenOverride(host, 1);
    } catch (const std::runtime_error &) {
        threw = true;
    }
    CHECK(threw && host.steps.back() == "undo", "goes to the caller, and nothing more is changed");
    TEST_MAIN_END();
}
