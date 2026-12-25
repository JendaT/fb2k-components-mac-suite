#include <SDK/foobar2000.h>
#include "fb2k/SdkServices.h"
#include "playback_controls/Bundle.h"
#include "playback_controls/fb2k/ControlsHost.h"

JL_COMPONENT_BEGIN(playback_controls)

namespace {
class SdkSelectors final : public Selectors, private fb2k::toolbarDropDownNotify {
public:
    std::vector<std::pair<Uuid, std::string>> list() override {
        std::vector<std::pair<Uuid, std::string>> all;
        attempt("list the selectors", [&] {
            for (const auto& each : fb2k::toolbarDropDown::enumerate()) all.emplace_back(fb2kx::fromGuid(each->getGuid()), nameOf(each));
        });
        return all;
    }

    std::optional<SelectorState> state(const Uuid& id) override {
        std::optional<SelectorState> known;
        attempt("read a selector", [&] {
            const fb2k::toolbarDropDown::ptr found = find(id);
            if (found.is_empty()) return;
            SelectorState now{.name = nameOf(found)};
            const std::size_t count = found->getNumValues();
            for (std::size_t i = 0; i < count; i++) {
                pfc::string8 value;
                found->getValue(i, value);
                now.values.emplace_back(value.c_str());
            }
            if (const std::size_t selected = found->getSelectedIndex(); selected < count) now.selected = selected;
            known = std::move(now);
        });
        return known;
    }

    void opens(const Uuid& id) override {
        attempt("open a selector", [&] { if (const auto found = find(id); found.is_valid()) found->onDropDown(); });
    }

    void select(const Uuid& id, std::size_t index) override {
        attempt("select", [&] {
            const auto found = find(id);
            if (found.is_valid() && index < found->getNumValues()) found->setSelectedIndex(index);
        });
        report();                                              // foobar2000 may tell nothing if it refused
    }

    ObserverList<>& changed() override { return changed_; }

    void quit() {
        attempt("leave the selectors", [&] {
            for (const auto& each : std::exchange(followed_, {})) each.second->removeNotify(this);
        });
        bundle_.drop();
        quit_ = true;
    }

private:
    void contentChanged() override { report(); }
    void selectionChanged() override { report(); }
    void report() {
        services().executor->postMain([this] { if (!quit_) bundle_.report(); });   // it stays until the process ends
    }

    template <class F> static void attempt(const char* what, F f) {
        fb2kx::guarded((std::string("[PlaybackControls] Failed to ") + what).c_str(), f);
    }
    static std::string nameOf(const fb2k::toolbarDropDown::ptr& list) {
        pfc::string8 longName, shortName;
        list->getLongName(longName);
        list->getShortName(shortName);
        return selectorName(fb2kx::view(longName), fb2kx::view(shortName));
    }
    // Followed from the first time that something shows it.
    fb2k::toolbarDropDown::ptr find(const Uuid& id) {
        if (quit_ || core_api::is_shutting_down()) return {};
        if (const auto known = followed_.find(id); known != followed_.end()) return known->second;
        const GUID guid = fb2kx::toGuid(id);
        for (const auto& each : fb2k::toolbarDropDown::enumerate()) {
            if (each->getGuid() != guid) continue;
            each->addNotify(this);
            followed_[id] = each;
            return each;
        }
        return {};
    }

    std::map<Uuid, fb2k::toolbarDropDown::ptr> followed_;
    ObserverList<> changed_;
    Bundle bundle_{services().executor, kWait, [this] { if (!core_api::is_shutting_down()) changed_.notify(); }};
    bool quit_ = false;
};

SdkSelectors& sdkSelectors() {
    static SdkSelectors& all = *new SdkSelectors;              // never destroyed: foobar2000 may still report to it while the app exits
    return all;
}

class SelectorWatch : public initquit {
public:
    void on_init() override {
        services().executor->postMain([] {                     // when all components are ready
            if (core_api::is_shutting_down()) return;
            std::string names;
            for (const auto& each : selectors().list()) names += (names.empty() ? "" : ", ") + each.second;
            services().log->line("Selectors: " + (names.empty() ? "none" : names));
        });
    }
    void on_quit() override { sdkSelectors().quit(); }
};

FB2K_SERVICE_FACTORY(SelectorWatch);
}

Selectors& selectors() { return sdkSelectors(); }

JL_COMPONENT_END
