#pragma once
//
//  SyncRig.h
//
//  SyncScenarios.h on the component's playlist sync. The platform's test gives
//  the file of the sync map.
//

#include "SyncScenarios.h"
#define JL_TEST_SYNC_ACTIONS  // below
#include "NoMenuActions.h"
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalMenuActions.h"
#include "tidal/fb2k/TidalSync.h"
#include <stdexcept>

JL_COMPONENT_BEGIN(tidal)

// Each scenario has its own.
TidalPlatform tidalPlatform() { throw std::logic_error("not here"); }

// The scenario answers.
void copyTextToClipboard(const std::string &) {}
void showMessage(std::string_view title, const std::string &text) { syncing::tell(std::string(title), text); }
bool confirmSync(std::string_view title, const std::string &text) { return syncing::confirm(std::string(title), text); }

namespace syncing {

class CoreRig : public Rig {
public:
    explicit CoreRig(SyncMapFile file) : file_(std::move(file)) {
        file_.write = noting(std::move(file_.write));
    }

    void restart() override {
        const auto session = api_ ? api_->session() : nullptr;
        api_.emplace(ApiServices{.http = std::make_shared<SyncServer>(),
                                 .executor = executor(),
                                 .clock = std::shared_ptr<Clock>(executor(), &executor()->clock()),
                                 .limiter = std::make_shared<RateLimiter>(),
                                 .gates = std::make_shared<ApiGates>()});
        if (session) api_->setSession(*session);
        panels_.clear();
        // The ones before may still be waited for.
        runners_.push_back(makeSyncRunner(
            *api_, executor(), file_,
            [](const ListOf<Track> &tracks) {
                std::vector<std::string> ids;
                for (const auto &track : tracks) ids.push_back(track->id);
                seeded(ids);
            },
            [this] { return api_->session() != nullptr; }));
        events_ = runner().events.add([this](const SyncEvent &event) {
            int panel = 0;
            for (const auto &[number, origin] : panels_) {
                if (event.origin == origin.get()) panel = number;
            }
            switch (event.kind) {
                case SyncEvent::Kind::Started: return started(panel);
                case SyncEvent::Kind::Status: return status(panel, event.message, event.isBusy);
                case SyncEvent::Kind::Finished: return finished(panel, event.message, runner().isRunning());
            }
        });
    }
    std::optional<std::string> start(SyncDirection direction, int panel) override {
        if (panel == 0) return runner().start(direction, nullptr);
        auto &origin = panels_[panel];
        if (!origin) origin = std::make_shared<int>(panel);
        return runner().start(direction, origin);
    }
    void closePanel(int panel) override { panels_.erase(panel); }
    bool isRunning() override { return runner().isRunning(); }
    void setSession(std::optional<Session> session) override { api_->setSession(std::move(session)); }

    void writeMap(const SyncMap &map) override {
        saveSyncMap(map, file_);
        isWritten_ = false;
    }
    std::optional<Json> mapIfWritten() override {
        if (!std::exchange(isWritten_, false)) return std::nullopt;
        const auto stored = file_.read(file_.path());
        const auto map = stored && stored.value() ? SyncMap::fromStored(*stored.value()) : std::nullopt;
        return map ? map->stored() : Json::string("no map");
    }
    void closeClient() override { api_->close(); }

protected:
    using Write = std::function<Status(const std::string &path, const Json &map)>;
    Write noting(Write write) {
        return [this, write = std::move(write)](const std::string &path, const Json &map) {
            const Status written = write(path, map);
            isWritten_ = isWritten_ || written;
            return written;
        };
    }

    SyncMapFile file_;

private:
    SyncRunner &runner() { return *runners_.back(); }

    bool isWritten_ = false;
    std::optional<ApiClient> api_;
    std::map<int, std::shared_ptr<int>> panels_;
    std::vector<std::unique_ptr<SyncRunner>> runners_;
    ObserverList<const SyncEvent &>::Token events_;
};

/// What differs from the recording, or nothing.
inline std::string differenceFrom(const std::map<std::string, std::vector<std::string>> &recorded, Rig &rig, const Scenario &scenario) {
    const auto found = recorded.find(scenario.name);
    if (found == recorded.end()) return std::string(scenario.name) + " isn't recorded";
    return player::firstDifference(scenario.name, outcome(rig, scenario), found->second);
}

}
JL_COMPONENT_END
