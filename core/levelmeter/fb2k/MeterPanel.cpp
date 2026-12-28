//
//  MeterPanel.cpp
//  core/levelmeter
//

#include "levelmeter/fb2k/MeterPanel.h"
#include <type_traits>

JL_COMPONENT_BEGIN(levelmeter)

static_assert(!std::is_move_constructible_v<MeterPanel> && !std::is_move_assignable_v<MeterPanel>);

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
    if (_session.tick(now, _lr, sampleRate, channels, visible, _source.continues())) _window.show(_session.snapshot());
}

bool MeterPanel::click(HitArea area) {
    if (!_session.reset(area)) return false;
    _window.show(_session.snapshot());
    return true;
}

void MeterPanel::choose(int id) {
    const auto command = (MenuCommand)id;
    click(resetBy(command));
    if (chooseStyle(settings(), command)) settingsChanged().notify({});
    if (command == MenuCommand::Preferences) showPreferences();
}

JL_COMPONENT_END
