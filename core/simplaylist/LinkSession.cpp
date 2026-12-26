//
//  LinkSession.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/LinkSession.h"

#include "simplaylist/TagValues.h"

#include <algorithm>
#include <cmath>
#include <limits>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

using BrowserLinks::Link;
using BrowserLinks::LinkKind;

namespace {
constexpr double kScrollThreshold = 5;     // isDragDistance's
constexpr double kPointsPerWheelLine = 10;
constexpr double kHoverMargin = 2;         // for the underline's edges and the glyphs'
constexpr double kLongestQuestion = 2;     // seconds for the tag to come

bool samePart(const std::optional<text::Match> &a, const std::optional<text::Match> &b) {
    return a.has_value() == b.has_value() && (!a || (a->at == b->at && a->length == b->length));
}

}

// MARK: - The hover

void LinkSession::setHover(LinkHost &host, const Hit &hit) {
    if (hit.link == hover && hit.box == hoverBox && samePart(hit.part, hoverPart)) return;
    const Rect before = std::exchange(hoverBox, hit.box);
    hover = hit.link;
    hoverPart = hit.part;
    hoverText = hit.part ? genres.drawn : std::string();
    for (const Rect &box : {before, hoverBox}) {
        if (!box.empty()) host.redraw(box.inset(-kHoverMargin, -kHoverMargin));
    }
}

void LinkSession::setHand(LinkHost &host, bool hand, bool always) {
    if (hand == handShown && !always) return;
    handShown = hand;
    host.showHand(hand);
}

bool LinkSession::mouse(LinkHost &host, const TagEditSession &edit, Point inWindow, bool asksHeadings, bool entering) {
    if (!host.linksOffered() || host.dragging() || edit.open()) return false;
    mouseInside = true;
    mouseAt = inWindow;
    const bool live = host.linksLive();
    const bool hits = live && host.isHitAt(inWindow);
    Hit hit;
    if (hits) {
        hit = linkAt(host, host.toDocument(inWindow), asksHeadings);
        // With clicks set to edit the tag, a row's text promises no opening.
        if (hit.link.place != BrowserLinks::kHeaderPlace && host.linkClick() == TagEdit::LinkClick::Edit) hit = {.undecided = hit.undecided};
    }
    setHover(host, hit);
    if (hit.undecided) queueRecheck(host);
    if (hits) {
        setHand(host, (bool)hit.link, entering);
    } else if (!live && handShown) {
        setHand(host, false, false);
    } else {
        handShown = false;  // under another view the cursor is that one's
    }
    return live;
}

void LinkSession::mouseGone(LinkHost &host) {
    mouseInside = false;
    genres = {};
    setHover(host, {});
    setHand(host, false, false);
}

void LinkSession::viewportMoved(LinkHost &host, const TagEditSession &edit) {
    if (host.linksOffered() && mouseInside) mouse(host, edit, host.mouseNow(mouseAt), false, false);
}

void LinkSession::queueRecheck(LinkHost &host) {
    if (std::exchange(recheckQueued, true)) return;
    host.recheckNextTurn();
}

void LinkSession::recheck(LinkHost &host, const TagEditSession &edit) {
    recheckQueued = false;
    if (mouseInside) mouse(host, edit, host.mouseNow(mouseAt), true, false);
}

// MARK: - What changes under the mouse

void LinkSession::offeredChanged(LinkHost &host, TagEditSession &edit) {
    headerKinds.clear();
    genres = {};
    pressed = {};
    if (!host.linksOffered()) {
        cancel(host, edit);
        mouseGone(host);
    } else if (!host.showsBrowser() && hover.place == BrowserLinks::kHeaderPlace) {
        setHover(host, {});
    }
}

void LinkSession::layoutReloaded(LinkHost &host) {
    if (!host.linksOffered()) return;
    headerKinds.clear();
    genres = {};
    pressed = {};
    setHover(host, {});
    if (mouseInside) queueRecheck(host);
}

void LinkSession::textsChanged(LinkHost &host) {
    genres = {};
    if (mouseInside && hover.kind == LinkKind::Genre) queueRecheck(host);
}

// MARK: - The link at a point of the document

LinkSession::Hit LinkSession::linkAt(LinkHost &host, Point at, bool asksHeadings) {
    const Size size = host.documentSize();
    if (!host.linksOffered() || host.style() == kDisplayStyleGrid || !Rect{0, 0, size.w, size.h}.contains(at)) return {};
    if (host.isUnderNote(at)) return {};
    const LayoutModel &rows = host.rows();
    const int64_t row = host.rowAt(at);
    if (row < 0) return {};
    const bool inRows = host.style() == kDisplayStyleRows;
    const bool underCover = !inRows && rows.headerDisplayStyle() == 3;  // the heading, beside the tracks
    if (underCover ? at.x < host.groupColumn() : rows.isRowGroupHeader(row)) return headingAt(host, at, row, asksHeadings);
    const int64_t index = rows.playlistIndexForRow(row);
    if (index < 0) return {};

    Link link;
    link.index = index;
    if (const int64_t number = host.columnAt(at, index); number >= 0) {
        const columns::ColumnPtr column = host.shownColumns()[(size_t)number];
        link.kind = BrowserLinks::columnLink(column->id(), column->pattern());
        link.place = (int)number;
    } else if (inRows) {
        link.kind = LinkKind::Artist;
        link.place = BrowserLinks::kArtistLinePlace;
    }
    if (!link) return {};
    const TextCellPlace cell = host.textAt({index, link.place});
    if (!cell.text.contains(at)) return {};
    if (link.kind == LinkKind::Genre) return genreAt(host, at, std::move(link), cell);
    if (!BrowserLinks::cellLinks(host.linkKey(link.kind, index), cell.value)) return {};
    return {std::move(link), cell.text, {}};
}

LinkSession::Hit LinkSession::genreAt(LinkHost &host, Point at, Link link, const TextCellPlace &cell) {
    const TextPlace place{link.index, link.place};
    if (genres.place != place || genres.drawn != cell.value || genres.text != cell.text) {
        genres = {place, cell.value, cell.text, {}};
        readGenres(host);
    }
    const GenreCell::Part *nearest = nullptr;
    double least = std::numeric_limits<double>::max();
    for (const GenreCell::Part &part : genres.parts) {
        const double away = std::max({part.box.x - at.x, at.x - part.box.right(), 0.0});
        if (away >= least) continue;
        least = away;
        nearest = &part;
    }
    if (!nearest) return {};
    link.value = nearest->value;
    return {std::move(link), nearest->box, nearest->range};
}

// None for a text that isn't its tag's values.
void LinkSession::readGenres(LinkHost &host) {
    const std::vector<std::string> values = host.linkValues(LinkKind::Genre, genres.place.index);
    const std::vector<std::string> names = TagValues::genresOf(values);
    std::vector<text::Match> ranges;
    std::vector<std::string> found;
    for (const TagValues::Part &part : TagValues::parts(values, genres.drawn)) {
        if (!BrowserLinks::cellLinks(names[part.value], genres.drawn)) continue;
        found.push_back(names[part.value]);
        ranges.push_back({part.begin, part.length});
    }
    if (ranges.empty()) return;
    const std::vector<Rect> boxes = host.partsAt(genres.place, genres.drawn, ranges);
    for (size_t i = 0; i < ranges.size() && i < boxes.size(); i++) {
        if (!boxes[i].empty()) genres.parts.push_back({found[i], ranges[i], boxes[i]});
    }
}

// In a panel that shows the Browser alone. The text first, so that a move past it asks for nothing.
LinkSession::Hit LinkSession::headingAt(LinkHost &host, Point at, int64_t row, bool asksHeadings) {
    if (!host.showsBrowser()) return {};
    const int64_t group = host.rows().groupIndexForRow(row);
    if (group < 0 || !host.rows().isGroupDetected(group)) return {};
    const Rect text = host.headingBox(group);
    if (!text.contains(at)) return {};

    if (headerGeneration != host.generation()) {
        headerKinds.clear();
        headerGeneration = host.generation();
    }
    const std::optional<IndexRange> tracks = host.rows().playlistIndexRangeForGroup(group);
    if (!tracks || tracks->begin >= tracks->end) return {};
    auto known = headerKinds.find(group);
    if (known == headerKinds.end()) {
        if (!asksHeadings) return {.undecided = true};
        const bool tooMany = tracks->end - tracks->begin > BrowserLinks::kGroupLinkMaxTracks;
        known = headerKinds.emplace(group, tooMany ? LinkKind::None : host.headingLink(*tracks)).first;
    }
    if (known->second == LinkKind::None) return {};
    return {{known->second, (int64_t)tracks->begin, BrowserLinks::kHeaderPlace, {}}, text, {}};
}

// MARK: - A press

Link LinkSession::clickedAt(LinkHost &host, Point inWindow) {
    if (!host.linksOffered() || !host.linksLive() || !host.isHitAt(inWindow)) return {};
    return linkAt(host, host.toDocument(inWindow), false).link;
}

void LinkSession::press(LinkHost &host, Point inWindow) { pressed = clickedAt(host, inWindow); }

void LinkSession::dropPressed(TagEditSession &edit) {
    pressed = {};
    edit.dropPressed();
}

// No underline and no hand from here on, until the mouse next moves over the view.
void LinkSession::dragBegan(LinkHost &host, TagEditSession &edit) {
    dropPressed(edit);
    if (host.linksOffered()) mouseGone(host);
}

void LinkSession::release(LinkHost &host, TagEditSession &edit, Point inWindow, const PointerInput &input, double now) {
    const Link link = pressed;
    const TextPlace text = edit.pressed;
    const bool wasOnlySelected = edit.wasOnlySelected;
    dropPressed(edit);
    if (!link && !text) return;
    const Link released = clickedAt(host, inWindow);
    if (!BrowserLinks::sameLink(link, released)) return;
    if (link.place == BrowserLinks::kHeaderPlace) {
        if (BrowserLinks::startsPending(link, released, host.dragging(), input.modifiers, input.clicks)) beginWait(host, edit, now, link, {});
        return;
    }
    const TagEdit::ClickAction action =
        TagEdit::clickAction((bool)link, (bool)text, wasOnlySelected, (input.modifiers & ModAlt) != 0, host.linkClick());
    if (action == TagEdit::ClickAction::None) return;
    const bool opens = action == TagEdit::ClickAction::OpenLink;
    const bool samePlace = opens || TagEditSession::placeAt(host, input.at) == text;
    if (!TagEdit::startsWait(edit.pressModifiers, input.modifiers, host.dragging(), input.clicks, samePlace)) return;
    beginWait(host, edit, now, opens ? link : Link{}, opens ? TextPlace{} : text);
}

// MARK: - The wait

void LinkSession::beginWait(LinkHost &host, TagEditSession &edit, double now, const Link &link, const TextPlace &text) {
    cancel(host, edit);
    pending = link;
    pendingEdit = text;
    if (text) edit.waitBegins(host, text);
    scrolled = 0;
    waitUntil(host, BrowserLinks::pendingDeadline(now, host.doubleClickTime()), now);
}

void LinkSession::waitUntil(LinkHost &host, double until, double now) {
    deadline = until;
    host.startTimer(std::max(0.0, until - now));
    host.watchInput(true);
}

void LinkSession::cancel(LinkHost &host, TagEditSession &edit) {
    pending = {};
    pendingEdit = {};
    edit.dropAsked();
    host.stopTimer();
    host.watchInput(false);
}

void LinkSession::sawEvent(LinkHost &host, TagEditSession &edit, BrowserLinks::InputEvent event, unsigned modifiers) {
    if (waiting(edit) && BrowserLinks::cancelsPending(event, modifiers)) cancel(host, edit);
}

void LinkSession::sawWheel(LinkHost &host, TagEditSession &edit, const WheelInput &input) {
    if (!waiting(edit)) return;
    scrolled += std::hypot(input.dx, input.dy) * (input.precise ? 1 : kPointsPerWheelLine);
    if (BrowserLinks::scrollCancels(scrolled, kScrollThreshold)) cancel(host, edit);
}

void LinkSession::timerFired(LinkHost &host, TagEditSession &edit, double now) {
    if (!waiting(edit)) return;
    if (!BrowserLinks::pendingDue(deadline, now)) return host.startTimer(std::max(0.0, deadline - now));
    if (edit.preparing) return cancel(host, edit);  // the tag hasn't come in time
    // The click still waits while these are asked: a look at the queue may run what is due on this thread, and what ends a
    // wait there, such as a change of the playlist, has to find this one.
    const Link link = pending;
    const TextPlace text = pendingEdit;
    const bool buttons = host.buttonsDown(), queued = host.inputQueued();
    const bool goes = !BrowserLinks::fireCancels(buttons, queued) && (text || host.linksLive());
    if (pending != link || pendingEdit != text) return;
    if (goes && text) {
        pendingEdit = {};
        askForTag(host, edit, now);
        return;
    }
    cancel(host, edit);
    if (goes) host.navigate(link);
}

// The wait goes on until the answer, and what would have ended it drops the question.
void LinkSession::askForTag(LinkHost &host, TagEditSession &edit, double now) {
    const TextPlace text = edit.asked;
    const std::optional<TagEditSession::Column> column = TagEditSession::columnOf(host, text);
    if (!column) return cancel(host, edit);
    edit.preparing = true;
    const uint64_t serial = ++edit.serial;
    waitUntil(host, now + kLongestQuestion, now);
    host.askForTag(column->id, column->pattern, text.index, serial);
}

bool LinkSession::editTag(LinkHost &host, TagEditSession &edit, const TextPlace &text, double now) {
    if (host.style() == kDisplayStyleGrid || host.rows().rowForPlaylistIndex(text.index) < 0) return false;
    const std::optional<TagEditSession::Column> column = TagEditSession::columnOf(host, text);
    if (!column || !TagEdit::columnField(column->id, column->pattern)) return false;
    cancel(host, edit);
    edit.waitBegins(host, text);
    askForTag(host, edit, now);
    return true;
}

std::optional<TextPlace> LinkSession::tagCame(LinkHost &host, TagEditSession &edit, uint64_t serial) {
    if (!edit.preparing || serial != edit.serial) return {};
    const TextPlace text = edit.asked;
    cancel(host, edit);
    return text;
}

void LinkSession::tracksMayHaveChanged(LinkHost &host, TagEditSession &edit) {
    if (!edit.asked) return;
    const PressedTrackPtr now = edit.track ? host.trackAt(edit.asked.index) : nullptr;
    if (!now || !edit.track->same(*now)) cancel(host, edit);
}

JL_COMPONENT_END
