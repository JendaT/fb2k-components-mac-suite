#include "wave_seekbar/SeekbarScene.h"

#include "wave_seekbar/OverlayText.h"
#include "wave_seekbar/WaveformColorMap.h"
#include "wave_seekbar/WaveformGeometry.h"

#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(wave_seekbar)

SeekbarScene::SeekbarScene(SceneHost &host, SeekbarPainter &painter, MixerDeck &deck, const Services &services)
    : _host(host), _painter(painter), _store(services.settings), _text(services.text), _log(services.log),
      _sizes(services.text), _picture(painter), _effects(painter),
      _mixer(std::make_unique<MixerController>(static_cast<MixerHost &>(*this), deck, services.clock, services.executor, services.settings, services.log)) {
    reloadSettings();
}

SeekbarScene::~SeekbarScene() { *_alive = false; }

// MARK: - Settings

void SeekbarScene::reloadSettings() {
    const settings::SeekbarSettings before = _settings;
    _settings = settings::SeekbarSettings::read(*_store);
    // Classic styles mix mono differently from each other
    const Family family = familyOf(_settings.style);
    if (family != familyOf(before.style) || (family == Family::Classic && _settings.style != before.style) ||
        _settings.split != before.split) {
        _picture.drop();
    }
    _sizes.setSize(_settings.textSize);
    _phrases.configure(_settings.phraseMarkers, _settings.phraseLength, _settings.phraseBreakColours, _settings.phraseFollowGrid);
    _view.configure(_settings.zoomEnabled, _settings.zoomFollow);
    if (_designActive) _view.reset();
    follow();
    _mixer->configure(_settings.controlsMode == settings::ControlsMixer, _settings.beatSize, _settings.snapToBeat,
                      _settings.phraseFollowGrid);
    reloadColours();
}

void SeekbarScene::reloadColours() {
    const bool dark = _host.dark();
    _colours = settings::readColours(*_store, dark);
    // Over glass (or a see-through colour) the guides are derived against
    // the appearance instead
    theme::RGB background = theme::RGB::fromARGB(_colours.background);
    if (seeThrough() || (_colours.background >> 24) < 128) background = dark ? theme::RGB{ 0, 0, 0 } : theme::RGB{ 1, 1, 1 };
    _look = { _settings.style, _settings.mono, _settings.split, _settings.gradientBands, _settings.bodyTintStrength,
              theme::deriveTokens(theme::RGB::fromARGB(_colours.wave), background) };
    _picture.recolour();
    _host.coloursChanged();
}

void SeekbarScene::setPresentation(const SlotPresentation &presentation) {
    _presentation = presentation;
    _picture.drop();        // the waveform's rect may change with the ruler, gutter and margins
    reloadColours();
}

// MARK: - The track

void SeekbarScene::setWaveform(const WaveformData *data) {
    _data = data;
    _effects.forgetTrack();
    if (!data) _view.reset();       // a new track, or none
    _picture.drop();
}

void SeekbarScene::setDetail(const WaveformDetail *detail) {
    if (detail == _detail) return;
    _detail = detail;
    _picture.drop();
}

void SeekbarScene::setPhraseGrid(const PhraseGrid *grid) {
    _grid = grid;
    _trustedGrid = grid ? std::make_shared<const TrustedGrid>(*grid) : nullptr;
    _phrases.setGrid(grid);
    _mixer->setGrid(_trustedGrid);
    _host.redraw();
}

void SeekbarScene::forgetData() {
    setDetail(nullptr);
    setWaveform(nullptr);
    _grid = nullptr;
    _trustedGrid.reset();
    _phrases.setGrid(nullptr);
}

void SeekbarScene::setPosition(double position) {
    _position = position;
    follow();
}

bool SeekbarScene::changesAt(double seconds) {
    if (!(_duration > 0.0)) return false;
    if (_settings.shadePlayed && _settings.playedDimming > 0.0 && settings::cursorEffectAnimates(_settings.cursorEffect)) return true;
    if (_settings.cursorTime && std::floor(seconds) != std::floor(_position * _duration)) return true;
    return std::fabs(seconds / _duration - _position) > positionRedrawThreshold(_host.bounds().w) / _view.range().zoom;
}

void SeekbarScene::follow() {
    if (_view.following()) _view.follow(_position, wavePixels(), _host.now(), _mixer->shownOutput());
}

// The zoom belongs to Classic, and so does the glass
void SeekbarScene::setDesignActive(bool on) {
    if (on == _designActive) return;
    _designActive = on;
    if (on) {
        _view.reset();
        _picture.drop();        // not needed until Classic is back
    }
    reloadColours();
    _host.redraw();
}

void SeekbarScene::setDesignWaiting(bool on) {
    if (on == _designWaiting) return;
    _designWaiting = on;
    _host.redraw();
}

void SeekbarScene::moveDesignCursor(double position) {
    const double before = _position;
    setPosition(position);
    if (!_settings.cursorTime || !(_duration > 0.0)) return;
    const Rect cursor = layout::cursorRect(_host.bounds(), waveformRect());
    const auto placed = [&](double at) { return overlay::cursorX(_view.range(), _host.scale(), cursor, at); };
    const std::optional<double> x = placed(position);
    if (!x) return;
    const bool sameSecond = std::floor(position * _duration) == std::floor(before * _duration);
    if (sameSecond && x == placed(before)) return;
    const std::optional<Rect> chip = overlay::chipRect(_sizes, cursor, overlay::formatClock(position * _duration), *x);
    if (sameSecond && chip == _chipDrawn) return;
    for (const std::optional<Rect> &r : { _chipDrawn, chip }) {
        if (r) _host.redrawPart(r->inset(-1.0, -1.0));
    }
}

bool SeekbarScene::hasTrack() const { return _data && _data->isValid() && _duration > 0.0; }

const WaveformDetail *SeekbarScene::usableDetail() const {
    return _detail && _data && _detail->matches(*_data) ? _detail : nullptr;
}

// MARK: - Layout

layout::Scales SeekbarScene::scales() const {
    return { _sizes.scale(), _settings.timeRuler, _settings.levelScale, _presentation, _designActive };
}

// On whole pixels: the picture is built at the pixel size and would be
// resampled (blurred) into a rect that isn't, e.g. beside a 67.2 pt gutter
Rect SeekbarScene::waveformRect() { return _host.aligned(layout::waveformRect(_host.bounds(), scales())); }

Rect SeekbarScene::designRect() {
    return layout::designRect(_host.bounds(), waveformRect(), layout::rulerHeight(_host.bounds(), scales()));
}

// The summary and the readout show with the analytics controls, as the
// preferences set them
int SeekbarScene::summaryMode() const {
    return _settings.controlsMode == settings::ControlsAnalytics ? _settings.summaryMode : settings::SummaryOff;
}
bool SeekbarScene::readoutOn() const { return _settings.controlsMode == settings::ControlsAnalytics && _settings.hoverReadout; }

// On hover, and while one of its menus is open
Bar SeekbarScene::bar(const Rect &wave) {
    if (!attended() || !hasTrack()) return {};
    const std::optional<Size> cog = _painter.cogSize(layout::kBarIconSize * _sizes.scale());
    return barFor(wave, _mixer->ready(), _mixer->beatSize(), cog, _sizes);
}

std::optional<Rect> SeekbarScene::zoomButton(const Rect &wave) {
    if (!_view.range().zoomed()) return std::nullopt;
    return zoomButtonRect(wave, badgeRowRight(wave, bar(wave)), _sizes);
}

bool SeekbarScene::overBar() { return _pointer && bar(waveformRect()).contains(*_pointer); }

bool SeekbarScene::overZoomButton() {
    if (!_pointer) return false;
    const std::optional<Rect> box = zoomButton(waveformRect());
    return box && box->contains(*_pointer);
}

// With Snap on in the mixer, while the mouse is over the waveform (not the
// bar or the zoom button, not dragging the loop)
bool SeekbarScene::snapLineShown(const Rect &wave) {
    return _mixer->snap() && _pointer && !_mixer->loopDragging() && _pointer->x >= wave.x && _pointer->x < wave.right() &&
           _mixer->ready() && !overZoomButton() && !overBar();
}

// MARK: - Drawing

bool SeekbarScene::opaque() const { return !_designActive && !seeThrough() && (_colours.background >> 24) == 0xFF; }

void SeekbarScene::draw(Canvas &canvas) {
    const Rect bounds = _host.bounds();
    // Over glass an opaque colour is left out so the blur shows, but a
    // translucent one tints it. A host that shows through gets no fill at all.
    const std::uint32_t alpha = _colours.background >> 24;
    const double ruler = layout::rulerHeight(bounds, scales());
    if (_designActive) {
        // The design has its rect; the ruler's strip is ours
        if (ruler > 0.0 && !seeThrough()) canvas.fill(Shape::of({ 0, 0, bounds.w, ruler }), { themeColour({ _colours.background }) });
    } else if (!seeThrough() || (!_presentation.transparent && alpha > 0 && alpha < 0xFF)) {
        canvas.fill(Shape::of(bounds), { themeColour({ _colours.background }) });
    }

    const bool hasWaveform = _data && _data->isValid();
    const Rect wave = waveformRect();
    const overlay::Frame frame{ canvas, _sizes, _look.tokens, bounds, wave, layout::cursorRect(bounds, wave),
                                _host.scale(), _view.range(), _duration };
    const int lanes = laneCount(_settings.style, _settings.mono, _settings.split, _data);
    if (!_designActive) overlay::drawGuides(frame, _settings.style, lanes, hasWaveform);

    if (hasWaveform) {
        const Size pixels = _host.pixels({ wave.w, wave.h });
        const auto whole = [](double v) { return static_cast<std::size_t>(std::max<std::int64_t>(0, std::llround(v))); };
        if (!_designActive) {
            _picture.draw(canvas, { _data, usableDetail(), wave, whole(pixels.w), whole(pixels.h), frame.scale, frame.zoom,
                                    _view.following() && _view.settled(_host.now()), _host.resizing() }, _look);
        } else if (_pointer) {
            _picture.gather(*_data, whole(pixels.w), wave.w);
        }
        _phrases.draw(frame, *_log);        // under the played part's dimming and the cursor
    } else {
        overlay::drawPlaceholder(frame, *_text, _analyzing || (_designActive && _designWaiting));
    }
    if (hasWaveform && _designActive && _designWaiting) overlay::drawPlaceholder(frame, *_text, true);

    if (ruler > 0.0) overlay::drawRuler(frame, ruler);
    if (wave.right() < bounds.right()) {
        overlay::drawLevelScale(frame, _settings.style, lanes, _settings.split && _data && _data->channelCount == 2);
    }

    if (!_designActive && playedShown()) drawPlayed(frame);
    if (hasWaveform && _duration > 0.0 && _mixer->loop().active()) overlay::drawLoop(frame, _mixer->shownLoop());
    if (hasWaveform && _settings.clipMarkers) overlay::drawClipMarkers(frame, *_data, _settings.clipMarkerOpacity, _painter);
    drawCursor(frame);
    if (hasWaveform) drawOverlays(frame);
}

CursorEffectModel::Frame SeekbarScene::effectFrame(const overlay::Frame &frame) {
    const Rect &rect = frame.cursor;
    CursorEffectModel::Frame f;
    f.effect = _settings.cursorEffect;
    f.dimming = _settings.playedDimming;
    f.width = rect.w;
    f.height = rect.h;
    f.across = frame.zoom.acrossOf(std::clamp(_position, 0.0, 1.0));
    f.position = _position;
    f.duration = _duration;
    f.zoom = frame.zoom;
    f.scale = frame.scale;
    // Over glass there is no background to dim with
    const double grey = _host.dark() ? 0.0 : 1.0;
    f.background = seeThrough() ? Colour{ { grey, grey, grey, 1.0 } } : themeColour({ _colours.background });
    f.wave = themeColour({ _colours.wave });
    f.tokens = _look.tokens;
    f.now = f.time = _host.now();
    f.sync = _settings.bpmSync;
    f.tagBpm = _tagBpm;
    if (f.sync && _grid && _grid->summary.bpm > 0.0) {
        const GridAt grid = _trustedGrid->at(_position * _duration, _settings.phraseFollowGrid);
        if (grid.bpm > 0.0) {
            f.beatsPerMinute = grid.bpm;
            // While playing on the beat: a sine at the beat rate peaks on
            // every beat of the grid
            if (_playing && _duration > 0.0) f.time = beatSyncedTime(_position * _duration, grid.anchorSeconds, grid.bpm);
        }
    }
    f.data = _data;
    f.picture = &_picture;
    f.style = _settings.style;
    f.split = _settings.split;
    f.lanes = laneCount(_settings.style, _settings.mono, _settings.split, _data);
    f.waveY = frame.wave.y - rect.y;
    f.waveHeight = frame.wave.h;
    return f;
}

// Dims the played part with an overlay of the background the style draws on,
// its edge at the cursor shaped by the cursor effect
void SeekbarScene::drawPlayed(const overlay::Frame &frame) {
    // Only over the track: a centred view shows space beyond its ends
    const Rect &rect = frame.cursor;
    const double left = rect.x + rect.w * std::max(0.0, frame.zoom.acrossOf(0.0));
    const double right = rect.x + rect.w * std::min(1.0, frame.zoom.acrossOf(1.0));
    frame.canvas.pushClip(Shape::of({ left, rect.y, std::max(0.0, right - left), rect.h }));
    frame.canvas.pushOffset({ rect.x, rect.y });
    _effects.draw(effectFrame(frame));
    frame.canvas.pop();
    frame.canvas.pop();
}

void SeekbarScene::drawCursor(const overlay::Frame &frame) {
    _chipDrawn.reset();
    if (_duration <= 0.0 || (_position <= 0.0 && !_playing)) return;
    const std::optional<double> x = overlay::cursorX(frame, _position);
    if (!x) return;
    if (_designActive) {
        // The design draws the line
    } else if (playedShown() && CursorEffectModel::drawsCursor(_settings.cursorEffect)) {
        _effects.drawCursor(effectFrame(frame), frame.cursor, *x);
    } else {
        overlay::drawCursorLine(frame, *x);
    }
    if (!_settings.cursorTime) return;
    const std::string time = overlay::formatClock(_position * _duration);
    _chipDrawn = overlay::chipRect(_sizes, frame.cursor, time, *x);
    overlay::drawChip(frame, time, *x);
}

void SeekbarScene::drawOverlays(const overlay::Frame &frame) {
    const Rect &wave = frame.wave;
    if (snapLineShown(wave)) overlay::drawSnapLine(frame, nearestBeat(_mixer->beats(), secondsAt(_pointer->x)));    // under the bar
    const Bar shown = bar(wave);
    overlay::drawBar(frame, shown, { _pointer, _menuOpen, _mixer->loop().active(), _mixer->snap() }, _painter);
    const std::optional<Rect> button = zoomButton(wave);
    if (button) overlay::drawZoomButton(frame, *button, _pointer && button->contains(*_pointer));
    const int summary = summaryMode();
    if (summary == settings::SummaryAlways || (summary == settings::SummaryOnHover && _pointer)) {
        overlay::drawSummary(frame, _data->summary, _phrases.summary(), button ? button->x : badgeRowRight(wave, shown), _painter);
    }
    if (readoutOn() && _pointer && _picture.columns().count > 0 && _pointer->x < wave.right() && !overZoomButton() && !overBar()) {
        drawReadout(frame);
    }
}

void SeekbarScene::drawReadout(const overlay::Frame &frame) {
    const Rect &wave = frame.wave;
    overlay::Readout readout;
    readout.mouseX = std::clamp(_pointer->x, wave.x, wave.right() - 1.0 / frame.scale);
    readout.columns = &_picture.columns();
    readout.column = _picture.columnAt(readout.mouseX - wave.x, frame.scale);
    readout.position = _settings.readoutPosition;
    readout.overBadges = summaryMode() != settings::SummaryOff || frame.zoom.zoomed() || (attended() && hasTrack());
    readout.phrase = _phrases.lineAt(readout.mouseX);
    readout.phraseBeats = _phrases.beatsDrawn() != _phrases.beatsAsked() ? _phrases.beatsDrawn() : 0;
    overlay::drawReadout(frame, readout, _painter);
}

// MARK: - The pointer

void SeekbarScene::pointerEntered(Point at) {
    _pointer = at;
    _host.mouseAt(at);
    _mixer->updateLowLatency();
    _host.redraw();
}

// The bar shows on hover, its segments light under the mouse
void SeekbarScene::pointerMoved(Point at) {
    _pointer = at;
    _host.mouseAt(at);
    _host.redraw();
}

void SeekbarScene::forgetPointer() {
    _pointer.reset();
    _host.mouseAt(std::nullopt);
}

void SeekbarScene::pointerLeft() {
    forgetPointer();
    _mixer->updateLowLatency();
    _host.redraw();
}

void SeekbarScene::press(const PointerInput &input) {
    const Rect wave = waveformRect();
    _seeking = false;
    const Bar shown = bar(wave);
    for (const BarSegment &segment : shown.segments) {
        if (segment.rect.contains(input.at)) {
            perform(segment);
            return;
        }
    }
    // In the bar between its groups: nothing (no seek; Snap's line does not
    // show there either)
    if (shown.contains(input.at)) return;
    // Option-drag moves the loop, by whole beats
    if ((input.modifiers & ModAlt) && input.at.x < wave.right() && _mixer->beginLoopDrag(secondsAt(input.at.x))) {
        _host.setGrabbing(true);
        return;
    }
    if (const std::optional<Rect> button = zoomButton(wave); button && button->contains(input.at)) {
        _view.reset();
        // Following goes off with the zoom
        if (_settings.zoomFollow != settings::FollowNone) store(settings::kKeyZoomFollow, settings::FollowNone);
        _host.redraw();
        return;
    }
    // Not on the level scale: clamped, a click there would seek to the end
    // and skip to the next track
    _seeking = input.at.x < wave.right();
    _mixer->beginClick();
    if (_seeking) seekTo(input.at.x);
}

void SeekbarScene::drag(Point at) {
    if (_pointer) _pointer->x = at.x;
    _host.mouseAt(_host.bounds().contains(at) ? std::optional(at) : std::nullopt);
    if (_mixer->loopDragging()) {
        _mixer->dragLoop(secondsAt(at.x));
        _host.redraw();
        return;
    }
    if (!_seeking) return;
    _mixer->setDragging(true);
    seekTo(at.x);
    _mixer->setDragging(false);
    _host.redraw();     // Snap's line follows the mouse
}

void SeekbarScene::release() {
    _seeking = false;
    if (!_mixer->loopDragging()) return;
    _host.setGrabbing(false);
    _mixer->endLoopDrag();
    _host.redraw();
}

// The track time under x in the waveform
double SeekbarScene::secondsAt(double x) {
    const Rect wave = waveformRect();
    return std::clamp(_view.range().positionAt((x - wave.x) / std::max(1.0, wave.w)), 0.0, 1.0) * _duration;
}

void SeekbarScene::seekTo(double x) {
    if (_duration <= 0.0) return;
    const Rect wave = waveformRect();
    const double across = std::clamp((x - wave.x) / std::max(1.0, wave.w), 0.0, 1.0);
    // Nothing for a drag that stays at the beat it went to
    const auto click = _mixer->clickAt(_view.range().positionAt(across) * _duration);
    if (!click) return;
    // Following at a spot: the cursor stays where it was clicked (not at the
    // beat Snap took the click to); with the DSP once the jump shows, inside
    // its audio without a seek
    if (_mixer->throughDeck()) {
        _view.holdSpot(across, _host.now());
        _host.willSeek(click->seconds);
        _mixer->play(*click);
        return;
    }
    if (_view.following()) _view.setSpot(across);
    _host.willSeek(click->seconds);
    _host.seek(click->seconds);
}

bool SeekbarScene::step(double seconds) {
    if (!(_duration > 0.0)) return false;
    _host.seek(nudgedPosition(_position, _duration, seconds) * _duration);
    return true;
}

// MARK: - The bar

void SeekbarScene::perform(const BarSegment &segment) {
    // With a jump while looping: moves the whole loop
    const bool alt = _host.altHeld();
    const std::shared_ptr<bool> alive = _alive;
    switch (segment.control) {
        case BarControl::Cog:
            openMenu(overlay::controlsMenu(_settings.controlsMode, _haveBeatGrids, _settings.zoomFollow, _settings.zoomEnabled), segment,
                     [this](int id) {
                         // The controller fetches the beat grid for the mixer
                         if (id >= overlay::kFollowItems) store(settings::kKeyZoomFollow, id - overlay::kFollowItems);
                         else store(settings::kKeyControlsMode, id);
                     });
            break;
        case BarControl::SizeMenu:
            openMenu(overlay::sizeMenu(_mixer->beatSize()), segment, [this](int beats) {
                _mixer->chooseSize(beats);
                _host.redraw();
            });
            break;
        case BarControl::Back32: _mixer->jump(-32, alt); break;
        case BarControl::Back16: _mixer->jump(-16, alt); break;
        case BarControl::BackSize: _mixer->jump(-_mixer->beatSize(), alt); break;
        case BarControl::ForwardSize: _mixer->jump(_mixer->beatSize(), alt); break;
        case BarControl::Forward16: _mixer->jump(16, alt); break;
        case BarControl::Forward32: _mixer->jump(32, alt); break;
        case BarControl::Loop: _mixer->toggleLoop(); break;
        case BarControl::Snap: _mixer->toggleSnap(); break;
        case BarControl::None: break;
    }
    if (*alive) _host.redraw();
}

void SeekbarScene::openMenu(const std::vector<MenuItem> &items, const BarSegment &segment, std::function<void(int)> chosen) {
    const std::shared_ptr<bool> alive = _alive;
    _menuOpen = true;
    _host.showMenu(items, { segment.rect.x, segment.rect.bottom() }, [alive, chosen = std::move(chosen)](int id) {
        if (*alive) chosen(id);
    });
    if (!*alive) return;
    _menuOpen = false;
    _host.redraw();
}

void SeekbarScene::store(const char *key, int value) {
    _store->setInt(key, value);
    _host.settingsChanged();
}

// MARK: - Zoom

bool SeekbarScene::canZoom() const { return _settings.zoomEnabled && !_designActive && hasTrack(); }

// About the pointer, within the zoom the track's analysis supports: its
// blocks, or the fine detail's when there is one
void SeekbarScene::zoomBy(double factor, Point at) {
    const Rect wave = waveformRect();
    const WaveformDetail *detail = usableDetail();
    const std::size_t blocks = detail ? detail->blockCount() : _data->blockCount();
    _view.zoomBy(factor, (at.x - wave.x) / std::max(1.0, wave.w), _position, maxZoomFor(blocks, wave.w), wavePixels(), _host.now(),
                 _mixer->shownOutput());
    _host.redraw();
}

// Vertical scroll zooms: away from the user zooms in, and momentum doesn't
// keep zooming. Horizontal scroll pans while zoomed in, the waveform
// following the fingers.
bool SeekbarScene::wheel(const WheelInput &input, Point at) {
    // The shell's bar: the wheel is the host's (a slim seekbar zooms by accident)
    if (_presentation.wheel == Wheel::Ignore || !canZoom()) return false;
    if (std::fabs(input.dx) > std::fabs(input.dy)) {
        if (!_view.range().zoomed()) return false;
        const double points = input.precise ? input.dx : input.dx * ViewFollow::kPanPointsPerLine;
        if (_view.panBy(-points / std::max(1.0, waveformRect().w), _position)) _host.redraw();
        return true;
    }
    if (input.dy != 0.0 && !input.momentum) zoomBy(ViewFollow::wheelFactor(input.dy, input.precise), at);
    return true;
}

bool SeekbarScene::magnify(double amount, Point at) {
    if (!canZoom()) return false;
    zoomBy(std::exp(amount), at);
    return true;
}

JL_COMPONENT_END
