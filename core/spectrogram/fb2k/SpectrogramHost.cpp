#include "spectrogram/fb2k/SpectrogramHost.h"
#include "spectrogram/fb2k/SpectrogramIds.h"
#include <SDK/foobar2000.h>
#include <atomic>
#include <mutex>

JL_COMPONENT_BEGIN(spectrogram)

namespace {
struct Hooks {
    std::mutex mutex;
    std::vector<std::weak_ptr<std::function<void()>>> all;
};
Hooks& hooks() { static Hooks h; return h; }
std::atomic<bool> g_quitting{false};

class spectrogram_initquit : public initquit {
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
FB2K_SERVICE_FACTORY(spectrogram_initquit);
}

QuitHook::QuitHook(std::function<void()> quit) : _quit(std::make_shared<std::function<void()>>(std::move(quit))) {
    const std::lock_guard lock(hooks().mutex);
    std::erase_if(hooks().all, [](const auto& hook) { return hook.expired(); });
    hooks().all.push_back(_quit);
}

bool quitting() { return g_quitting; }

void showPreferencesPage() {
    try {
        const auto control = ui_control::get();
        if (control.is_valid()) control->show_preferences(kPreferencesPageGuid);
    } catch (...) {
        console::error("[Spectrogram] Failed to open preferences");
    }
}

JL_COMPONENT_END
