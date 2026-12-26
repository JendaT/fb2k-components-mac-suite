#pragma once
#include "common/Input.h"
#include "vectorscope/FrameTiming.h"
#include "vectorscope/ScopeEngine.h"
#include "vectorscope/fb2k/ScopeHost.h"
#include "vectorscope/fb2k/ScopeSource.h"

JL_COMPONENT_BEGIN(vectorscope)

// One vectorscope in foobar2000, without its window: ties the engine to the sound, the settings and the end of the
// application. Main thread. What is Changed has to be shown again by the window.
class ScopePanel {
public:
    struct Window {
        std::function<void()> settingsChanged;                     // the engine has them already; colours, glass and layout are to be read again
        std::function<void()> stopTimer;                           // foobar2000 is quitting
    };
    ScopePanel(std::shared_ptr<const Clock> clock, Window window);
    // What it registers in open() points at this object.
    ScopePanel(const ScopePanel&) = delete;
    ScopePanel& operator=(const ScopePanel&) = delete;

    void open();                                                   // the window is there: applies the settings and listens from now on
    bool quitting() const { return ScopeHost::shared().quitting(); }   // too late for a timer or a stream

    // The display timer, with its times in seconds.
    bool start(double now);                                        // before it starts. False: it must not
    void stop() { timing_.stop(); }
    ScopeEngine::Changed tick(double now, bool visible);           // visible: in a window, and neither it nor what it lies in is hidden

    // A stream is kept while the panel is in a window, hidden or not (ScopeSource.h).
    void entersWindow() { if (!quitting()) source_.ensureStream(); }
    ScopeEngine::Changed leavesWindow();
    ScopeEngine::Changed hides();

    const std::shared_ptr<ScopeEngine>& engine() const { return engine_; }

    static std::vector<MenuItem> menu();
    void choose(int id) const;

private:
    void applySettings();

    const Window window_;
    const std::shared_ptr<ScopeEngine> engine_ = std::make_shared<ScopeEngine>();   // shared with the view, which can outlast the panel
    ScopeSource source_;
    FrameTiming timing_;
    std::vector<float> lr_;
    SettingsChanged::Token settingsToken_;
    ObserverList<>::Token quitToken_;
};

JL_COMPONENT_END
