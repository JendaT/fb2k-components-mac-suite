#include "spectrum/fb2k/SpectrumHost.h"
#include "spectrum/fb2k/SpectrumIds.h"
#include <SDK/foobar2000.h>
#include <atomic>
#include <mutex>

JL_COMPONENT_BEGIN(spectrum)

namespace {
struct Hooks {
    std::mutex mutex;
    std::vector<std::weak_ptr<std::function<void()>>> all;
};
Hooks& hooks() { static Hooks h; return h; }
std::atomic<bool> g_quitting{false};

class spectrum_initquit : public initquit {
public:
    void on_quit() override {
        g_quitting = true;
        std::vector<std::weak_ptr<std::function<void()>>> now;
        {
            const std::lock_guard lock(hooks().mutex);
            now = hooks().all;
        }
        for (const auto& hook : now)
            if (const auto quit = hook.lock()) (*quit)();
    }
};
FB2K_SERVICE_FACTORY(spectrum_initquit);
}

QuitHook::QuitHook(std::function<void()> quit) : _quit(std::make_shared<std::function<void()>>(std::move(quit))) {
    const std::lock_guard lock(hooks().mutex);
    std::erase_if(hooks().all, [](const auto& hook) { return hook.expired(); });
    hooks().all.push_back(_quit);
}

bool quitting() { return g_quitting; }

bool isPlaying() {
    try {
        const auto control = playback_control::get();
        return control.is_valid() && control->is_playing() && !control->is_paused();
    } catch (...) {
        return false;
    }
}

void showPreferencesPage() {
    try {
        const auto control = ui_control::get();
        if (control.is_valid()) control->show_preferences(guid_preferences_page);
    } catch (...) {
        console::error("[Spectrum] Failed to open preferences");
    }
}

void noteLateStart(int ms) {
    FB2K_console_formatter() << "[Spectrum] first live frame " << ms << " ms after shown";
}

JL_COMPONENT_END
