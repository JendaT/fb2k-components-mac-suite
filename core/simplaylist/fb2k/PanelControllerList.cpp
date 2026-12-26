//
//  PanelControllerList.cpp
//
//  The rows: where they are, what is painted of them, and the mouse, the wheel and the keys over them.
//

#include "PanelControllerSides.h"

#include "SDKGuard.h"
#include "common/Text.h"
#include "simplaylist/ConfigKeys.h"
#include "simplaylist/ConfigValues.h"
#include "simplaylist/GridPaintRules.h"
#include "simplaylist/IconGlyphs.h"
#include "simplaylist/OpenPathMarks.h"
#include "simplaylist/RowsViewModel.h"
#include "simplaylist/SearchKeys.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

bool draggedFrom(Point from, Point to) { return isDragDistance({to.x - from.x, to.y - from.y}); }

IndexRange rangeOf(const GridGroupRange &groups) { return {(size_t)groups.begin, (size_t)groups.end}; }

// Whether what is started here leaves the playback queue as it is.
bool keepsQueue(SettingsStore &store) {
    using namespace simplaylist_config;
    return readBool(store, kDoubleClickPreservesQueue, kDefaultDoubleClickPreservesQueue);
}

}  // namespace

// MARK: - Where things are

const GridLayout *PanelController::grid() const { return style() == kDisplayStyleGrid ? &m_grid.layout(*m_gridHost) : nullptr; }

Rect PanelController::visibleRect() const { return {m_offset.x, m_offset.y, m_laid.w, m_laid.h}; }

const columns::Columns &PanelController::shownColumns() const { return style() == kDisplayStyleRows ? m_rowsColumns : m_drawn; }

ListMetrics PanelController::listMetrics() const {
    ListMetrics metrics;
    metrics.groupWidth = m_groupWidth;
    metrics.gutter = m_gutter;
    metrics.view = m_documentSize;
    metrics.scale = m_view->scale();
    metrics.artSide = configuredArtSide(style(), m_rows.headerDisplayStyle(), m_styled.albumArtSize, m_styled.rowHeight,
                                        m_styled.displaySize, m_styled.gridTileSize);
    metrics.spacingRows = rowMetrics(m_styled).spacingRows;
    metrics.albumColors = m_styled.albumColors;
    return metrics;
}

Size PanelController::contentSize() const {
    if (const GridLayout *tiles = grid()) return {0, tiles->totalHeight()};
    if (style() == kDisplayStyleRows) return {0, m_rows.totalContentHeight()};
    std::vector<double> widths;
    for (const columns::ColumnPtr &column : m_drawn) widths.push_back(column->width);
    return ListGeometry(m_rows, listMetrics()).contentSize(widths);
}

// The document is never smaller than what is seen of it, so that an empty playlist takes a drop anywhere.
void PanelController::document(Point offset) {
    const Size content = contentSize();
    const Size size{std::max(content.w, m_laid.w), std::max(content.h, m_laid.h)};
    offset.x = std::clamp(offset.x, 0.0, std::max(0.0, size.w - m_laid.w));
    offset.y = clampedTop(offset.y, size.h, m_laid.h);
    const bool resized = size != m_documentSize, moved = offset != m_offset;
    if (resized || moved) {
        m_documentSize = size;
        m_offset = offset;
        m_view->setDocument(size, offset);
        if (resized) redraw();
        if (moved) viewportMoved();
    }
    placeTagField();
}

void PanelController::viewportMoved() {
    updateHeader();
    markCoversOutside();
    if (m_linksOffered) m_links.viewportMoved(*m_list, m_edit);
    recheckCornerCursor();
    m_parts->activity->note(m_parts->buildClock());
}

void PanelController::scrolled(Point offset) {
    if (!open() || offset == m_offset) return;
    m_offset = offset;
    viewportMoved();
}

void PanelController::scrollHeldChanged(bool held) {
    if (open() && !held && !m_stopped) m_session->liveScrollEnded();
}

void PanelController::reveal(const Rect &item) {
    if (const std::optional<double> top = nearestTop(item, visibleRect())) scrollTo(*top);
}

void PanelController::revealInMiddle(const Rect &item) {
    if (const std::optional<double> top = revealingTop(item, visibleRect())) scrollTo(*top);
}

int64_t PanelController::rowAt(Point at) const {
    if (const GridLayout *tiles = grid()) {
        const GridHit hit = tiles->hitTest(at.x, at.y);
        const bool item = hit.kind == GridHit::Tile || hit.kind == GridHit::Track;
        return item ? m_rows.rowForPlaylistIndex(hit.index) : -1;
    }
    return m_rows.rowAtY(at.y);
}

Rect PanelController::rowBox(int64_t row) const {
    if (const GridLayout *tiles = grid()) {
        const int64_t index = m_rows.playlistIndexForRow(row);
        return index < 0 || index >= tiles->itemCount() ? Rect{} : jlRect(tiles->itemRectOfIndex(index));
    }
    return ListGeometry(m_rows, listMetrics()).rowBox(row);
}

// What a press or a menu there is about, a heading's first track too.
int64_t PanelController::indexAt(Point at) const {
    if (const GridLayout *tiles = grid()) return tiles->hitTest(at.x, at.y).index;
    return clickedIndex(*m_list, at);
}

// MARK: - The session's view of it

std::optional<ScrollAnchor> PanelController::capture() {
    if (m_rows.itemCount <= 0 || !(m_laid.h > 0)) return std::nullopt;
    if (style() != kDisplayStyleGrid) return ListGeometry(m_rows, listMetrics()).anchorAt(m_offset.y);
    const std::optional<GridAnchor> anchor = m_grid.anchor(*m_gridHost);
    if (!anchor || anchor->index < 0) return std::nullopt;
    return ScrollAnchor{(size_t)anchor->index, anchor->offset};
}

std::optional<double> PanelController::offsetOf(size_t index) {
    if ((int64_t)index >= m_rows.itemCount) return std::nullopt;
    if (const GridLayout *tiles = grid()) return m_offset.y - tiles->yOfIndex((int64_t)index);
    const int64_t row = m_rows.rowForPlaylistIndex((int64_t)index);
    if (row < 0) return std::nullopt;
    return m_offset.y - m_rows.yOffsetForRow(row);
}

void PanelController::apply(const ScrollAnchor &anchor) {
    const std::optional<double> now = offsetOf(anchor.index);
    if (!now) return;
    document();
    scrollTo(m_offset.y - *offsetOf(anchor.index) + anchor.offset);
    if (style() == kDisplayStyleGrid) m_grid.anchorApplied(*m_gridHost, (int64_t)anchor.index, anchor.offset);
}

void PanelController::center(size_t index) {
    const int64_t row = m_rows.rowForPlaylistIndex((int64_t)index);
    if (row < 0) return;
    document();
    scrollTo(centringTop(rowBox(row), m_laid.h));
}

double PanelController::rowHeight() {
    if (style() != kDisplayStyleGrid) return m_rows.rowHeight;
    return gridPointsPerTrack(m_gridHost->width(), m_gridHost->metrics(), m_laid.h, m_view->screenHeight());
}

// MARK: - What the playlist's side sets

void PanelController::setLayout(const DisplayLayout &layout, std::vector<ShownNote> notes) {
    m_rows.setLayout(layout);
    m_headings.assign(layout.groupHeaders.begin(), layout.groupHeaders.end());
    m_generation++;
    m_grid.rowsChanged(*m_gridHost);
    SPL_BEGIN(apply_cache);
    m_rows.rebuildPaddingCache();
    m_rows.rebuildSubgroupRowCache();
    m_notes = std::move(notes);
    placeNotes();
    SPL_END(apply_cache);
    m_dropRow = -1;
    SPL_BEGIN(frame);
    reload();
    SPL_END(frame);
}

void PanelController::setDurations(const std::optional<SharedList<double>> &seconds) {
    m_durations = seconds;
    redraw();
}

void PanelController::reload() {
    m_generation++;
    document();
    redraw();
    if (m_linksOffered) m_links.layoutReloaded(*m_list);
    recheckCornerCursor();
}

void PanelController::setSelection(const IndexSet &selection) {
    m_selection.replace(selection);
    selectionMayServe();
    redraw();
}

// What needs a selection can be done now, or no longer.
void PanelController::selectionMayServe() {
    const bool any = !m_selection.selected().empty();
    if (std::exchange(m_anySelected, any) != any) m_view->commandsChanged();
}

void PanelController::setFocus(int64_t track) {
    if (track < -1 || track >= m_rows.itemCount) return;
    m_selection.focus = track;
    redraw();
}

void PanelController::setPlaying(int64_t track) {
    m_playing = track;
    redraw();
}

void PanelController::setEcho(int64_t track) {
    if (std::exchange(m_echo, track) != track) redraw();
}

void PanelController::tracksMayHaveChanged() {
    const auto trackAt = [this](int64_t index) -> PressedTrackPtr { return m_commands->pressedTrackAt(index); };
    m_selection.keepPressIfTrackIsAt(trackAt);
    m_selection.keepAnchorIfTrackIsAt(trackAt);
    m_links.dropPressed(m_edit);
    m_links.tracksMayHaveChanged(*m_list, m_edit);
    if (m_edit.open() && (!m_tag || !tagIsAt(m_edit.place.index))) endTagEdit(false);
    m_grid.tracksMayHaveChanged(*m_gridHost);
}

void PanelController::setPlaylist(const std::optional<PlaylistRef> &ref) {
    if (std::exchange(m_shownRef, ref) == ref) return;
    m_selection.setAnchor(-1);
    m_grid.otherPlaylist();
    m_takesCopies.reset();   // a drag over it is over another playlist now
    m_view->commandsChanged();
}

void PanelController::rowsGroupsChanged() {
    if (m_decorations) m_decorations->groupsChanged();
}

void PanelController::rowsReplaced() {
    if (m_decorations) m_decorations->prepareAgain();
}

void PanelController::rowsMayHaveMoved() {
    forgetTexts();
    m_texts->queueChanged();
    if (m_decorations) m_decorations->rowsMayHaveMoved();
}

void PanelController::rowsEdited() {
    forgetTexts();
    m_texts->queueChanged();
    if (m_decorations) m_decorations->editFinished();
}

void PanelController::rowsLeft() {
    if (m_covers) m_covers->withdraw();
}

void PanelController::rowsAtPlace() {
    prepareCoversIfOpen();
    redraw();
}

void PanelController::rowsTagged(const TrackList &tracks, const std::vector<IndexRange> &positions, bool byTrack) {
    if (m_decorations && byTrack) {
        m_decorators->tagsChanged(handlesAt(tracks, positions));
        m_decorations->prepareAgain();
    }
    forgetTexts();
    redraw();
}

// MARK: - Texts

void PanelController::forgetTexts() {
    m_textCache.clear();
    m_links.textsChanged(*m_list);
}

PanelController::Texts PanelController::textsOf(int64_t index) const {
    if (const Texts *known = m_textCache.get(index)) return *known;
    const std::optional<size_t> playlist = textPlaylist();
    if (!playlist || index < 0 || index >= m_rows.itemCount) return nullptr;
    auto made = std::make_shared<std::vector<std::string>>();
    runGuarded("Row texts", [&] {
        const bool rows = style() == kDisplayStyleRows;
        std::optional<ColumnTexts::Texts> texts = rows ? m_texts->rows(*playlist, index, m_styled.queueStyle)
                                                       : m_texts->list(*playlist, index, m_styled.queueStyle);
        if (!texts) return;
        *made = std::move(*texts);
        if (rows) return;
        const columns::Columns &shown = m_drawn;
        for (size_t i = 0; i < made->size() && i < shown.size(); i++) {
            if (std::optional<std::string> display = shown[i]->displayValue((*made)[i])) (*made)[i] = std::move(*display);
        }
    });
    m_textCache.put(index, made);
    return made;
}

double PanelController::lineOf(const Font &font) const {
    const TextMetrics face = m_view->measurer().measure("Ag", font);
    return cellTextHeight(face);
}

PanelController::Source::Track &PanelController::Source::of(int64_t index) {
    const auto [found, fresh] = m_tracks.try_emplace(index);
    if (fresh) found->second.texts = c.textsOf(index);
    return found->second;
}

// Rows has the title and the artist before its columns.
std::string_view PanelController::Source::shown(int64_t index, int place) {
    const Texts &texts = of(index).texts;
    if (!texts) return {};
    const int at = !m_rows                                       ? place
                   : place == BrowserLinks::kTitleLinePlace      ? 0
                   : place == BrowserLinks::kArtistLinePlace     ? 1
                                                                 : 2 + place;
    return at >= 0 && (size_t)at < texts->size() ? std::string_view((*texts)[(size_t)at]) : std::string_view();
}

std::string_view PanelController::Source::glyph(int64_t index) const {
    const auto found = m_tracks.find(index);
    return found == m_tracks.end() ? std::string_view() : std::string_view(found->second.glyph);
}

RowDecorationLook PanelController::Source::decoration(int64_t index) {
    const RowDecorationData *known = c.m_decorationCache.row(index);
    if (!known) return {};
    const char *glyph = known->iconId != 0 ? iconGlyph(known->iconId) : nullptr;
    if (glyph) of(index).glyph = glyph;
    return {.tint = known->tintRGBA, .iconRgba = known->iconRGBA, .icon = glyph != nullptr, .struck = known->strikethrough};
}

Size PanelController::Source::headingSize(int64_t group, const std::optional<Size> &room) {
    TextMeasurer &measurer = c.m_view->measurer();
    Size size;
    std::string whole;
    Font font;
    for (const HeadingRun &run : c.heading(group, -1, room.has_value())) {
        const TextMetrics measured = measurer.measure(run.text, run.font);
        if (whole.empty()) font = run.font;
        whole += run.text;
        size.w += measured.width;
        size.h = std::max(size.h, measured.height);
    }
    if (!room || whole.empty() || size.w <= room->w) return size;
    const int lines = std::max(1, (int)(room->h / std::max(size.h, 1.0)));
    return {room->w, std::min(room->h, measurer.wrappedHeight(whole, font, room->w, lines))};
}

std::string PanelController::headingTitle(int64_t group) const {
    return group >= 0 && (size_t)group < m_headings.size() ? m_headings[(size_t)group] : std::string();
}

double PanelController::shownSeconds(int64_t group) const {
    if (!m_styled.showGroupDuration || !m_durations || group < 0 || (size_t)group >= m_durations->size()) return 0;
    return (*m_durations)[(size_t)group];
}

// The caption under a small cover may have room for one line alone. This is all of it.
std::string PanelController::artCaption(int64_t row) const {
    const int64_t group = m_rows.groupIndexForRow(row);
    if (group < 0 || (size_t)group >= m_headings.size() || !m_rows.isGroupDetected(group)) return {};
    return headingTitle(group) + headingCaption({}, shownSeconds(group));
}

std::vector<HeadingRun> PanelController::heading(std::int64_t group, std::int64_t subgroup, bool caption) const {
    if (subgroup >= 0) {
        if ((size_t)subgroup >= m_rows.subgroupHeaders.size()) return {};
        return {{m_rows.subgroupHeaders[(size_t)subgroup], smallFont(m_styled.displaySize, 500), kSupportingInk}};
    }
    if (group < 0 || (size_t)group >= m_headings.size()) return {};
    HeadingParts parts;
    const std::string &title = m_headings[(size_t)group];
    parts.title = title;
    parts.seconds = shownSeconds(group);
    parts.durationBelow = caption && style() == kDisplayStyleGrid;
    std::string glyph;
    if (const GroupDecorationData *decoration = m_decorations ? m_decorationCache.group(group) : nullptr) {
        parts.badge = decoration->badgeText;
        const char *icon = decoration->iconId != 0 ? iconGlyph(decoration->iconId) : nullptr;
        if (icon) glyph = icon;
        parts.badgeGlyph = glyph;
        parts.badgeRgba = decoration->badgeRGBA;
    }
    return headingRuns(parts, caption && !parts.durationBelow ? smallFont(m_styled.displaySize, 600) : albumFont(m_styled.displaySize));
}

// MARK: - Painting

PaintState PanelController::paintState() const {
    PaintState state;
    const PanelBackground background = panelBackground(m_settings.glass, m_params, m_view->reducesTransparency());
    state.style = style();
    state.metrics = listMetrics();
    state.displaySize = m_styled.displaySize;
    state.queueStyle = m_styled.queueStyle;
    state.gridTile = m_styled.gridTileSize;
    state.glass = !background.fill;
    state.glassFinish = background.glassFinish;
    state.shading = m_styled.nowPlayingShading;
    state.dimBrackets = m_styled.dimParentheses;
    state.diagnostics = m_styled.debugRendering;
    state.decorations = m_decorations != nullptr;
    state.playing = m_playing;
    state.echo = m_echo;
    if (!m_find.matches.empty()) {
        state.anyMatch = [this](IndexRange tracks) {
            return m_find.matches.intersects(IndexSet::Range{(int64_t)tracks.begin, (int64_t)tracks.end});
        };
    }
    state.currentMatch = m_find.current;
    state.focused = !m_focusRingHidden && m_view->listFocused();
    state.dragging = m_dragging;
    state.dropRow = m_dropRow;
    state.notes = m_rowNotes;
    state.notesOver = m_overNotes;
    state.visibleWidth = m_laid.w;
    if (const GridLayout *tiles = grid()) {
        state.caret = m_grid.caret();
        state.focusOnTile = tiles->groupCount() > 0 && m_grid.focusOnTile(*tiles, m_selection.focus);
    }
    return state;
}

RowPaintPlan PanelController::listPlan(const Rect &visible, const Rect &dirty) {
    if (!open()) return {};
    if (m_covers) prepareCovers();
    m_source = std::make_unique<Source>(*this, true);
    return rowPaintPlan(m_rows, grid(), m_selection, m_links, shownColumns(), paintState(), *m_source, visible, dirty);
}

std::string_view PanelController::rowText(std::int64_t track, int place) const { return m_source ? m_source->shown(track, place) : std::string_view(); }

std::string_view PanelController::rowGlyph(std::int64_t track) const { return m_source ? m_source->glyph(track) : std::string_view(); }

art::ArtPicturePtr PanelController::cover(std::int64_t track) const { return m_covers ? m_covers->shown(track).picture : nullptr; }
bool PanelController::coverComes(std::int64_t track) const { return m_covers && m_covers->shown(track).placeholder; }

PanelLook PanelController::look() const {
    return {panelBackground(m_settings.glass, m_params, open() && m_view->reducesTransparency()),
            static_cast<ui::AccentMode>(headerAccent(m_settings.accentMode, m_params)), headerSize()};
}

ToolTip PanelController::listToolTip(Point at) const {
    if (!open()) return {};
    const Point point = m_list->toDocument(at);
    if (const ShownNote *note = noteOverTrackAt(point)) return {noteToolTip(*note), papers().of(note->id)->box};
    const int64_t row = rowAt(point);
    if (row < 0) return {};
    Rect over = rowBox(row);
    std::string text;
    if (style() == kDisplayStyleList && m_rows.headerDisplayStyle() == 3 && point.x < m_groupWidth) {
        text = artCaption(row);
        over.w = m_groupWidth;
    } else if (const int64_t note = m_rows.noteIndexForRow(row); note >= 0 && (size_t)note < m_rowNotes.size()) {
        text = noteToolTip(m_rowNotes[(size_t)note]);
    } else if (const int64_t index = m_rows.playlistIndexForRow(row); m_decorations && index >= 0) {
        if (const RowDecorationData *known = m_decorationCache.row(index)) text = known->tooltip;
    }
    if (text.empty()) return {};
    return {std::move(text), over};
}

double PanelController::lineHeight() const { return m_rows.rowHeight; }

// MARK: - Covers

int PanelController::coverPixels() const { return ListGeometry(m_rows, listMetrics()).artPixels(); }

void PanelController::prepareCovers() {
    if (!m_covers) return;
    const Rect seen = visibleRect();
    if (const GridLayout *tiles = grid()) {
        if (const auto wanted = gridArtWanted(*tiles, seen, coverPixels(), m_styled.albumColors)) {
            m_covers->prepare(rangeOf(wanted->wanted), rangeOf(wanted->visible), m_rows.groupStarts(), m_generation);
        }
        return;
    }
    const std::optional<ArtWanted> wanted = style() == kDisplayStyleRows ? rowsModel(m_rows, paintState()).artWanted(seen)
                                                                         : ListGeometry(m_rows, listMetrics()).artWanted(seen);
    if (wanted) m_covers->prepare(wanted->groups, wanted->visible, m_rows.groupStarts(), m_generation);
}

bool PanelController::redrawCovers() {
    const Rect seen = visibleRect();
    const GridLayout *tiles = grid();
    const Rect area = tiles                          ? gridArtRedraw(*tiles, seen, m_view->scale())
                      : style() == kDisplayStyleRows ? rowsModel(m_rows, paintState()).artRedraw(seen)
                                                     : ListGeometry(m_rows, listMetrics()).artRedraw(seen);
    m_view->redraw(PanelPart::List, area);
    return !area.empty();
}

// The Mac may have drawn ahead of what is seen, with covers that weren't in yet.
void PanelController::markCoversOutside() {
    if (!m_covers) return;
    SPL_SCOPE(art_mark);
    const Rect seen = visibleRect();
    if (const GridLayout *tiles = grid()) {
        for (const Rect &area : gridArtOutside(*tiles, seen, m_documentSize, m_view->scale())) m_view->redraw(PanelPart::List, area);
        return;
    }
    const art::ArtColumnOutside outside = style() == kDisplayStyleRows ? rowsModel(m_rows, paintState()).artOutside(seen)
                                                                       : ListGeometry(m_rows, listMetrics()).artOutside(seen);
    for (int i = 0; i < outside.count; i++) {
        const auto &area = outside.rects[i];
        m_view->redraw(PanelPart::List, {area.x, area.y, area.width, area.height});
    }
}

// MARK: - Where the texts are

int64_t PanelController::ListSide::columnAt(Point at, int64_t index) const {
    Source source(c, false);
    const PaintState state = c.paintState();
    return TextPlaces(c.m_rows, c.shownColumns(), state, source).columnAt(at, index);
}

TextCellPlace PanelController::ListSide::textAt(const TextPlace &place) const {
    Source source(c, false);
    const PaintState state = c.paintState();
    return TextPlaces(c.m_rows, c.shownColumns(), state, source).textAt(place);
}

Rect PanelController::ListSide::headingBox(int64_t group) const {
    Source source(c, false);
    const PaintState state = c.paintState();
    return TextPlaces(c.m_rows, c.shownColumns(), state, source).headingBox(group);
}

std::vector<Rect> PanelController::ListSide::partsAt(const TextPlace &place, const std::string &value,
                                                     const std::vector<text::Match> &parts) const {
    Source source(c, false);
    const PaintState state = c.paintState();
    const PlacedText at = TextPlaces(c.m_rows, c.shownColumns(), state, source).placed(place);
    std::vector<Rect> boxes(parts.size());
    if (at.text.empty()) return boxes;
    const std::string mark = markText(at.mark), whole = mark + value;
    TextMeasurer &measurer = c.m_view->measurer();
    const double width = measurer.measure(whole, at.font).width;
    double left = at.cell.x;
    if (width < at.cell.w) left += at.align == Align::Right ? at.cell.w - width : at.align == Align::Centre ? (at.cell.w - width) / 2 : 0;
    for (size_t i = 0; i < parts.size(); i++) {
        const TextSpan span = measurer.span(whole, at.font, mark.size() + parts[i].at, mark.size() + parts[i].at + parts[i].length);
        boxes[i] = intersection({left + span.x, at.text.y, span.width, at.text.h}, at.cell);
    }
    return boxes;
}

// MARK: - The mouse

void PanelController::pushSelection() {
    selectionMayServe();
    m_selection.noteAnchorTrack(m_commands->pressedTrackAt(m_selection.anchor()));
    m_commands->pushSelection(m_selection.selected(), [panel = weak_from_this()] {
        const auto self = panel.lock();
        return self ? self->m_selection.focus : -1;
    });
}

void PanelController::selectAndShow(int64_t index) {
    if (index < 0 || index >= m_rows.itemCount) return;
    m_selection.select(index, false);
    const int64_t row = m_rows.rowForPlaylistIndex(index);
    if (row >= 0) revealInMiddle(rowBox(row));
    pushSelection();
    redraw();
}

void PanelController::pressed(PanelPart part, const PanelPointer &p) {
    if (!open() || p.secondary) return;
    if (part == PanelPart::Header) {
        m_header->press(p);
        return;
    }
    if (part == PanelPart::StatusPill) {
        if (m_pill.opensList(p.time, false)) openStatusList();
        return;
    }
    if (part != PanelPart::List) return;
    m_notePress.reset();
    leaveForInput();
    m_links.sawEvent(*m_list, m_edit, BrowserLinks::InputEvent::Press, p.modifiers);
    m_links.dropPressed(m_edit);
    PointerInput input = p;
    input.at = m_list->toDocument(p.at);
    m_pressed = p.at;
    if (style() == kDisplayStyleGrid && m_grid.press(*m_gridHost, input)) return;
    m_notePress = noteAt(input.at);
    if (m_notePress) {
        if (showsNotes()) m_noteHold.begin(papers(), *m_notePress, input.at, p.clicks);
        m_edit.dropPressed();
        m_selection.dropPress();
        m_pressed.reset();   // the selected tracks aren't under the mouse
        return;
    }
    m_edit.press(*m_list, input.at, p.modifiers, p.focuses);
    if (m_linksOffered) m_links.press(*m_list, p.at);
    m_dragging = false;
    ListInput::press(*m_list, input);
}

void PanelController::dragged(PanelPart part, const PanelPointer &p) {
    if (!open()) return;
    if (part == PanelPart::Header) m_header->drag(p);
    if (part == PanelPart::List && m_notePress) {
        dragCorner(m_list->toDocument(p.at));
        return;
    }
    if (part != PanelPart::List || m_dragging || !m_pressed) return;
    if (!draggedFrom(*m_pressed, p.at)) return;
    m_links.dragBegan(*m_list, m_edit);
    m_dragging = ListInput::dragBegins(*m_list);
    if (m_dragging) startDrag();
}

void PanelController::released(PanelPart part, const PanelPointer &p) {
    if (!open()) return;
    if (part == PanelPart::Header) m_header->release(p);
    if (part == PanelPart::List && m_notePress) {
        releaseNote(m_list->toDocument(p.at), p.clicks);
        return;
    }
    if (part != PanelPart::List || !m_pressed) return;
    const Point from = *std::exchange(m_pressed, std::nullopt);
    if (style() == kDisplayStyleGrid) m_grid.release(*m_gridHost, p.clicks, {p.at.x - from.x, p.at.y - from.y}, m_dragging);
    ListInput::release(*m_list, p.clicks);
    if (!open()) return;
    PointerInput input = p;
    input.at = m_list->toDocument(p.at);
    m_links.release(*m_list, m_edit, p.at, input, p.time);
}

void PanelController::pressCancelled(PanelPart part) {
    if (!open()) return;
    if (part == PanelPart::Header) m_header->cancel();
    if (part != PanelPart::List) return;
    m_pressed.reset();
    if (std::exchange(m_notePress, std::nullopt) && m_noteHold.onCorner()) refreshNotes();   // to the size it's kept with
    m_selection.dropPress();
    m_links.dropPressed(m_edit);
}

void PanelController::hovered(PanelPart part, std::optional<Point> at) {
    if (!open()) return;
    if (part == PanelPart::Header) m_header->hover(at);
    if (part != PanelPart::List) return;
    if (m_linksOffered && at) {
        m_links.mouse(*m_list, m_edit, *at, true, false);
    } else if (m_linksOffered) {
        m_links.mouseGone(*m_list);
    }
    showCornerCursor(at);
}

bool PanelController::cursorWanted(PanelPart part, Point at) {
    if (!open()) return false;
    if (part == PanelPart::Header) {
        m_headerEvents->cursorSet = false;
        m_header->cursorWanted(at);
        return m_headerEvents->cursorSet;
    }
    if (part != PanelPart::List) return false;
    m_list->cursorSet = false;
    const bool links = m_linksOffered && m_links.mouse(*m_list, m_edit, at, false, true) && m_list->cursorSet;
    return showCornerCursor(at) || links;
}

bool PanelController::wheel(const WheelInput &w, WheelPhase phase) {
    if (!open()) return false;
    m_links.sawWheel(*m_list, m_edit, w);
    return m_input.wheel(*m_list, phase, w);
}

void PanelController::sawInput(InputSeen what, unsigned modifiers) {
    if (!open()) return;
    const auto event = what == InputSeen::Press ? BrowserLinks::InputEvent::Press
                       : what == InputSeen::Key ? BrowserLinks::InputEvent::Key
                                                : BrowserLinks::InputEvent::Modifiers;
    m_links.sawEvent(*m_list, m_edit, event, modifiers);
}

// MARK: - Keys

bool PanelController::shortcut(const KeyInput &k) {
    if (!open()) return false;
    if (const std::optional<ListCommand> command = m_input.command(k)) {
        m_links.sawEvent(*m_list, m_edit, BrowserLinks::InputEvent::Key, k.modifiers);
        switch (*command) {
            case ListCommand::Undo: undo(); return true;
            case ListCommand::Redo: run(PanelCommand::Redo); return true;
            case ListCommand::Find: openFind(); return true;
            case ListCommand::FindNext: return stepFind(false);
            case ListCommand::FindPrevious: return stepFind(true);
            // A repeat is taken and does nothing, so a held key doesn't run through the screens.
            case ListCommand::Back: return k.repeat || backInBrowser();
        }
    }
    const bool removes = k.key == Key::Delete || k.key == Key::Backspace;
    return removes && (k.modifiers & ModPrimary) && takesDelete(k);
}

// The keys whose first meaning is the list's, so that a dialog or a menu bar around it doesn't take them.
bool PanelController::wantsKey(const KeyInput &k) const {
    if (!open()) return false;
    switch (k.key) {
        case Key::None:
        case Key::Tab:
        case Key::F2: return false;
        case Key::Escape: return style() == kDisplayStyleGrid && m_grid.openStart() >= 0;
        default: return true;
    }
}

bool PanelController::key(const KeyInput &k) {
    if (!open()) return false;
    m_links.sawEvent(*m_list, m_edit, BrowserLinks::InputEvent::Key, k.modifiers);
    if (style() == kDisplayStyleGrid && m_grid.key(*m_gridHost, k)) return true;
    return m_input.key(*m_list, k);
}

void PanelController::activate(int64_t index) {
    runGuarded("Play", [&] {
        m_commands->activate(index, keepsQueue(store()));
    });
}

void PanelController::playPause() {
    runGuarded("Play/pause", [&] {
        const bool browsing = m_parts->browsing && m_parts->browsing->browsingOn();
        const bool keeps = browsing && keepsQueue(store());
        m_commands->playPause(m_selection.focus, m_selection.selected(), keeps);
    });
}

// What the Browser shows isn't removed by a key. A fresh Backspace leads back to the search, the others do nothing.
bool PanelController::takesDelete(const KeyInput &k) {
    bool browser = false;
    runGuarded("Delete key", [&] {
        browser = m_commands->showsBrowser();
        if (browser && isBackToResultsKey(k)) m_view->toSearch(SearchMove::Back);
    });
    return browser;
}

// In any panel that shows the Browser, a band or not. False anywhere else and with nothing to go back to: the menu bar's turn.
bool PanelController::backInBrowser() {
    bool taken = false;
    runGuarded("Back in the Browser", [&] {
        taken = m_parts->browsing && m_parts->browsing->canGoBack() && m_commands->showsBrowser();
    });
    if (taken) goBackInBrowser();
    return taken;
}

bool PanelController::showInBrowser() {
    bool taken = false;
    runGuarded("Show in Browser", [&] {
        if (!m_commands->mayShowInBrowser()) return;
        taken = true;
        if (!browserVisible()) {
            m_view->beep();
            return;
        }
        m_commands->show(m_selection.selected());
    });
    return taken;
}

JL_COMPONENT_END
