//
//  MeterPanel.h
//  core/levelmeter
//
//  One meter in foobar2000, without its window: ties a session to the sound,
//  the settings, track changes and the end of the application. Main thread.
//

#pragma once

#include "levelmeter/MeterSession.h"
#include "levelmeter/fb2k/MeterHost.h"
#include "levelmeter/fb2k/MeterSource.h"
#include <functional>
#include <vector>

JL_COMPONENT_BEGIN(levelmeter)

class MeterPanel {
public:
    // What the window does when it is told.
    struct Window {
        std::function<void()> settingsChanged;            // colours, glass and layout are to be read again
        std::function<void(const Snapshot &)> show;
        std::function<void()> stopTimer;                  // foobar2000 is quitting
    };
    explicit MeterPanel(Window window) : _window(std::move(window)) {}
    // What it registers in open() points at this object.
    MeterPanel(const MeterPanel &) = delete;
    MeterPanel &operator=(const MeterPanel &) = delete;

    // The window is there: applies the settings and listens from now on.
    void open();

    // Before the display timer starts. False: too late for one.
    bool start(double now);
    // For each beat of the timer while the view is in a window, even one that
    // is covered or minimised, so the integrated loudness misses nothing.
    void tick(double now, bool visible);
    // The view disappeared.
    void hide() { _source.hide(); }

    // False: nothing there to reset.
    bool click(HitArea area);
    std::vector<MenuItem> menu() const { return contextMenu(settings()); }
    void choose(int id);

private:
    void applySettings();

    Window _window;
    MeterSession _session;
    MeterSource _source;
    std::vector<float> _lr;
    SettingsChanged::Token _settingsToken;
    ObserverList<>::Token _trackToken, _quitToken;
};

JL_COMPONENT_END
