//
//  PanelControllerStyles.cpp
//
//  The settings a panel draws by, the style of the kind of playlist it shows, and the Display Style menu with its preview.
//

#include "PanelControllerSides.h"

#include "simplaylist/OpenPathMarks.h"
#include "simplaylist/SettingsReader.h"
#include "simplaylist/WelcomeSheetPolicy.h"

JL_COMPONENT_BEGIN(simplaylist)

// MARK: - The settings

SimPlaylistSettings PanelController::read() const {
    return readSettings(store(), m_parts->grouping ? m_parts->grouping() : GroupingPatterns{},
                        [](int64_t size) { return (double)ui::rowHeight(static_cast<ui::SizeVariant>(size)); });
}

KindRoleBind PanelController::kindRole() const {
    if (!m_target.role) return KindRoleBind::None;
    return m_target.panelRole == PanelRole::Browser ? KindRoleBind::Browser : KindRoleBind::NowPlaying;
}

// Before the first open it's the playlist that the open will show.
std::optional<PlaylistRef> PanelController::kindShown() const {
    if (m_target.role) return std::nullopt;
    if (const std::optional<PlaylistRef> &current = m_session->current()) return current;
    return m_session->counts().opens == 0 ? m_session->target() : std::nullopt;
}

KindPin PanelController::kindPinFor(const std::optional<PlaylistRef> &shown) const {
    if (m_parts->kinds) return m_parts->kinds->resolve(kindRole(), shown, m_params.style);
    return resolveKindPin(m_params.style, PlaylistKind::Main, [](PlaylistKind) { return kKindStyleSameAsPlaylists; });
}

// The stored settings with the style that this playlist's kind has.
SimPlaylistSettings PanelController::storedSettings() {
    m_kind = kindPinFor(kindShown());
    return withLayoutStyle(read(), m_kind.style);
}

void PanelController::settingsChanged() {
    if (!open()) return;
    m_columns->showStoredGroupWidth();
    [[maybe_unused]] const unsigned classes = foldStored();
    SPL_MARK(settings_applied, (int32_t)classes);
}

unsigned PanelController::foldStored() {
    const SimPlaylistSettings stored = storedSettings();
    endLookIfPinnedAway();
    const SimPlaylistSettings next = withLayoutStyle(m_preview.overlay(stored), m_params.style);
    const unsigned classes = diffSettings(m_settings, next);
    if (classes != 0) applySettings(next, classes);
    loadRowsIfShown();
    return classes;
}

// The Rows style's columns, read once it's the style. A preview only looks: it repairs nothing.
void PanelController::loadRowsIfShown() {
    if (m_settings.displayStyle == kDisplayStyleRows) m_columns->loadRows(m_preview.active() && !m_preview.committed());
}

void PanelController::applySettings(const SimPlaylistSettings &next, unsigned classes) {
    std::optional<ScrollAnchor> anchor = m_session->beginSettingsChange();
    const bool switched = anchor && isStyleSwitch(m_settings, next);
    const bool keepsPin = switched && !(classes & kGrouping);
    if (switched) {
        const StylePin fresh = pinOfCapture(*anchor, offsetAfter(*anchor), m_settings.displayStyle, headerTopFor(m_settings));
        const StylePin pin = keepsPin ? m_switchPin.pinFor(mark(), fresh) : fresh;
        anchor = pinnedAnchor(pin, next.displayStyle, headerTopFor(next));
    }
    applySettings(next, classes, anchor);
    if (keepsPin) {
        m_switchPin.landed(mark());
    } else {
        m_switchPin.drop();
    }
}

void PanelController::applySettings(const SimPlaylistSettings &next, unsigned classes, const std::optional<ScrollAnchor> &anchor) {
    const SimPlaylistSettings previous = m_settings;
    const bool styleChanged = next.displayStyle != previous.displayStyle;
    const bool barChanged = next.headerBarSize != previous.headerBarSize;
    m_settings = next;
    loadRowsIfShown();
    const bool headerWasShown = headerShownFor(previous), headerShown = headerShownFor(m_settings);
    if (styleChanged) {
        m_columns->setGroupHidden(!styleShowsGroupColumn(m_settings.displayStyle));
        placeParts();
        takeListSize();
    }
    takeSettings(m_settings);
    if (classes & kAppearance) {
        if (barChanged) {
            const double height = m_laid.h;
            metrics();
            placeParts();
            takeListSize();
            if (m_laid.h != height) reload();
        }
        if (previous.showGroupDuration != m_settings.showGroupDuration) m_side.pushDurations(m_session->raw());
        forgetTexts();
        updateHeader();
        m_view->lookChanged();
        m_view->redraw(PanelPart::Header);
        if (hasBand()) m_view->redraw(PanelPart::Band);
    }
    m_session->endSettingsChange(anchor, classes, (barChanged && (headerShown || hasBand())) || headerWasShown != headerShown);
}

// What the rows are drawn with: the settings as the style has them.
void PanelController::takeSettings(const SimPlaylistSettings &next) {
    const SimPlaylistSettings before = std::exchange(m_styled, styledViewSettings(next));
    const DisplayStyle was = acceptedDisplayStyle(before.displayStyle), now = acceptedDisplayStyle(m_styled.displayStyle);
    const RowMetrics rows = rowMetrics(m_styled);
    m_rows.rowHeight = rows.rowHeight;
    m_rows.setAlbumInset(rows.albumInset);
    m_rows.headerHeight = rows.headerHeight;
    m_rows.setHeaderDisplayStyle(rows.headerStyle);
    metrics();
    if (was != now || before.displaySize != m_styled.displaySize || before.rowHeight != m_styled.rowHeight) {
        endLinks();
        endTagEdit(false);
        placeNotes();
    }
    if (was != now) {
        forgetTexts();
        if (now != kDisplayStyleGrid) m_grid.dropWidthAnchor();
    }
    if (before.glass != m_styled.glass) m_view->lookChanged();
    redraw();
}

std::optional<double> PanelController::offsetAfter(const ScrollAnchor &anchor) { return offsetOf(anchor.index + 1); }

ViewportMark PanelController::mark() const { return {m_offset.y, m_laid.w, m_laid.h, m_documentSize.h, m_generation}; }

// MARK: - The style of a kind

// A playlist is about to be shown: in the style of its kind from its first rows on.
void PanelController::adoptStyle(const std::optional<PlaylistRef> &ref) {
    if (m_parts->kinds) m_parts->kinds->refresh();
    const KindPin before = std::exchange(m_kind, kindPinFor(m_target.role ? std::nullopt : ref));
    if (m_kind.style == before.style) return;
    const bool endedLook = endLookIfPinnedAway();
    const SimPlaylistSettings stored = withLayoutStyle(read(), m_kind.style);
    const SimPlaylistSettings folded = withLayoutStyle(m_preview.overlay(stored), m_params.style);
    const std::optional<SimPlaylistSettings> next = adoptedSettings(m_settings, folded, endedLook);
    if (m_parts->styleAsked) m_parts->styleAsked(next.has_value());
    if (!next) {
        loadRowsIfShown();
        return;
    }
    const bool styleChanged = next->displayStyle != m_settings.displayStyle;
    m_settings = *next;
    loadRowsIfShown();
    if (styleChanged) {
        m_columns->setGroupHidden(!styleShowsGroupColumn(m_settings.displayStyle), true);
        placeParts();
        takeListSize();
    }
    takeSettings(m_settings);
}

// The Browser's list has turned from a search into a radio, or back.
void PanelController::refreshBrowserKind() {
    if (m_kind.kind != PlaylistKind::Search && m_kind.kind != PlaylistKind::Radio) return;
    if (!m_session->current() || !m_parts->browsing || !m_parts->browsing->browsingOn()) return;
    if (!browserKindTurns(m_kind.kind, m_parts->browsing->browserHoldsRadio())) return;
    const KindPin pin = kindPinFor(kindShown());
    if (pin.style != m_kind.style) {
        foldStored();
    } else {
        m_kind = pin;
    }
}

void PanelController::browsingChanged() {
    if (!open()) return;
    m_side.readEcho();
    offerLinks();
    if (m_parts->kinds) m_parts->kinds->refresh();
    const KindPin pin = kindPinFor(kindShown());
    if (pin.style == m_kind.style) {
        m_kind = pin;
    } else {
        foldStored();
    }
    if (m_target.role && !closing()) {
        roleTargetChanged();
        scheduleRoleEnsure();
    }
}

// MARK: - The Display Style menu

std::vector<MenuItem> PanelController::styleItems() {
    StyleMenuFacts facts;
    facts.settings = storedSettings();
    facts.layoutStyle = m_params.style;
    const char *title = !m_params.style && menuSetsKindStyle(m_kind) ? kindTitle(m_kind.kind) : nullptr;
    if (title) {
        facts.kindTitle = title;
        facts.kindFollowsPlaylists = menuFollowsPlaylists(m_kind);
    }
    return styleMenu(facts);
}

bool PanelController::styleChosen(int id) {
    if (id == kAlbumColorsId) {
        m_styleMenu->albumColorsTaken();
        toggleAlbumColors();
        return true;
    }
    const std::optional<std::int64_t> choice = styleChoiceOf(id);
    if (!choice) return false;
    SPL_MARK(style_menu, spl_probe::style_menu_action, (int32_t)*choice);
    m_styleMenu->choiceTaken();
    commitStyle(*choice);
    return true;
}

void PanelController::toggleAlbumColors() {
    storeAlbumColors(store(), !read().albumColors);
    tellSettings();
}

void PanelController::tellSettings() { m_parts->notices->post({.kind = Notice::Kind::Settings, .from = this}); }

void PanelController::commitStyle(std::int64_t choice) {
    if (choice < 0 || choice > kStyleChoiceSameAsPlaylists) return;
    const SimPlaylistSettings stored = storedSettings();
    const std::vector<DisplayStyleKeyWrite> writes = panelChoiceKeyWrites(choice, m_params.style, m_kind.kind);
    if (writes.empty()) return;
    const std::optional<StylePreviewStep> step =
        m_preview.commit(stored, choice, [this](const SimPlaylistSettings &s) { return headerTopFor(s); },
                         choice == kStyleChoiceSameAsPlaylists ? std::optional(readDisplayStyle(store())) : std::nullopt);
    if (step) applyStep(*step, StylePreviewKind::Commit, choice);
    for (const DisplayStyleKeyWrite &write : writes) storeDisplayStyleKeyWrite(store(), write);
    tellSettings();
    if (!step) return;
    m_switchPin.holdCommitted(m_preview.pin(), mark(), previewInSamePlaylist());
    m_preview.end();
    m_columns->releaseHolds();
}

void PanelController::beginPreview() {
    if (m_preview.active() || m_params.style) return;
    beginPreview(StylePreviewOwner::Menu);
}

void PanelController::beginPreview(StylePreviewOwner owner) {
    m_preview.begin(previewPin(), owner);
    m_columns->holdWidths();
    if (m_settings.displayStyle == kDisplayStyleList) m_columns->holdScroll();
}

void PanelController::preview(std::int64_t choice) {
    if (!m_preview.active() || m_preview.committed() || m_preview.owner() != StylePreviewOwner::Menu) return;
    applyStep(m_preview.preview(storedSettings(), choice, [this](const SimPlaylistSettings &s) { return headerTopFor(s); },
                                choice == kStyleChoiceSameAsPlaylists ? std::optional(readDisplayStyle(store())) : std::nullopt),
              StylePreviewKind::Choice, choice);
}

void PanelController::revertPreview() {
    SPL_MARK(style_menu, spl_probe::style_menu_revert);
    revertPreview(StylePreviewOwner::Menu);
}

void PanelController::revertPreview(StylePreviewOwner owner) {
    const std::optional<StylePreviewStep> step =
        m_preview.revert(storedSettings(), [this](const SimPlaylistSettings &s) { return headerTopFor(s); }, owner);
    if (!step) return;
    applyStep(*step, StylePreviewKind::Revert);
    m_columns->releaseHolds();
    loadRowsIfShown();
    if (m_pinHeldAtPreview) m_switchPin.keepThroughRevert(m_previewMark, mark(), previewInSamePlaylist());
    m_pinHeldAtPreview = false;
}

void PanelController::endPreview() {
    if (m_preview.active() && m_preview.owner() != StylePreviewOwner::Menu) {
        SPL_MARK(style_menu, spl_probe::style_menu_end, 0);
        return;
    }
    const bool reverting = m_preview.active() && !m_preview.committed();
    if (reverting) revertPreview(StylePreviewOwner::Menu);
    m_preview.end();
    m_columns->releaseHolds();
    SPL_MARK(style_menu, spl_probe::style_menu_end, reverting ? 1 : 0);
}

void PanelController::applyStep(const StylePreviewStep &step, [[maybe_unused]] StylePreviewKind kind, [[maybe_unused]] std::int64_t choice) {
    const unsigned classes = diffSettings(m_settings, step.settings);
    if (classes == 0) {
        SPL_MARK(style_preview, 0, (int32_t)choice, (int32_t)kind);
        return;
    }
    const std::optional<ScrollAnchor> anchor = previewInSamePlaylist() ? std::optional(step.anchor) : std::nullopt;
    applySettings(step.settings, classes, anchor);
    if (m_columns->restoreWidths() && anchor) apply(*anchor);
    if (step.settings.displayStyle == kDisplayStyleList) m_columns->restoreScroll();
    m_view->drawNow();
    SPL_MARK(style_preview, (int32_t)classes, (int32_t)choice, (int32_t)kind);
}

// MARK: - The welcome sheet's look

void PanelController::previewLook(const PreviewLook &look) {
    if (!open()) return;
    const PanelScene scene = m_view->scene();
    const bool ours = m_preview.active() && m_preview.owner() == StylePreviewOwner::Welcome;
    WelcomePreviewPanel panel;
    panel.previewing = ours;
    panel.otherPreview = m_preview.active() && !ours;
    panel.layoutStyle = welcomeLeavesPanel(m_params.style.has_value(), m_kind);
    panel.visible = !scene.hidden && scene.windowShown && !scene.windowMinimised;
    switch (welcomePreviewStep(panel)) {
        case WelcomePreviewStep::None: return;
        case WelcomePreviewStep::Begin:
            if (look == PreviewLook{}) return;
            beginPreview(StylePreviewOwner::Welcome);
            break;
        case WelcomePreviewStep::Show:
            if (m_preview.look() && *m_preview.look() == look) return;
            followLook();
            break;
    }
    applyStep(m_preview.previewLook(storedSettings(), look, [this](const SimPlaylistSettings &s) { return headerTopFor(s); }), StylePreviewKind::Look);
    m_preview.landed(mark(), [this](size_t index) { return offsetOf(index); });
    m_columns->noteStepLanded();
}

void PanelController::endLook(bool keep) {
    if (!open() || !m_preview.active() || m_preview.owner() != StylePreviewOwner::Welcome) return;
    followLook();
    if (!keep) {
        revertPreview(StylePreviewOwner::Welcome);
        return;
    }
    const std::optional<StylePreviewStep> step =
        m_preview.keep(storedSettings(), [this](const SimPlaylistSettings &s) { return headerTopFor(s); });
    if (step) applyStep(*step, StylePreviewKind::Commit);
    m_switchPin.holdCommitted(m_preview.pin(), mark(), previewInSamePlaylist());
    m_pinHeldAtPreview = false;
    m_preview.end(StylePreviewOwner::Welcome);
    m_columns->releaseHolds();
    loadRowsIfShown();
}

// The panels stay in use while the sheet is up: what was scrolled, switched or resized since the last step is kept.
void PanelController::followLook() {
    if (!m_preview.pinHolds(mark(), previewInSamePlaylist(), [this](size_t index) { return offsetOf(index); })) {
        m_preview.repin(previewPin());
    }
    m_columns->holdAgainIfMoved(m_settings.displayStyle == kDisplayStyleList);
}

// The look is that of ordinary playlists: it goes, with no step of its own, from one whose kind has another style.
bool PanelController::endLookIfPinnedAway() {
    const bool welcome = m_preview.active() && m_preview.owner() == StylePreviewOwner::Welcome;
    if (!welcomeLookEnds(m_kind, welcome)) return false;
    m_pinHeldAtPreview = false;
    m_preview.end(StylePreviewOwner::Welcome);
    m_columns->releaseHolds();
    return true;
}

// MARK: - What a preview keeps in place

// The track under the mouse, a selected one in view, or else the top.
StylePin PanelController::previewPin() {
    m_previewMark = mark();
    m_pinHeldAtPreview = m_switchPin.holds(m_previewMark);
    m_previewPlaylist = m_shownRef;

    const double headerTop = headerTopFor(m_settings);
    std::optional<ScrollAnchor> item;
    if (m_pinFrom == PinFrom::Track && m_pinTrack >= 0) {
        if (const std::optional<double> offset = offsetOf((size_t)m_pinTrack)) item = ScrollAnchor{(size_t)m_pinTrack, *offset};
    } else if (m_pinFrom == PinFrom::Selection) {
        item = selectedInView();
    }
    if (item) return pinOfItem(*item, m_settings.displayStyle, headerTop);
    if (const std::optional<ScrollAnchor> top = capture()) {
        return m_switchPin.heldOr(m_previewMark, pinOfCapture(*top, offsetAfter(*top), m_settings.displayStyle, headerTop));
    }
    return pinOfItem({}, m_settings.displayStyle, headerTop);
}

std::optional<ScrollAnchor> PanelController::selectedInView() {
    const IndexSet &selected = m_selection.selected();
    const std::optional<ScrollAnchor> top = capture();
    if (selected.empty() || !top) return std::nullopt;
    const int64_t at = (int64_t)top->index;
    for (const std::optional<int64_t> candidate : {selected.before(at), selected.contains(at) ? std::optional(at) : selected.after(at)}) {
        if (!candidate) continue;
        const int64_t row = m_rows.rowForPlaylistIndex(*candidate);
        if (row < 0 || intersection(rowBox(row), visibleRect()).empty()) continue;
        if (const std::optional<double> offset = offsetOf((size_t)*candidate)) return ScrollAnchor{(size_t)*candidate, *offset};
    }
    return std::nullopt;
}

void PanelController::pinAt(Point at) {
    const int64_t row = rowAt(at);
    int64_t index = row >= 0 ? m_rows.playlistIndexForRow(row) : -1;
    if (index < 0 && row >= 0) {
        const int64_t group = m_rows.groupIndexForRow(row);
        const auto &starts = m_rows.groupStarts();
        if (group >= 0 && group < (int64_t)starts.size()) index = (int64_t)starts[(size_t)group];
    }
    m_pinFrom = index >= 0 ? PinFrom::Track : PinFrom::Selection;
    m_pinTrack = index;
}

JL_COMPONENT_END
