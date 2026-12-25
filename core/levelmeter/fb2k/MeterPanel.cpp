//
//  MeterPanel.cpp
//  core/levelmeter
//

#include "levelmeter/fb2k/MeterPanel.h"
#include "levelmeter/LevelMeterConfig.h"

JL_COMPONENT_BEGIN(levelmeter)

void MeterPanel::open() {
    applySettings();
    _settingsToken = settingsChanged().add([this](const SettingsChange &) { applySettings(); });
    _trackToken = newTrack().add([this] {
        _session.newTrack(settings());
        _window.show(_session.snapshot());
    });
    _quitToken = quitting().add([this] {
        _window.stopTimer();
        _source.release();
    });
}

void MeterPanel::applySettings() {
    _session.applySettings(settings());
    _window.settingsChanged();
    _window.show(_session.snapshot());
}

bool MeterPanel::start(double now) {
    if (isQuitting()) return false;
    _session.start(now);
    return true;
}

void MeterPanel::tick(double now, bool visible) {
    if (isQuitting()) { _window.stopTimer(); return; }
    double sampleRate = 0;
    int channels = 2;
    if (!_source.pull(_lr, sampleRate, channels)) _lr.clear();
    if (_session.tick(now, _lr, sampleRate, channels, visible)) _window.show(_session.snapshot());
}

bool MeterPanel::click(HitArea area) {
    if (!_session.reset(area)) return false;
    _window.show(_session.snapshot());
    return true;
}

void MeterPanel::choose(int command) {
    switch ((MenuCommand)command) {
        case MenuCommand::ResetPeaks: click(HitArea::Peaks); break;
        case MenuCommand::ResetLoudness: click(HitArea::Loudness); break;
        case MenuCommand::Digital:
        case MenuCommand::Analog:
            setConfigInt(settings(), kKeyStyle,
                         (int)((MenuCommand)command == MenuCommand::Analog ? MeterStyle::Analog : MeterStyle::Digital));
            settingsChanged().notify({});
            break;
        case MenuCommand::Preferences: showPreferences(); break;
    }
}

JL_COMPONENT_END
