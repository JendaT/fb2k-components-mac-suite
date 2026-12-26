// The scenarios of DownloadScenarios.h on DownloadSession.
#include "tidal/DownloadSession.h"
#include "DownloadScenarios.h"
#include "common/tests/Check.h"
#include <fstream>
#include <map>

using namespace jl;
using namespace jl::tidal;
using namespace jl::tidal::downloads;

namespace {

struct SessionRig final : Rig {
    DownloadSession session;
    bool isThere = false;

    void follow(SaveEvent event) { isThere = session.follow(event) || isThere; }
    void restart() override { session = {}; }
    void queued(std::size_t tracks) override { follow({.kind = SaveEvent::Kind::Queued, .count = tracks}); }
    void started(const std::string &destination) override { follow({.kind = SaveEvent::Kind::BatchStarted, .name = destination}); }
    void track(const std::string &name) override { follow({.kind = SaveEvent::Kind::TrackStarted, .name = name}); }
    void trackEnded(const std::string &name, Outcome outcome, const std::optional<std::string> &reason) override {
        follow({.kind = SaveEvent::Kind::TrackEnded, .name = name, .outcome = static_cast<SaveOutcome>(outcome), .reason = reason});
    }
    void ended(std::size_t unprocessed, Outcome outcome, const std::optional<std::string> &reason) override {
        follow({.kind = SaveEvent::Kind::BatchEnded, .count = unprocessed, .outcome = static_cast<SaveOutcome>(outcome), .reason = reason});
    }
    void pressCancel() override { session.cancel(); }
    void pressClose() override { isThere = false; }
    void closeWindow() override {
        session.closeWindow();
        isThere = false;
    }
    Shown shown() override {
        const DownloadView &v = session.view();
        if (v.canShowFolder != !session.folder().empty() && !v.isRunning) note("!! another folder");
        return {.isThere = isThere, .isRunning = v.isRunning, .destination = v.destination, .count = v.count, .current = v.current,
                .summary = v.summary, .problems = text::join(v.problems, "\n"), .done = static_cast<double>(v.done), .total = static_cast<double>(v.total),
                .canCancel = v.canCancel, .canShowFolder = v.canShowFolder, .hasList = !v.isRunning && !v.problems.empty()};
    }
};

}

TEST(scenariosAsRecorded) {
    std::map<std::string, std::string> recorded;
    std::ifstream in(JL_FIXTURES "/download_scenarios.txt", std::ios::binary);
    for (std::string line, name; std::getline(in, line);) {
        if (line.starts_with("== ")) name = line.substr(3);
        else if (!line.starts_with("#")) recorded[name] += line + "\n";
    }
    CHECK_EQ(recorded.size(), scenarios().size());
    for (const Scenario &scenario : scenarios()) {
        SessionRig rig;
        scenario.run(rig);
        CHECK_EQ(rig.written, recorded[scenario.name]);
    }
}
