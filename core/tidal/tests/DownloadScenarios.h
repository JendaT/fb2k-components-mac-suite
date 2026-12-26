#pragma once
// What the window of downloads shows while tracks are saved: from what the saver tells and what the user presses to the
// texts, the bar and whether the window is there. The text is compared with fixtures/download_scenarios.txt, recorded
// once from the Mac's window, and never changed to make a test pass.
//
// The Mac component's Tests/DownloadPanelTests.mm runs the same scenarios on its own window.
#include "common/Numbers.h"
#include "common/Text.h"
#include <functional>
#include <optional>
#include <string>
#include <vector>

namespace jl::tidal::downloads {

struct Shown {
    bool isThere = false;  // the window
    bool isRunning = false;
    std::string destination, count, current, summary, problems;
    double done = 0, total = 0;
    bool canCancel = false, canShowFolder = false, hasList = false;
};

enum Outcome { Saved, Skipped, Failed, Cancelled };

class Rig {
public:
    virtual ~Rig() = default;

    virtual void restart() = 0;
    virtual void queued(std::size_t tracks) = 0;
    virtual void started(const std::string &destination) = 0;
    virtual void track(const std::string &name) = 0;
    virtual void trackEnded(const std::string &name, Outcome outcome, const std::optional<std::string> &reason) = 0;
    virtual void ended(std::size_t unprocessed, Outcome outcome, const std::optional<std::string> &reason) = 0;
    virtual void pressCancel() = 0;
    virtual void pressClose() = 0;
    virtual void closeWindow() = 0;
    virtual Shown shown() = 0;

    std::string written;
    void note(const std::string &line) { written += "  " + line + "\n"; }
    /// After what has just happened.
    void look(const std::string &what) {
        written += "> " + what + "\n";
        const Shown s = shown();
        note(std::string(s.isThere ? "window, " : "no window, ") + (s.isRunning ? "running" : "ended"));
        note(s.destination);
        if (s.isRunning) {
            note(s.count + " | " + s.current + " | " + num::fixed(s.done, 0) + " of " + num::fixed(s.total, 0) + (s.canCancel ? "" : " | no Cancel"));
        } else {
            note(s.summary + (s.canShowFolder ? "" : " | no folder"));
            if (s.hasList) for (const std::string_view line : text::split(s.problems, "\n")) note("- " + std::string(line));
        }
    }

    void queue(std::size_t tracks) { queued(tracks); look("queued " + std::to_string(tracks)); }
    void start(const std::string &destination) { started(destination); look("into " + destination); }
    void go(const std::string &name) { track(name); look("at " + name); }
    void end(const std::string &name, Outcome outcome, const std::optional<std::string> &reason = std::nullopt) {
        trackEnded(name, outcome, reason);
        look("ended " + name);
    }
    void endBatch(std::size_t unprocessed = 0, Outcome outcome = Cancelled, const std::optional<std::string> &reason = std::nullopt) {
        ended(unprocessed, outcome, reason);
        look("batch ended, " + std::to_string(unprocessed) + " left");
    }
    void cancel() { pressCancel(); look("Cancel"); }
};

struct Scenario { const char *name; void (*run)(Rig &rig); };

inline const std::vector<Scenario> &scenarios() {
    static const std::vector<Scenario> all = {
        {"one batch",
         [](Rig &rig) {
             rig.queue(3);
             rig.start("/music/in");
             rig.go("Track 1");
             rig.go("Ada - One");
             rig.end("Ada - One", Saved);
             rig.go("Ada - Two");
             rig.end("Ada - Two", Skipped, "exists");
             rig.go("Ada - Three");
             rig.end("Ada - Three", Failed, "write failed");
             rig.endBatch();
             rig.pressClose();
             rig.look("Close");
         }},
        {"without reasons",
         [](Rig &rig) {
             rig.queue(2);
             rig.start("/music/in");
             rig.end("a", Skipped);
             rig.end("b", Failed);
             rig.endBatch();
         }},
        {"batches after each other",
         [](Rig &rig) {
             rig.queue(1);
             rig.start("/music/one");
             rig.queue(2);
             rig.go("a");
             rig.end("a", Saved);
             rig.endBatch();
             rig.start("/music/two");
             rig.go("b");
             rig.end("b", Skipped, "exists");
             rig.end("c", Saved);
             rig.endBatch();
             rig.queue(1);
             rig.start("/music/three");
             rig.end("d", Saved);
             rig.endBatch();
         }},
        {"cancelled",
         [](Rig &rig) {
             rig.queue(4);
             rig.start("/music/in");
             rig.go("a");
             rig.end("a", Saved);
             rig.cancel();
             rig.go("b");
             rig.end("b", Cancelled, "cancelled");
             rig.endBatch(2);
         }},
        {"cancelled, and more queued",
         [](Rig &rig) {
             rig.queue(2);
             rig.start("/music/in");
             rig.cancel();
             rig.queue(1);
             rig.endBatch(2);
             rig.start("/music/in");
             rig.end("c", Saved);
             rig.endBatch();
         }},
        {"a batch that can't start",
         [](Rig &rig) {
             rig.queue(2);
             rig.endBatch(2, Failed, "folder not reachable: /music/gone");
             rig.queue(1);
             rig.endBatch(1, Failed);
         }},
        {"dropped before it starts",
         [](Rig &rig) {
             rig.queue(2);
             rig.endBatch(2);
         }},
        {"closed while it runs",
         [](Rig &rig) {
             rig.queue(2);
             rig.start("/music/in");
             rig.closeWindow();
             rig.look("window closed");
             rig.end("a", Saved);
             rig.end("b", Saved);
             rig.endBatch();
             rig.queue(1);
             rig.closeWindow();
             rig.queue(1);
             rig.closeWindow();
             rig.look("window closed");
             rig.start("/music/in");
             rig.end("c", Saved);
             rig.endBatch();
             rig.end("d", Failed, "x");
             rig.endBatch();
         }},
        {"closed at the end",
         [](Rig &rig) {
             rig.queue(1);
             rig.end("a", Saved);
             rig.endBatch();
             rig.closeWindow();
             rig.look("window closed");
             rig.queue(1);
             rig.end("b", Saved);
             rig.endBatch();
         }},
        {"more ends than tracks",
         [](Rig &rig) {
             rig.queue(0);
             rig.end("a", Saved);
             rig.end("b", Saved);
             rig.endBatch();
             rig.endBatch();
         }},
    };
    return all;
}

}
