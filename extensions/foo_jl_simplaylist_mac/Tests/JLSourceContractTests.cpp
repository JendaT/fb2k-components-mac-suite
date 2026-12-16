//
//  JLSourceContractTests.cpp
//  foo_simplaylist_mac
//
//  shared/jl_source_contract.h (search design U1-1, section 5.4): every rule a provider's recorded calls can break,
//  each with a log that keeps it and one that breaks it. Clean search and resolve logs; a missing completion, and
//  Quit excusing it; an extra completion; a page after completion and after cancel; calls after Quit; off main; inside
//  the starting call; rows over the limit per kind, limit 0 included; an undeclared kind, out-of-range kinds included;
//  two interleaved tasks, one cancelled; each rule's name.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../../../shared/jl_source_contract.h"
#include "TestHarness.h"

#include <cstdint>
#include <cstring>
#include <vector>

using namespace jl_source_contract;

namespace {

// jl_source_api.h's values, restated: the contract header takes plain numbers so it needs no SDK.
constexpr uint32_t kTrack = 0;
constexpr uint32_t kAlbum = 1;
constexpr uint32_t kArtist = 2;
constexpr uint32_t kStatusOk = 0;
constexpr uint32_t kStatusCancelled = 1;

Event start(uint32_t task) { return Event{EventType::Start, task}; }
Event page(uint32_t task, uint32_t kind, uint32_t count) { return Event{EventType::Page, task, kind, count}; }
Event done(uint32_t task, uint32_t status = kStatusOk) { return Event{EventType::Done, task, 0, 0, status}; }
Event resolved(uint32_t task, uint32_t status = kStatusOk) { return Event{EventType::Resolved, task, 0, 0, status}; }
Event cancel(uint32_t task) { return Event{EventType::Cancel, task}; }
Event quit() { return Event{EventType::Quit}; }

Rules trackRules(uint32_t limit = 10) { return Rules{1u << kTrack, limit}; }
Rules allRules(uint32_t limit = 10) { return Rules{(1u << kTrack) | (1u << kAlbum) | (1u << kArtist), limit}; }

// One violation, of this rule, at this event, for this task.
void checkOne(const std::vector<Violation> &got, Rule rule, size_t index, uint32_t task, const char *what,
              const char *file, int line) {
    g_checks++;
    if (got.size() != 1 || got[0].rule != rule || got[0].index != index || got[0].task != task) {
        FAIL_AT(file, line, "%s: got %zu violation(s), first %s at %zu (task %u); expected %s at %zu (task %u)", what,
                got.size(), got.empty() ? "-" : ruleName(got[0].rule), got.empty() ? (size_t)0 : got[0].index,
                got.empty() ? 0u : got[0].task, ruleName(rule), index, task);
    }
}
#define CHECK_ONE(...) checkOne(__VA_ARGS__, __FILE__, __LINE__)

void testClean() {
    g_context = "clean";
    CHECK(violations({start(1), page(1, kTrack, 4), page(1, kTrack, 6), done(1)}, trackRules()).empty(),
          "a search: pages then one Done");
    CHECK(violations({start(1), resolved(1)}, trackRules()).empty(), "a resolve: one Resolved");
    CHECK(violations({start(1), page(1, kTrack, 0), done(1)}, trackRules(0)).empty(), "limit 0: a totals-only page");
    CHECK(violations({start(1), done(1, 2)}, trackRules()).empty(), "an error status still completes");
    CHECK(violations({}, trackRules()).empty(), "an empty log");
}

void testMissingCompletion() {
    g_context = "missing completion";
    const std::vector<Event> log = {start(7), page(7, kTrack, 3)};
    CHECK_ONE(violations(log, trackRules()), Rule::MissingCompletion, log.size(), 7, "pages and no Done");
    CHECK_ONE(violations({start(2)}, trackRules()), Rule::MissingCompletion, 1, 2, "a task that never delivers");
    CHECK(violations({start(2), quit()}, trackRules()).empty(), "Quit excuses it");
    CHECK(violations({start(2), page(2, kTrack, 1), quit()}, trackRules()).empty(), "Quit after a page excuses it");
    CHECK(violations({page(3, kTrack, 1), done(3)}, trackRules()).empty(), "a task never started isn't held to it");
}

void testExtraCompletion() {
    g_context = "extra completion";
    CHECK_ONE(violations({start(1), done(1), done(1)}, trackRules()), Rule::ExtraCompletion, 2, 1, "two Done");
    CHECK_ONE(violations({start(1), done(1), resolved(1)}, trackRules()), Rule::ExtraCompletion, 2, 1,
              "Done then Resolved");
}

void testAfterCompletion() {
    g_context = "after completion";
    CHECK_ONE(violations({start(1), done(1), page(1, kTrack, 1)}, trackRules()), Rule::AfterCompletion, 2, 1,
              "a page after Done");
    CHECK(violations({start(1), done(1), cancel(1)}, trackRules()).empty(), "the host may cancel a finished task");
}

void testPageAfterCancel() {
    g_context = "page after cancel";
    CHECK_ONE(violations({start(1), cancel(1), page(1, kTrack, 2), done(1, kStatusCancelled)}, trackRules()),
              Rule::PageAfterCancel, 2, 1, "a page after cancel()");
    CHECK(violations({start(1), cancel(1), done(1, kStatusCancelled)}, trackRules()).empty(),
          "cancel(), then Done (cancelled)");
    CHECK_ONE(violations({start(1), cancel(1)}, trackRules()), Rule::MissingCompletion, 2, 1,
              "cancel() doesn't excuse the completion");
}

void testAfterQuit() {
    g_context = "after quit";
    CHECK_ONE(violations({start(1), quit(), page(1, kTrack, 1)}, trackRules()), Rule::AfterQuit, 2, 1,
              "a page after Quit");
    CHECK_ONE(violations({start(1), quit(), done(1)}, trackRules()), Rule::AfterQuit, 2, 1, "Done after Quit");
    CHECK(violations({start(1), done(1), quit()}, trackRules()).empty(), "Quit after everything ended");
}

void testOffMain() {
    g_context = "off main";
    Event offPage = page(1, kTrack, 1);
    offPage.onMain = false;
    CHECK_ONE(violations({start(1), offPage, done(1)}, trackRules()), Rule::OffMain, 1, 1, "a page off main");
    Event offCancel = cancel(1);
    offCancel.onMain = false;
    CHECK_ONE(violations({start(1), offCancel, done(1, kStatusCancelled)}, trackRules()), Rule::OffMain, 1, 1,
              "cancel() off main");
}

void testInsideCall() {
    g_context = "inside call";
    Event early = page(1, kTrack, 1);
    early.insideCall = true;
    CHECK_ONE(violations({start(1), early, done(1)}, trackRules()), Rule::InsideCall, 1, 1,
              "a page from inside search()");
    Event earlyDone = done(1, 2);
    earlyDone.insideCall = true;
    CHECK_ONE(violations({start(1), earlyDone}, trackRules()), Rule::InsideCall, 1, 1,
              "a failure reported from inside search()");
    Event startInside = start(1);
    startInside.insideCall = true;
    CHECK(violations({startInside, done(1)}, trackRules()).empty(), "the host's own Start isn't a provider call");
}

void testOverLimit() {
    g_context = "over limit";
    CHECK(violations({start(1), page(1, kTrack, 6), page(1, kTrack, 4), done(1)}, trackRules()).empty(),
          "6 + 4 within 10");
    CHECK_ONE(violations({start(1), page(1, kTrack, 6), page(1, kTrack, 5), page(1, kTrack, 1), done(1)},
                         trackRules()),
              Rule::OverLimit, 2, 1, "6 + 5 over 10, reported once");
    CHECK_ONE(violations({start(1), page(1, kTrack, 1), done(1)}, trackRules(0)), Rule::OverLimit, 1, 1,
              "limit 0: one row");
    CHECK(violations({start(1), page(1, kTrack, 10), page(1, kAlbum, 10), page(1, kArtist, 10), done(1)},
                     allRules())
              .empty(),
          "each kind counted on its own");
    CHECK(violations({start(1), page(1, kTrack, 10), done(1), start(2), page(2, kTrack, 10), done(2)}, trackRules())
              .empty(),
          "each task counted on its own");
    CHECK_ONE(violations({start(1), page(1, kTrack, UINT32_MAX), page(1, kTrack, UINT32_MAX), done(1)}, trackRules()),
              Rule::OverLimit, 1, 1, "huge counts don't wrap around");
}

void testKindNotDeclared() {
    g_context = "kind not declared";
    CHECK_ONE(violations({start(1), page(1, kAlbum, 1), done(1)}, trackRules()), Rule::KindNotDeclared, 1, 1,
              "an album page from a tracks-only provider");
    CHECK_ONE(violations({start(1), page(1, 40, 1), done(1)}, allRules()), Rule::KindNotDeclared, 1, 1,
              "a kind past 31");
    CHECK_ONE(violations({start(1), page(1, UINT32_MAX, 1), done(1)}, allRules()), Rule::KindNotDeclared, 1, 1,
              "the largest kind value");
}

void testInterleaved() {
    g_context = "interleaved";
    CHECK(violations({start(1), cancel(1), start(2), page(2, kTrack, 4), done(1, kStatusCancelled), done(2)},
                     trackRules())
              .empty(),
          "a new task while a cancelled one unwinds");
    const std::vector<Violation> got =
        violations({start(1), start(2), page(2, kTrack, 1), done(2), page(1, kAlbum, 1)}, trackRules());
    CHECK_EQ(got.size(), 2, "task 1's undeclared page and its missing Done");
    if (got.size() == 2) {
        CHECK(got[0].rule == Rule::KindNotDeclared && got[0].task == 1 && got[0].index == 4, "the page first");
        CHECK(got[1].rule == Rule::MissingCompletion && got[1].task == 1 && got[1].index == 5, "then the completion");
    }
}

void testRuleNames() {
    g_context = "rule names";
    const Rule all[] = {Rule::MissingCompletion, Rule::ExtraCompletion, Rule::AfterCompletion,
                        Rule::PageAfterCancel,   Rule::AfterQuit,       Rule::OffMain,
                        Rule::InsideCall,        Rule::OverLimit,       Rule::KindNotDeclared};
    for (Rule rule : all) CHECK(std::strlen(ruleName(rule)) > 0, "every rule has a name");
    for (size_t i = 0; i < sizeof all / sizeof all[0]; ++i) {
        for (size_t j = i + 1; j < sizeof all / sizeof all[0]; ++j) {
            CHECK(std::strcmp(ruleName(all[i]), ruleName(all[j])) != 0, "names are distinct");
        }
    }
}

}  // namespace

int main() {
    testClean();
    testMissingCompletion();
    testExtraCompletion();
    testAfterCompletion();
    testPageAfterCancel();
    testAfterQuit();
    testOffMain();
    testInsideCall();
    testOverLimit();
    testKindNotDeclared();
    testInterleaved();
    testRuleNames();
    TEST_MAIN_END();
}
