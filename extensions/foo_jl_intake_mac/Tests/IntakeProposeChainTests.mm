//
//  IntakeProposeChainTests.mm
//  foo_jl_intake_mac
//
//  Unit tests for IntakeProposeChain (B12: a propose of many roots in chunks
//  of kProposeChunkSize): add (order, repeats against pending, in-flight and
//  handled roots, a skipped root joining again, the total), nextChunk (the size: fewer, exactly, one more,
//  several chunks; the current status re-check, skipped
//  roots and their Debug line, nothing while a chunk is in flight), record
//  (done and failed per root, roots the call did not name), the stop
//  decision per envelope outcome (the hard-cap kill through
//  interpretProcessResult), the end's ActivityResult (all done, partial,
//  total failure, skipped roots, a chunk error that failed no root), the
//  progress for the status bar's n/m and the chunk numbers, the stop line
//  (the tally so far, the roots not proposed, before the first chunk), the
//  roots of a join that already failed, the status bar's short reason at
//  the hard cap (chunk 1 and a later one; the stop line and the detail keep
//  the full reason), finished() after the last chunk
//  (the chain ends without another chunk) and the label of the end. Also
//  through summarizeMutation on synthetic envelopes (a hard-cap kill, E_NO_CLI)
//  and the ActivityModel texts, as Integration uses them. Chunk boundaries
//  and counts are written in terms of kProposeChunkSize (K below), so the
//  suite follows the constant (any K of 3 or more). Synthetic ids, paths
//  and labels only.
//
// TEST_DEPS: src/Core/IntakeMutationResult.mm src/Core/IntakeEnvelope.mm src/Core/IntakeErrorMap.mm
// TEST_DEPS: src/Core/IntakeCommandArgs.mm
// TEST_DEPS: src/Core/IntakeStatusModel.mm
// TEST_DEPS: src/Core/IntakeRootErrors.mm src/Core/IntakeActivity.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeProposeChain.h"
#include "TestHarness.h"

#include <cstdio>
#include <initializer_list>
#include <map>
#include <string>
#include <vector>

using namespace intake;

namespace {

const std::string kDots = "\xE2\x80\xA6";  // U+2026

// The chunk size; the tests below put a failed or skipped root at ids 2
// and 3 inside the first chunk.
constexpr int K = static_cast<int>(kProposeChunkSize);
static_assert(K >= 3, "the tests assume chunks of at least 3 roots");

// How many chunks n resolved roots take.
size_t chunksFor(size_t n) {
    return (n + kProposeChunkSize - 1) / kProposeChunkSize;
}

std::string countText(size_t n, const char *one, const char *many) {
    return std::to_string(n) + " " + (n == 1 ? one : many);
}

std::string idFor(int n) {
    char buf[16];
    snprintf(buf, sizeof buf, "itk_%08d", n);
    return buf;
}

MutationRoot root(const std::string &id, IntakeStatus status = IntakeStatus::Resolved) {
    return MutationRoot{id, "/income/fixture/" + id, status, std::string()};
}

std::vector<MutationRoot> roots(std::initializer_list<int> numbers) {
    std::vector<MutationRoot> out;
    for (int n : numbers) out.push_back(root(idFor(n)));
    return out;
}

std::vector<MutationRoot> range(int from, int to) {
    std::vector<MutationRoot> out;
    for (int n = from; n <= to; n++) out.push_back(root(idFor(n)));
    return out;
}

std::vector<std::string> ids(std::initializer_list<int> numbers) {
    std::vector<std::string> out;
    for (int n : numbers) out.push_back(idFor(n));
    return out;
}

std::vector<std::string> idRange(int from, int to) {
    std::vector<std::string> out;
    for (int n = from; n <= to; n++) out.push_back(idFor(n));
    return out;
}

std::vector<std::string> concat(std::vector<std::string> a, const std::vector<std::string> &b) {
    a.insert(a.end(), b.begin(), b.end());
    return a;
}

// "itk_1 itk_2 ..." (the lines' id lists).
std::string spaced(const std::vector<std::string> &list) {
    std::string out;
    for (const std::string &id : list) out += (out.empty() ? "" : " ") + id;
    return out;
}

// The ids of `chunk` but `except`.
std::vector<std::string> idsBut(const ProposeChunk &chunk, const std::string &except) {
    std::vector<std::string> out;
    for (const std::string &id : chunk.ids()) {
        if (id != except) out.push_back(id);
    }
    return out;
}

// Every root resolved, except those listed (a status, or missing).
struct Statuses {
    std::map<std::string, std::optional<IntakeStatus>> except;
    ProposeStatusOf fn() const {
        return [this](const std::string &id) -> std::optional<IntakeStatus> {
            auto it = except.find(id);
            if (it == except.end()) return IntakeStatus::Resolved;
            return it->second;
        };
    }
};

const ProposeStatusOf kAllResolved = [](const std::string &) -> std::optional<IntakeStatus> {
    return IntakeStatus::Resolved;
};

MutationOutcome succeededAll(const ProposeChunk &chunk) {
    MutationOutcome o;
    o.succeeded = chunk.ids();
    o.consoleLine = "propose: done for " + std::to_string(chunk.roots.size()) + " roots";
    return o;
}

CliError err(const char *code, const char *msg, const std::string &path = std::string()) {
    CliError e;
    e.code = code;
    e.msg = msg;
    e.path = path;
    e.hasPath = !path.empty();
    return e;
}

EnvelopeResult env(CliOutcome outcome, Json data, std::vector<CliError> errors = {}) {
    EnvelopeResult r;
    r.outcome = outcome;
    r.data = std::move(data);
    r.errors = std::move(errors);
    return r;
}

Json rows(const std::vector<std::string> &list) {
    Json out = Json::array();
    for (const std::string &id : list) out.push(Json::object({{"id", Json::string(id)}}));
    return out;
}

} // anonymous namespace

static void testAdd() {
    g_context = "add";
    ProposeChain c;
    CHECK(c.firstRoot() == nullptr && c.total() == 0 && c.finished(), "empty chain");
    CHECK_EQ(c.add(roots({1, 2, 3, 2, 4, 5, 6})), 6, "a repeat in the input counts once");
    CHECK_EQ(c.total(), 6, "total");
    CHECK(c.pendingIds() == ids({1, 2, 3, 4, 5, 6}), "pending in the order added");
    CHECK(c.firstRoot() != nullptr && c.firstRoot()->id == idFor(1), "the first root (the status bar's label)");
    CHECK_EQ(c.add({MutationRoot{"", "/income/fixture/x", IntakeStatus::Resolved, ""}}), 0, "an empty id is ignored");

    struct Row {
        const char *what;
        std::vector<MutationRoot> join;
        size_t added;
        size_t total;
    };
    // After the first chunk: 1..K in flight, K+1 pending; then 3 failed,
    // the rest of the chunk done, K+1 skipped.
    ProposeChain d;
    d.add(range(1, K + 1));
    const ProposeChunk first = d.nextChunk(kAllResolved);
    const Row table[] = {
        {"a root in flight", roots({3}), 0, K + 1},
        {"a pending root", roots({K + 1}), 0, K + 1},
        {"two new, one in flight", roots({K + 2, 1, K + 3}), 2, K + 3},
        {"nothing new", roots({K + 2, K + 3}), 0, K + 3},
    };
    for (const Row &row : table) {
        g_context = std::string("add/") + row.what;
        CHECK_EQ(d.add(row.join), row.added, "added");
        CHECK_EQ(d.total(), row.total, "total");
    }
    g_context = "add/handled";
    MutationOutcome partial;
    partial.succeeded = idsBut(first, idFor(3));
    partial.rootErrors.push_back({idFor(3), "propose: No target found"});
    d.record(first.roots, partial);
    CHECK_EQ(d.add(roots({1, 3, K + 4})), 1, "done and failed roots do not join again");
    Statuses gone;
    gone.except[idFor(K + 1)] = IntakeStatus::Proposed;
    const ProposeChunk second = d.nextChunk(gone.fn());
    CHECK(second.ids() == ids({K + 2, K + 3, K + 4}) && d.skipped() == ids({K + 1}),
          "K+1 skipped, the rest in flight");
    const size_t doneBefore = d.done();

    g_context = "add/skipped-rejoins";
    CHECK_EQ(d.add(roots({K + 1, K + 1})), 1, "a skipped root joins again, once");
    CHECK(d.pendingIds() == ids({K + 1}), "back among the pending roots");
    CHECK(d.skipped().empty(), "no longer skipped");
    CHECK_EQ(d.done(), doneBefore - 1, "done goes down by one");
    CHECK_EQ(d.total(), K + 4, "the total counts every root once");
    CHECK(d.firstRoot()->id == idFor(1), "the first root stays");
    CHECK(d.summaryLine().find("skipped") == std::string::npos, "its skipped note is gone");
    CHECK_EQ(d.add(roots({K + 1})), 0, "pending again: no repeat");
    d.record(second.roots, succeededAll(second));
    const ProposeChunk third = d.nextChunk(kAllResolved);
    CHECK(third.ids() == ids({K + 1}), "resolved again: the next chunk proposes it");
    d.record(third.roots, succeededAll(third));
    CHECK(d.finished() && d.skipped().empty() && d.succeeded().back() == idFor(K + 1), "proposed, not skipped");
    CHECK_EQ(d.add(roots({K + 1})), 0, "proposed: it does not join again");

    g_context = "add/skipped-twice";
    ProposeChain twice;
    twice.add(range(1, 2));
    Statuses noView;
    noView.except[idFor(1)] = std::nullopt;
    twice.nextChunk(noView.fn());
    CHECK_EQ(twice.add(roots({1})), 1, "skipped (not in the view): joins again");
    twice.record(roots({2}), [] {
        MutationOutcome o;
        o.succeeded = ids({2});
        return o;
    }());
    const ProposeChunk again = twice.nextChunk(noView.fn());
    CHECK(again.roots.empty() && twice.skipped() == ids({1}), "skipped once more: listed once");
    CHECK(twice.summaryLine() == "propose: done for 1 root in 1 chunk; skipped: " + idFor(1) + " (not in the view)",
          "one skipped note");

    // failedAmong: the roots of a join that this chain already failed.
    struct FailedRow {
        const char *what;
        std::vector<MutationRoot> join;
        std::vector<std::string> failed;
    };
    const FailedRow failedTable[] = {
        {"a failed root", roots({3}), ids({3})},
        {"done, rejoined and new roots", roots({1, K + 1, K + 4, K + 5}), {}},
        {"in the join's order, each once", roots({K + 5, 3, 3, 1}), ids({3})},
        {"nothing", {}, {}},
    };
    for (const FailedRow &row : failedTable) {
        g_context = std::string("add/failed-among/") + row.what;
        CHECK(d.failedAmong(row.join) == row.failed, "failed ids");
    }
}

static void testNextChunk() {
    g_context = "next-chunk";
    struct Row {
        const char *what;
        std::vector<MutationRoot> add;
        std::map<std::string, std::optional<IntakeStatus>> except;
        std::vector<std::string> chunk;
        std::vector<std::string> skipped;
        std::vector<std::string> pendingAfter;
    };
    const Row table[] = {
        {"fewer than the size", range(1, K - 1), {}, idRange(1, K - 1), {}, {}},
        {"exactly the size", range(1, K), {}, idRange(1, K), {}, {}},
        {"the size plus one", range(1, K + 1), {}, idRange(1, K), {}, ids({K + 1})},
        {"the size plus two", range(1, K + 2), {}, idRange(1, K), {}, ids({K + 1, K + 2})},
        {"skipped roots are passed over",
         range(1, K + 3),
         {{idFor(2), IntakeStatus::Proposed}, {idFor(4), std::nullopt}},
         concat(ids({1, 3}), idRange(5, K + 2)),
         {idFor(2) + " (proposed)", idFor(4) + " (not in the view)"},
         ids({K + 3})},
        {"every other status is skipped",
         range(1, 6),
         {{idFor(1), IntakeStatus::New},
          {idFor(2), IntakeStatus::Approved},
          {idFor(3), IntakeStatus::Rejected},
          {idFor(4), IntakeStatus::Unknown}},
         ids({5, 6}),
         {idFor(1) + " (new)", idFor(2) + " (approved)", idFor(3) + " (rejected)", idFor(4) + " (unknown)"},
         {}},
        {"all skipped", range(1, 2), {{idFor(1), std::nullopt}, {idFor(2), IntakeStatus::Placed}}, {},
         {idFor(1) + " (not in the view)", idFor(2) + " (placed)"}, {}},
    };
    for (const Row &row : table) {
        g_context = std::string("next-chunk/") + row.what;
        ProposeChain c;
        c.add(row.add);
        Statuses s;
        s.except = row.except;
        const ProposeChunk chunk = c.nextChunk(s.fn());
        CHECK(chunk.ids() == row.chunk, "the chunk's ids");
        CHECK(chunk.skipped == row.skipped, "skipped, with why");
        CHECK(c.pendingIds() == row.pendingAfter, "pending after");
        CHECK_EQ(c.skipped().size(), row.skipped.size(), "skipped roots are handled");
        CHECK_EQ(chunk.number, row.chunk.empty() ? 0 : 1, "its number");
        bool baseline = true;
        for (const MutationRoot &r : chunk.roots) baseline = baseline && r.status == IntakeStatus::Resolved;
        CHECK(baseline, "chunk roots carry status Resolved");
        CHECK(row.chunk.empty() ? !c.inFlight() : c.inFlight(), "in flight when not empty");
    }

    g_context = "next-chunk/line";
    ProposeChain c;
    c.add(range(1, 3));
    Statuses s;
    s.except[idFor(1)] = IntakeStatus::Proposed;
    s.except[idFor(3)] = std::nullopt;
    ProposeChunk chunk = c.nextChunk(s.fn());
    CHECK(chunk.skippedLine == "propose: skipped 2 roots not resolved now: " + idFor(1) + " (proposed), " +
                                   idFor(3) + " (not in the view)",
          "one Debug line for the skipped");
    ProposeChain one;
    one.add(range(1, 2));
    Statuses s1;
    s1.except[idFor(1)] = IntakeStatus::New;
    CHECK(one.nextChunk(s1.fn()).skippedLine == "propose: skipped 1 root not resolved now: " + idFor(1) + " (new)",
          "singular");
    ProposeChain none;
    none.add(range(1, 2));
    CHECK(none.nextChunk(kAllResolved).skippedLine.empty(), "nothing skipped: no line");

    g_context = "next-chunk/in-flight";
    // Several chunks: two full ones, then 2 roots.
    ProposeChain f;
    f.add(range(1, 2 * K + 2));
    const ProposeChunk a = f.nextChunk(kAllResolved);
    const ProposeChunk b = f.nextChunk(kAllResolved);
    CHECK(a.roots.size() == kProposeChunkSize && b.roots.empty() && b.number == 0,
          "nothing while a chunk is in flight");
    CHECK_EQ(f.pendingCount(), K + 2, "the pending roots stay");
    f.record(a.roots, succeededAll(a));
    const ProposeChunk next = f.nextChunk(kAllResolved);
    CHECK(next.number == 2 && next.ids() == idRange(K + 1, 2 * K), "the second chunk, in order");
    f.record(next.roots, succeededAll(next));
    const ProposeChunk last = f.nextChunk(kAllResolved);
    CHECK(last.number == 3 && last.ids() == ids({2 * K + 1, 2 * K + 2}), "the last chunk: what is left");
    f.record(last.roots, succeededAll(last));
    CHECK(f.finished() && f.chunksRecorded() == 3 && f.done() == f.total(), "three chunks, every root done");

    g_context = "next-chunk/no-lookup";
    ProposeChain n;
    n.add(range(1, 2));
    const ProposeChunk empty = n.nextChunk(ProposeStatusOf());
    CHECK(empty.roots.empty() && n.skipped().size() == 2 && n.finished(), "no lookup: every root missing");
}

static void testRecord() {
    g_context = "record";
    // The first chunk (1..K): 2 fails with an error, K without one.
    ProposeChain c;
    c.add(range(1, K + 2));
    const ProposeChunk chunk = c.nextChunk(kAllResolved);
    const std::vector<std::string> done = concat(ids({1}), idRange(3, K - 1));
    MutationOutcome o;
    o.succeeded = done;
    o.rootErrors.push_back({idFor(2), "propose: No target found"});
    o.failedWithoutError.push_back(idFor(K));
    o.isError = true;
    c.record(chunk.roots, o);
    CHECK(c.succeeded() == done, "done: in data");
    CHECK(c.failed() == ids({2, K}), "failed: the rest, in order");
    CHECK(!c.inFlight() && c.chunksRecorded() == 1, "nothing in flight after");
    CHECK_EQ(c.done(), K, "done counts handled roots");
    CHECK_EQ(c.named(), K, "named: done and failed");
    CHECK(c.pendingIds() == ids({K + 1, K + 2}), "the roots after the chunk stay pending");

    g_context = "record/not-named";
    ProposeChain d;
    d.add(range(1, K + 2));
    const ProposeChunk dc = d.nextChunk(kAllResolved);
    // The call named all but the chunk's last root (a caller bug): that one
    // goes back to the front.
    const std::vector<MutationRoot> named(dc.roots.begin(), dc.roots.end() - 1);
    MutationOutcome ok;
    ok.succeeded = idRange(1, K - 1);
    d.record(named, ok);
    CHECK(d.pendingIds() == idRange(K, K + 2), "roots in flight the call did not name are pending again");
    CHECK_EQ(d.done(), K - 1, "only the named ones are handled");

    g_context = "record/nothing-in-flight";
    ProposeChain e;
    e.add(range(1, 2));
    e.record(roots({1}), ok);
    CHECK(e.done() == 0 && e.chunksRecorded() == 0 && e.pendingCount() == 2, "ignored");

    g_context = "record/summary";
    // As Integration calls it: summarizeMutation on the chunk's envelope.
    ProposeChain s;
    s.add(range(1, K + 1));
    const ProposeChunk sc = s.nextChunk(kAllResolved);
    const EnvelopeResult partial =
        env(CliOutcome::Partial, rows(idsBut(sc, idFor(3))),
            {err("E_NO_TARGET", "no collection matched", "/income/fixture/" + idFor(3))});
    const MutationOutcome po = summarizeMutation(CliCommand::Propose, sc.roots, partial);
    s.record(sc.roots, po);
    CHECK(s.succeeded() == idsBut(sc, idFor(3)) && s.failed() == ids({3}), "exit 1: the subset in data");
    CHECK(!proposeChainStopFor(partial).stop, "and the chain goes on");
}

static void testStop() {
    g_context = "stop";
    struct Row {
        const char *what;
        CliOutcome outcome;
        std::vector<CliError> errors;
        bool stop;
        std::string reason;
    };
    const Row table[] = {
        {"ok", CliOutcome::Ok, {}, false, ""},
        {"per-root errors (exit 1)", CliOutcome::Partial, {err("E_BAD_STATUS", "cannot propose", "/x")}, false, ""},
        {"other envelope errors (exit 2)", CliOutcome::Failed, {err("E_NO_RULES", "rules folder missing")}, false, ""},
        {"E_INTERNAL (exit 2)", CliOutcome::Failed, {err("E_INTERNAL", "boom")}, false, ""},
        {"hard cap", CliOutcome::Timeout, {err("E_CLI_TIMEOUT", "still running at the hard cap; terminated")}, true,
         "the chunk was terminated at the 15-minute cap"},
        {"E_NO_CLI", CliOutcome::NoCli, {err("E_NO_CLI", "exit code 127")}, true,
         "Intake CLI not available: exit code 127"},
        {"E_NO_CLI without an entry", CliOutcome::NoCli, {}, true, "E_NO_CLI"},
        {"cancelled", CliOutcome::Cancelled, {}, true, "the chunk was cancelled"},
    };
    for (const Row &row : table) {
        g_context = std::string("stop/") + row.what;
        const ProposeChainStop s = proposeChainStopFor(env(row.outcome, Json(), row.errors));
        CHECK(s.stop == row.stop, "stop or go on");
        CHECK(s.reason == row.reason, "reason");
        CHECK(s.hardCap == (row.outcome == CliOutcome::Timeout), "the hard cap only for the cap kill");
    }

    g_context = "stop/hard-cap-process";
    // The structured flags the runner sets for the hard-cap kill.
    ProcessResult killed;
    killed.end = ProcessEnd::Signaled;
    killed.termSignal = 15;
    killed.budgetExceeded = true;
    killed.killedForTimeout = true;
    killed.hardCapHit = true;
    const EnvelopeResult capped = interpretProcessResult(killed);
    CHECK(capped.outcome == CliOutcome::Timeout, "the hard-cap kill is outcome Timeout");
    CHECK(proposeChainStopFor(capped).stop && proposeChainStopFor(capped).hardCap, "it stops the chain, at the cap");
    ProcessResult late;
    late.end = ProcessEnd::Exited;
    late.exitCode = 0;
    late.budgetExceeded = true;  // ran past 10 s, exited on its own
    late.stdoutData = "{\"ok\":true,\"errors\":[],\"data\":[]}";
    CHECK(!proposeChainStopFor(interpretProcessResult(late)).stop, "past the 10 s budget but exited: go on");
    ProcessResult spawn;
    spawn.end = ProcessEnd::SpawnFailed;
    spawn.spawnStage = "spawn";
    spawn.spawnErrno = 2;
    spawn.spawnErrorText = "No such file or directory";
    CHECK(proposeChainStopFor(interpretProcessResult(spawn)).stop, "a failed spawn (E_NO_CLI) stops it");
}

static void testResult() {
    g_context = "result";
    // `count` roots in chunks (49 roots: 13 chunks of 4), each handed out
    // against a view where every root is resolved except those in
    // `except`; `fail` names the roots whose propose failed.
    auto run = [](size_t count, const std::map<std::string, std::string> &fail,
                  const std::map<std::string, std::optional<IntakeStatus>> &except) {
        ProposeChain c;
        c.add(range(1, static_cast<int>(count)));
        Statuses s;
        s.except = except;
        for (;;) {
            const ProposeChunk chunk = c.nextChunk(s.fn());
            if (chunk.roots.empty()) break;
            MutationOutcome o;
            for (const MutationRoot &r : chunk.roots) {
                auto f = fail.find(r.id);
                if (f == fail.end()) {
                    o.succeeded.push_back(r.id);
                } else {
                    o.rootErrors.push_back({r.id, f->second});
                    o.isError = true;
                }
            }
            o.consoleLine = "propose: done for some";
            c.record(chunk.roots, o);
        }
        return c;
    };

    const std::string in49 = " in " + countText(chunksFor(49), "chunk", "chunks");  // " in 13 chunks"
    ProposeChain all = run(49, {}, {});
    ActivityResult r = all.result();
    CHECK(all.finished() && all.chunksRecorded() == chunksFor(49), "49 roots in ceil(49 / K) chunks");
    CHECK(r.succeeded && r.reason.empty(), "all done: succeeded");
    CHECK(all.summaryLine() == "propose: done for 49 roots" + in49, "the summary line");

    const std::map<std::string, std::string> three = {{idFor(7), "propose: No target found"},
                                                      {idFor(23), "propose: No target found"},
                                                      {idFor(41), "propose: Not allowed in the current state"}};
    ProposeChain partial = run(49, three, {});
    r = partial.result();
    CHECK(!r.succeeded && r.reason == "3 of 49 albums", "partial: Propose failed: 3 of 49 albums");
    CHECK(r.detail == "propose: done for 46 of 49 roots" + in49 + "; failed: " + idFor(7) + " " + idFor(23) + " " +
                          idFor(41),
          "its detail names the failed roots");

    std::map<std::string, std::string> everyone;
    for (int n = 1; n <= 7; n++) everyone[idFor(n)] = "propose: No target found";
    ProposeChain none = run(7, everyone, {});
    r = none.result();
    CHECK(!r.succeeded && r.reason == "No target found", "every root failed: the first root's error");

    // Skipped roots are passed over while a chunk fills: the 10 resolved
    // ones take ceil(10 / K) chunks.
    ProposeChain skipped = run(12, {{idFor(3), "propose: No target found"}},
                               {{idFor(5), IntakeStatus::Proposed}, {idFor(9), std::nullopt}});
    r = skipped.result();
    CHECK(skipped.named() == 10 && !r.succeeded && r.reason == "1 of 10 albums", "skipped roots count neither way");
    CHECK(skipped.chunksRecorded() == chunksFor(10), "the skipped take no room in a chunk");
    CHECK(skipped.summaryLine() == "propose: done for 9 of 10 roots in " +
                                       countText(chunksFor(10), "chunk", "chunks") + "; failed: " + idFor(3) +
                                       "; skipped: " + idFor(5) + " (proposed), " + idFor(9) + " (not in the view)",
          "the skipped in the summary, with why");

    ProposeChain onlySkipped = run(6, {}, {{idFor(2), IntakeStatus::Proposed}});
    CHECK(onlySkipped.result().succeeded, "a skipped root is no failure");
    CHECK_EQ(onlySkipped.named(), 5, "the end's count leaves the skipped out");

    // Every root skipped: nothing proposed, never a check.
    struct AllSkippedRow {
        const char *what;
        std::map<std::string, std::optional<IntakeStatus>> except;
        std::string reason;
        std::string summary;
    };
    const AllSkippedRow allSkipped[] = {
        {"proposed meanwhile",
         {{idFor(1), IntakeStatus::Proposed}, {idFor(2), IntakeStatus::Proposed}, {idFor(3), IntakeStatus::Proposed},
          {idFor(4), IntakeStatus::Proposed}, {idFor(5), IntakeStatus::Proposed}, {idFor(6), IntakeStatus::Rejected}},
         "all 6 albums skipped (not resolved now)",
         "propose: nothing proposed; skipped: " + idFor(1) + " (proposed), " + idFor(2) + " (proposed), " + idFor(3) +
             " (proposed), " + idFor(4) + " (proposed), " + idFor(5) + " (proposed), " + idFor(6) + " (rejected)"},
        {"not in the view",
         {{idFor(1), std::nullopt}, {idFor(2), std::nullopt}, {idFor(3), std::nullopt}, {idFor(4), std::nullopt},
          {idFor(5), std::nullopt}, {idFor(6), std::nullopt}},
         "all 6 albums skipped (not resolved now)",
         "propose: nothing proposed; skipped: " + idFor(1) + " (not in the view), " + idFor(2) +
             " (not in the view), " + idFor(3) + " (not in the view), " + idFor(4) + " (not in the view), " +
             idFor(5) + " (not in the view), " + idFor(6) + " (not in the view)"},
    };
    for (const AllSkippedRow &row : allSkipped) {
        g_context = std::string("result/all-skipped/") + row.what;
        ProposeChain c = run(6, {}, row.except);
        r = c.result();
        CHECK(c.finished() && c.chunksRecorded() == 0, "no chunk ran");
        CHECK_EQ(c.named(), 0, "the end's count");
        CHECK(c.firstNamed() == nullptr, "no label for the end");
        CHECK(!r.succeeded, "failed, never a check");
        CHECK(r.reason == row.reason, "its reason");
        CHECK(c.summaryLine() == row.summary, "the summary");
        CHECK(r.detail == row.summary, "the detail is the summary");
    }

    g_context = "result/chunk-error";
    // A chunk whose call reported an error but failed no root (exit 1 with
    // every id in data), then the last root in a chunk of its own.
    ProposeChain c;
    c.add(range(1, K + 1));
    ProposeChunk chunk = c.nextChunk(kAllResolved);
    const EnvelopeResult odd = env(CliOutcome::Partial, rows(chunk.ids()), {err("E_JOURNAL", "journal lagging")});
    c.record(chunk.roots, summarizeMutation(CliCommand::Propose, chunk.roots, odd));
    chunk = c.nextChunk(kAllResolved);
    c.record(chunk.roots, succeededAll(chunk));
    r = c.result();
    CHECK(!r.succeeded, "the chunk's error keeps the cross");
    CHECK(r.reason == "journal lagging", "its own reason (the envelope's error as summarizeMutation renders it)");
    CHECK(c.summaryLine() == "propose: done for " + std::to_string(K + 1) + " roots in 2 chunks; journal lagging",
          "the summary, then the reason");

    g_context = "result/without-error";
    // Every failed root failed without an error (a cancelled call).
    ProposeChain w;
    w.add(range(1, 6));
    chunk = w.nextChunk(kAllResolved);
    w.record(chunk.roots, summarizeMutation(CliCommand::Propose, chunk.roots, env(CliOutcome::Cancelled, Json())));
    r = w.result();
    CHECK(!r.succeeded && !r.reason.empty() && r.reason.find("failed:") == std::string::npos,
          "the first failing chunk's reason, not the summary's list");
}

// A chunk that stops the chain, through summarizeMutation and record as
// Integration runs it, and the stop line built from what is left.
static void testStopLine() {
    g_context = "stop-line";
    struct Row {
        const char *what;
        CliOutcome outcome;
        std::vector<CliError> errors;
        std::string reason;
        std::string shortReason;  // the status bar's
    };
    const Row table[] = {
        {"hard cap", CliOutcome::Timeout, {err("E_CLI_TIMEOUT", "still running at the hard cap; terminated")},
         "the chunk was terminated at the 15-minute cap", "chunk 2 hit the 15-min limit"},
        {"E_NO_CLI", CliOutcome::NoCli, {err("E_NO_CLI", "exit code 127")}, "Intake CLI not available: exit code 127",
         "Intake CLI not available: exit code 127"},
    };
    for (const Row &row : table) {
        g_context = std::string("stop-line/") + row.what;
        // 3K - 1 roots: chunk 1 fails 3 and proposes the rest, chunk 2 stops
        // the chain, K - 1 roots are left (one more chunk: "of 3").
        ProposeChain c;
        c.add(range(1, 3 * K - 1));
        ProposeChunk chunk = c.nextChunk(kAllResolved);
        const EnvelopeResult partial =
            env(CliOutcome::Partial, rows(idsBut(chunk, idFor(3))),
                {err("E_NO_TARGET", "no collection matched", "/income/fixture/" + idFor(3))});
        c.record(chunk.roots, summarizeMutation(CliCommand::Propose, chunk.roots, partial));
        chunk = c.nextChunk(kAllResolved);
        const EnvelopeResult stopped = env(row.outcome, Json(), row.errors);
        const MutationOutcome o = summarizeMutation(CliCommand::Propose, chunk.roots, stopped);
        CHECK(o.succeeded.empty() && o.rootErrors.size() == kProposeChunkSize,
              "every root of the chunk failed, with the error");
        c.record(chunk.roots, o);
        const ProposeChainStop stop = proposeChainStopFor(stopped);
        CHECK(stop.stop && stop.reason == row.reason, "it stops the chain");
        CHECK(c.stopShortReason(stop) == row.shortReason, "the status bar's reason (the chunk killed at the cap)");
        const std::vector<std::string> failed = concat(ids({3}), idRange(K + 1, 2 * K));
        const std::vector<std::string> left = idRange(2 * K + 1, 3 * K - 1);
        CHECK(c.failed() == failed, "the chunk's roots count as failed");
        CHECK(c.notProposed() == left, "not proposed: the pending roots");
        CHECK(c.stopLine(stop.reason) == "propose: stopped after chunk 2 of 3 (" + row.reason + "); done for " +
                                             std::to_string(K - 1) + " of " + std::to_string(2 * K) +
                                             " roots; failed: " + spaced(failed) + "; " +
                                             countText(left.size(), "root", "roots") +
                                             " not proposed: " + spaced(left),
              "the stop line: the tally so far, then the roots not proposed");
    }

    struct LineRow {
        const char *what;
        int done;  // chunks recorded, all succeeded
        bool refused;  // the next chunk handed out, then refused
        std::map<std::string, std::optional<IntakeStatus>> except;
        std::string line;
    };
    // K + 2 roots; with 2 skipped, the first chunk is 1, 3..K+1 and K+2 is
    // left (one more chunk: "of 2").
    const std::string allLeft = std::to_string(K + 2) + " roots not proposed: " + spaced(idRange(1, K + 2));
    const LineRow lines[] = {
        {"before the first chunk", 0, false, {},
         "propose: stopped before the first chunk (intake is inert: fixture); " + allLeft},
        {"the first chunk refused", 0, true, {},
         "propose: stopped before the first chunk (intake is inert: fixture); " + allLeft},
        {"after a chunk, with a skipped root", 1, false, {{idFor(2), IntakeStatus::Proposed}},
         "propose: stopped after chunk 1 of 2 (intake is inert: fixture); done for " + std::to_string(K) +
             " roots; skipped: " + idFor(2) + " (proposed); 1 root not proposed: " + idFor(K + 2)},
    };
    for (const LineRow &row : lines) {
        g_context = std::string("stop-line/") + row.what;
        ProposeChain c;
        c.add(range(1, K + 2));
        Statuses s;
        s.except = row.except;
        for (int i = 0; i < row.done; i++) {
            const ProposeChunk chunk = c.nextChunk(s.fn());
            c.record(chunk.roots, succeededAll(chunk));
        }
        if (row.refused) c.nextChunk(s.fn());
        CHECK(c.stopLine("intake is inert: fixture") == row.line, "the stop line");
    }
}

// A chunk killed at the hard cap, as Integration's stopChain shows it: the
// status bar's reason is short and names the chunk (the pill is narrow),
// the stop line and the entry's detail keep the full reason. The first
// chunk, and a later one.
static void testCapStop() {
    const std::string full = "the chunk was terminated at the 15-minute cap";
    const EnvelopeResult capped =
        env(CliOutcome::Timeout, Json(), {err("E_CLI_TIMEOUT", "still running at the hard cap; terminated")});
    for (int k : {1, 3}) {
        g_context = "cap-stop/chunk " + std::to_string(k);
        // k + 1 full chunks: chunks 1..k-1 succeed, chunk k is killed, one
        // chunk is left.
        ProposeChain c;
        c.add(range(1, (k + 1) * K));
        for (int i = 1; i < k; i++) {
            const ProposeChunk ok = c.nextChunk(kAllResolved);
            c.record(ok.roots, succeededAll(ok));
        }
        const ProposeChunk chunk = c.nextChunk(kAllResolved);
        CHECK_EQ(chunk.number, static_cast<size_t>(k), "the chunk killed");
        c.record(chunk.roots, summarizeMutation(CliCommand::Propose, chunk.roots, capped));
        const ProposeChainStop stop = proposeChainStopFor(capped);
        CHECK(stop.stop && stop.hardCap && stop.reason == full, "the stop keeps the full reason");
        const std::string shortReason = c.stopShortReason(stop);
        CHECK(shortReason == "chunk " + std::to_string(k) + " hit the 15-min limit", "the short reason names it");
        const std::string line = c.stopLine(stop.reason);
        const std::string head = "propose: stopped after chunk " + std::to_string(k) + " of " +
                                 std::to_string(k + 1) + " (" + full + ")";
        CHECK(line.rfind(head, 0) == 0, "the stop line: the full reason");
        CHECK(line.find("15-min limit") == std::string::npos, "never the short one");

        // stopChain's result.
        ActivityResult stopped;
        stopped.succeeded = false;
        stopped.reason = shortReason;
        stopped.detail = line;
        ActivityModel m;
        m.begin(activityChainKey(1), ActivityKind::Propose, c.total(), "Fixture Artist \xE2\x80\x93 First", 0);
        m.end(activityChainKey(1), stopped, 1);
        CHECK(m.line(1) && m.line(1)->text == "Propose failed: chunk " + std::to_string(k) + " hit the 15-min limit" &&
                  m.line(1)->icon == ActivityIcon::Cross,
              "the pill: short");
        const std::vector<ActivityItem> items = m.items(1);
        CHECK(items.size() == 1 && items[0].title == m.line(1)->text && items[0].detail == line,
              "the list: the short title, the stop line as detail");
    }
    g_context = "cap-stop/other";
    ProposeChain none;
    none.add(range(1, K + 1));
    const ProposeChainStop noCli = proposeChainStopFor(env(CliOutcome::NoCli, Json(), {err("E_NO_CLI", "exit code 127")}));
    CHECK(!noCli.hardCap && none.stopShortReason(noCli) == noCli.reason, "other stops: one text for both");
    ProposeChainStop capBefore;
    capBefore.stop = capBefore.hardCap = true;
    capBefore.reason = full;
    CHECK(none.stopShortReason(capBefore) == "hit the 15-min limit", "no chunk recorded: no number");
}

// The chain is finished as soon as its last chunk is recorded, so it ends
// without the lane, a view or another chunk; and the end's label.
static void testEnd() {
    g_context = "end/finished";
    // A full chunk, then 2 roots.
    ProposeChain c;
    c.add(range(1, K + 2));
    ProposeChunk chunk = c.nextChunk(kAllResolved);
    c.record(chunk.roots, succeededAll(chunk));
    CHECK(!c.finished(), "roots pending: not finished");
    chunk = c.nextChunk(kAllResolved);
    CHECK(!c.finished() && c.inFlight(), "the last chunk in flight: not finished");
    c.record(chunk.roots, succeededAll(chunk));
    CHECK(c.finished() && c.pendingCount() == 0 && !c.inFlight(), "the last chunk recorded: finished");
    CHECK(c.result().succeeded && c.named() == kProposeChunkSize + 2, "the result at once");

    struct Row {
        const char *what;
        std::map<std::string, std::optional<IntakeStatus>> except;
        std::string firstNamed;
        size_t named;
    };
    // 6 roots; those listed are skipped.
    const Row table[] = {
        {"nothing skipped", {}, idFor(1), 6},
        {"the first root skipped",
         {{idFor(1), IntakeStatus::Proposed}},
         idFor(2), 5},
        {"one named root",
         {{idFor(1), IntakeStatus::Proposed}, {idFor(2), std::nullopt}, {idFor(3), IntakeStatus::Approved},
          {idFor(4), IntakeStatus::Proposed}, {idFor(6), IntakeStatus::Rejected}},
         idFor(5), 1},
    };
    for (const Row &row : table) {
        g_context = std::string("end/label/") + row.what;
        ProposeChain e;
        e.add(range(1, 6));
        Statuses s;
        s.except = row.except;
        for (;;) {
            const ProposeChunk next = e.nextChunk(s.fn());
            if (next.roots.empty()) break;
            e.record(next.roots, succeededAll(next));
        }
        CHECK(e.firstRoot()->id == idFor(1), "the begin's label stays the first root added");
        CHECK(e.firstNamed() != nullptr && e.firstNamed()->id == row.firstNamed &&
                  e.firstNamed()->rootPath == "/income/fixture/" + row.firstNamed,
              "the end's label: the first root proposed or failed");
        CHECK_EQ(e.named(), row.named, "the end's count");
    }
}

static void testProgress() {
    g_context = "progress";
    // Three full chunks.
    ProposeChain c;
    c.add(range(1, 3 * K));
    ProposeChainProgress p = c.progress();
    CHECK(p.done == 0 && p.total == 3 * kProposeChunkSize && p.current.id.empty(), "nothing yet");
    CHECK(c.chunksStarted() == 0 && c.chunkCount() == 3, "the estimate before the first chunk");
    ProposeChunk chunk = c.nextChunk(kAllResolved);
    p = c.progress();
    CHECK(p.done == 0 && p.current.id.empty(), "the first chunk: no current root (the plain line)");
    CHECK(c.chunksStarted() == 1 && c.chunkCount() == 3, "chunk 1 of 3");
    c.record(chunk.roots, succeededAll(chunk));
    p = c.progress();
    CHECK(p.done == kProposeChunkSize && p.total == 3 * kProposeChunkSize && p.current.id.empty(),
          "between chunks: K/3K, no current root");
    chunk = c.nextChunk(kAllResolved);
    p = c.progress();
    CHECK(p.done == kProposeChunkSize && p.current.id == idFor(K + 1) &&
              p.current.rootPath == "/income/fixture/" + idFor(K + 1),
          "the second chunk: its first root");
    CHECK(c.chunksStarted() == 2 && c.chunkCount() == 3, "chunk 2 of 3");
    // The estimate rounds up: one root more needs a chunk of its own, K - 1
    // more fill it.
    c.add(range(3 * K + 1, 3 * K + 1));
    p = c.progress();
    CHECK(p.total == 3 * kProposeChunkSize + 1 && c.chunkCount() == 4, "a root joins: the total and the estimate grow");
    c.add(range(3 * K + 2, 4 * K));
    CHECK(c.total() == 4 * kProposeChunkSize && c.chunkCount() == 4, "roots that fill the last chunk add none");
    c.add(range(4 * K + 1, 4 * K + 1));
    CHECK(c.chunkCount() == 5, "one more does");

    g_context = "progress/skipped";
    // K + 3 roots, the first 3 skipped: one chunk instead of two.
    ProposeChain s;
    s.add(range(1, K + 3));
    CHECK(s.chunkCount() == 2, "the estimate before");
    Statuses st;
    st.except[idFor(1)] = IntakeStatus::Proposed;
    st.except[idFor(2)] = IntakeStatus::Proposed;
    st.except[idFor(3)] = IntakeStatus::Proposed;
    chunk = s.nextChunk(st.fn());
    p = s.progress();
    CHECK(p.done == 3 && p.current.id == idFor(4), "skipped roots count as done");
    CHECK(chunk.ids() == idRange(4, K + 3) && s.chunkCount() == 1, "the estimate shrinks");

    g_context = "progress/not-proposed";
    ProposeChain q;
    q.add(range(1, K + 3));
    q.nextChunk(kAllResolved);
    CHECK(q.notProposed() == idRange(1, K + 3), "a refused chunk: in flight, then pending");
    CHECK(q.pendingIds() == idRange(K + 1, K + 3), "pending only (quit: the chunk in flight runs on)");
}

// The status bar texts the chain's entry goes through (ActivityModel).
static void testStatusBarTexts() {
    g_context = "status-bar";
    const std::string first = "Fixture Artist \xE2\x80\x93 First";
    const std::string current = "Fixture Artist \xE2\x80\x93 Tenth";
    ActivityModel m;
    m.begin(activityChainKey(1), ActivityKind::Propose, 49, first, 0);
    CHECK(m.line(0) && m.line(0)->text == "Proposing 49 albums" + kDots, "before the first chunk ends");
    // The first chunk: progress with no current root keeps the plain line.
    m.progress(activityChainKey(1), 0, 49, "");
    CHECK(m.line(0)->text == "Proposing 49 albums" + kDots, "the first chunk runs");
    m.progress(activityChainKey(1), 10, 49, current);
    CHECK(m.line(0)->text == "Proposing 10/49: " + current && m.line(0)->done == 10 && m.line(0)->total == 49,
          "Proposing 10/49: Artist – Album");
    m.rename(activityChainKey(1), ActivityKind::Propose, 55, first);
    m.progress(activityChainKey(1), 10, 55, current);
    CHECK(m.line(0)->text == "Proposing 10/55: " + current, "roots joined: the new total");
    ActivityResult failed3;
    failed3.succeeded = false;
    failed3.reason = "3 of 49 albums";
    m.end(activityChainKey(1), failed3, 1);
    CHECK(m.line(1)->text == "Propose failed: 3 of 49 albums" && m.line(1)->icon == ActivityIcon::Cross,
          "a partial failure shows a cross");
    ActivityModel ok;
    ok.begin(activityChainKey(2), ActivityKind::Propose, 49, first, 0);
    ok.end(activityChainKey(2), ActivityResult(), 1, 49);
    CHECK(ok.line(1)->text == "Proposed 49 albums" && ok.line(1)->icon == ActivityIcon::Check, "all done");
    CHECK(activityChainKey(2) == "chain:2" && activityChainKey(2) != activityLaneKey(2), "its own key space");
}

int main() {
    @autoreleasepool {
        testAdd();
        testNextChunk();
        testRecord();
        testStop();
        testResult();
        testStopLine();
        testCapStop();
        testEnd();
        testProgress();
        testStatusBarTexts();
    }
    TEST_MAIN_END();
}
