#include "playback_controls/ArrangementLayout.h"
#include <algorithm>
#include <cmath>
#include <map>

JL_COMPONENT_BEGIN(playback_controls)

namespace {
constexpr double kLeastArt = 28, kMostArt = 160;
constexpr double kEnough = 1e-6;                               // sums of fractions that miss by less still fit

// Halves go up, below zero too, as Auto Layout has it.
double whole(double v, double scale) { return scale > 0 ? std::floor(v * scale + 0.5) / scale : v; }
Rect whole(const Rect& r, double scale) {
    const double x = whole(r.x, scale), y = whole(r.y, scale);
    return {x, y, whole(r.right(), scale) - x, whole(r.bottom(), scale) - y};
}

bool canBeOperated(ItemType type) {
    switch (type) {
        case ItemType::Seek:
        case ItemType::Time:
        case ItemType::Text:
        case ItemType::Art:
        case ItemType::Space:
        case ItemType::Divider:
        case ItemType::Group:
        case ItemType::Unknown: return false;
        default: return true;
    }
}
ItemSize oneLess(ItemSize size) { return size == ItemSize::Small ? size : static_cast<ItemSize>(static_cast<int>(size) - 1); }

struct Piece {                                                 // an item that is neither space nor group
    const Item* item;
    Keep keep;
    bool inBlock;
    ItemSize size = ItemSize::Medium;
    Measure measure;
    double width = 0;
    bool shown = true, collapsed = false;
    bool dropped = false;                                      // by Keep. A time without room is only not shown
};
using Items = std::vector<Item>;
using Pieces = std::vector<Piece*>;                            // from left to right

struct Lane {                                                  // a row
    const Row* row;
    Pieces pieces;
    double height = 0, bottom = 0;
    bool shown = false;                                        // false also for one without items
    bool button = false;                                       // "..." at its end
};
struct Loss {
    std::optional<Keep> highest;                               // of the items dropped by Keep
    int always = 0;                                            // how many of them are Always
    bool fits = true;
};

class Solver {
public:
    Solver(const Arrangement& a, const std::function<Measure(const Item&)>& measure, Size view, double scale)
        : a_(a), measure_(measure), scale_(scale), x_(a.margins ? kMarginX : 0), width_(view.w - 2 * x_), height_(view.h) {
        collect(a.lead, true, Keep::Normal, lead_);
        for (const Row& row : a.rows) {
            Lane lane{.row = &row};
            for (const Items& zone : row.zones) collect(zone, false, Keep::Normal, lane.pieces);
            lanes_.push_back(std::move(lane));
        }
        collect(a.trail, true, Keep::Normal, trail_);
    }

    Solved solve() {
        out_.zones.resize(lanes_.size());
        if (width_ > 0 && height_ > 0) {
            fitHeight();
            fitWidth();
            placeAll();
        } else {
            for (auto& [item, piece] : pieces_) piece.shown = false;
        }
        listTheRest();
        return std::move(out_);
    }

private:
    // A group's Keep stands for its items', unless it is Normal. An item that is Always is so in a group too.
    void collect(const Items& items, bool inBlock, Keep group, Pieces& to) {
        for (const Item& i : items) {
            if (i.type == ItemType::Space || i.type == ItemType::Unknown) continue;
            if (i.type == ItemType::Group) {
                collect(i.children, inBlock, i.keep, to);
                continue;
            }
            const Keep keep = group == Keep::Normal || i.keep == Keep::Always ? i.keep : group;
            to.push_back(&pieces_.insert_or_assign(&i, Piece{.item = &i, .keep = keep, .inBlock = inBlock}).first->second);
        }
    }

    // Height

    void measureAll(bool smaller) {
        for (auto& [item, piece] : pieces_) {
            piece.size = smaller ? oneLess(item->size) : item->size;
            if (piece.size == item->size) {
                piece.measure = measure_(*item);
            } else {
                Item copy = *item;
                copy.size = piece.size;
                piece.measure = measure_(copy);
            }
            piece.width = piece.measure.stretches ? piece.measure.minimum : piece.measure.natural;
        }
    }
    double heightOf(const Item& i) const {
        if (i.type == ItemType::Group) {
            const double inner = heightOf(i.children);
            return inner > 0 && i.background ? inner + 2 * kGroupPaddingY : inner;
        }
        const auto piece = pieces_.find(&i);
        return piece == pieces_.end() ? 0 : piece->second.measure.height;
    }
    double heightOf(const Items& items) const {
        double h = 0;
        for (const Item& i : items) h = std::max(h, heightOf(i));
        return h;
    }
    bool isBlockArt(const Piece& p) const { return p.inBlock && p.item->type == ItemType::Art; }

    // The gap between the rows if they fit, that is with at least kLeastRowGap. The margins give way before anything gets
    // smaller.
    std::optional<double> gapFor(const std::vector<Lane*>& rows) {
        double sum = 0;
        for (Lane* lane : rows) {
            lane->height = 0;
            for (const Items& zone : lane->row->zones) lane->height = std::max(lane->height, heightOf(zone));
            sum += lane->height;
        }
        const double gaps = static_cast<double>(rows.size()) - 1;
        if (gaps <= 0) return sum <= height_ + kEnough ? std::optional(0.0) : std::nullopt;
        const double least = std::min(kLeastRowGap, a_.rowGap);
        if (sum + gaps * least > height_ + kEnough) return std::nullopt;
        const double room = (height_ - (a_.margins ? 2 * kMarginY : 0) - sum) / gaps;
        return std::clamp(room, least, a_.rowGap);
    }

    void fitHeight() {
        std::vector<Lane*> rows;
        for (Lane& lane : lanes_) {
            if (!lane.pieces.empty()) rows.push_back(&lane);
        }
        std::optional<double> gap;
        while (true) {
            measureAll(false);
            gap = gapFor(rows);
            bool blocksFit = true;
            for (const Pieces* block : {&lead_, &trail_}) {
                for (const Piece* p : *block) blocksFit = blocksFit && (isBlockArt(*p) || p->measure.height <= height_);
            }
            if (gap && blocksFit) break;
            measureAll(true);
            gap = gapFor(rows);
            if (gap || rows.size() < 2) break;
            const auto highest = [](const Lane* lane) {
                Keep k = Keep::Low;
                for (const Piece* p : lane->pieces) k = std::max(k, p->keep);
                return k;
            };
            auto first = rows.begin();
            for (auto r = rows.begin(); r != rows.end(); ++r) {
                if (highest(*r) <= highest(*first)) first = r;
            }
            for (Piece* p : (*first)->pieces) p->shown = false;
            rows.erase(first);
        }

        gap_ = gap.value_or(0);
        total_ = rows.empty() ? 0 : gap_ * (static_cast<double>(rows.size()) - 1);
        for (Lane* lane : rows) {
            lane->height = std::min(lane->height, height_);    // the last one may be too high
            lane->shown = true;
            total_ += lane->height;
        }
        double top = (height_ + total_) / 2;
        for (Lane* lane : rows) {
            lane->bottom = top - lane->height;
            top = lane->bottom - gap_;
        }
        const double art = std::min(std::clamp(total_, kLeastArt, kMostArt), height_);
        for (auto& [item, piece] : pieces_) {
            if (!isBlockArt(piece)) continue;
            piece.measure = {.minimum = art, .natural = art, .height = art};
            piece.width = art;
        }
    }

    // Width

    bool isShown(const Item& i) const {                        // not for spaces
        if (i.type == ItemType::Group) return !shownOf(i.children).empty();
        const auto piece = pieces_.find(&i);
        return piece != pieces_.end() && piece->second.shown;
    }
    // A space goes with the item after it, and one at the end stays if anything does.
    std::vector<const Item*> shownOf(const Items& items) const {
        std::vector<const Item*> shown, spaces;
        for (const Item& i : items) {
            if (i.type == ItemType::Space) {
                spaces.push_back(&i);
                continue;
            }
            if (isShown(i)) {
                shown.insert(shown.end(), spaces.begin(), spaces.end());
                shown.push_back(&i);
            }
            spaces.clear();
        }
        if (!shown.empty()) shown.insert(shown.end(), spaces.begin(), spaces.end());
        return shown;
    }
    double gapBetween(const Item& left, const Item& right) const {
        return left.type == ItemType::Space || right.type == ItemType::Space ? 0 : a_.spacing;
    }
    double widthOf(const Item& i) const {
        if (i.type == ItemType::Space) return i.flexible ? a_.spacing : i.width;
        if (i.type == ItemType::Group) return widthOf(i.children) + (i.background ? 2 * kGroupPaddingX : 0);
        return pieces_.at(&i).width;
    }
    double widthOf(const Items& items) const {
        double w = 0;
        const Item* before = nullptr;
        for (const Item* i : shownOf(items)) {
            w += widthOf(*i) + (before ? gapBetween(*before, *i) : 0);
            before = i;
        }
        return w;
    }
    int stretchersIn(const Items& items) const {
        int n = 0;
        for (const Item* i : shownOf(items)) n += stretchersIn(*i);
        return n;
    }
    int stretchersIn(const Item& i) const {
        if (i.type == ItemType::Space) return i.flexible ? 1 : 0;
        if (i.type == ItemType::Group) return stretchersIn(i.children);
        return pieces_.at(&i).measure.stretches ? 1 : 0;
    }

    struct Widths { double left = 0, centre = 0, right = 0, all = 0; bool hasLeft = false, hasCentre = false, hasRight = false; };
    Widths widthsOf(const Lane& lane) const {
        const auto& [left, centre, right] = lane.row->zones;
        Widths w{.left = widthOf(left), .centre = widthOf(centre), .right = widthOf(right),
                 .hasLeft = !shownOf(left).empty(), .hasCentre = !shownOf(centre).empty(), .hasRight = !shownOf(right).empty()};
        if (lane.button) {
            w.right += (w.hasRight ? a_.spacing : 0) + kOverflowSize;
            w.hasRight = true;
        }
        const int zones = int{w.hasLeft} + int{w.hasCentre} + int{w.hasRight};
        w.all = w.left + w.centre + w.right + (zones > 1 ? (zones - 1) * kZoneGap : 0);
        return w;
    }

    // The next one to go: the lowest Keep, and of those the last. Nothing if none is shown.
    template <class F> static Piece* next(const Pieces& pieces, F counts) {
        Piece* found = nullptr;
        for (Piece* p : pieces) {
            if (p->shown && counts(*p) && (!found || p->keep <= found->keep)) found = p;
        }
        return found;
    }

    static bool isTime(const Piece& p) { return p.item->type == ItemType::Time; }
    static bool isVolume(const Piece& p) { return p.item->type == ItemType::Volume; }
    static void reset(Piece& p) {
        p.shown = !p.dropped;
        p.collapsed = false;
        p.width = p.measure.stretches ? p.measure.minimum : p.measure.natural;
    }
    static bool canCollapse(const Piece& p) { return isVolume(p) && p.measure.collapsed > 0 && p.measure.collapsed < p.width; }
    static void collapse(Piece& p) {
        p.collapsed = true;
        p.width = p.measure.collapsed;
    }

    // As far as times and volumes can give way.
    static void makeNarrowest(const Pieces& pieces) {
        for (Piece* p : pieces) {
            reset(*p);
            if (isTime(*p) && p->keep != Keep::Always) p->shown = false;
            if (isTime(*p) || isVolume(*p)) p->width = std::min(p->width, p->measure.minimum);
            if (canCollapse(*p)) collapse(*p);
        }
    }

    // From the natural widths on, only as far as needed.
    template <class F> static void giveWay(const Pieces& pieces, F excess) {
        for (Piece* p : pieces) reset(*p);
        const auto shrink = [&](const auto& which) {           // from the right
            for (auto p = pieces.rbegin(); p != pieces.rend(); ++p) {
                if ((*p)->shown && which(**p)) (*p)->width -= std::clamp(excess(), 0.0, std::max(0.0, (*p)->width - (*p)->measure.minimum));
            }
            return excess() <= kEnough;
        };
        while (!shrink(isTime)) {
            Piece* time = next(pieces, [](const Piece& p) { return isTime(p) && p.keep != Keep::Always; });
            if (!time) break;
            time->shown = false;
            for (Piece* p : pieces) {
                if (isTime(*p) && p->shown) reset(*p);
            }
        }
        if (shrink(isVolume)) return;
        for (auto p = pieces.rbegin(); p != pieces.rend() && excess() > kEnough; ++p) {
            if ((*p)->shown && canCollapse(**p)) collapse(**p);
        }
    }

    // What the row loses even at its narrowest, and leaves it so.
    Loss dropFrom(Lane& lane, double width, bool button) const {
        lane.button = button;
        for (Piece* p : lane.pieces) p->dropped = false;
        makeNarrowest(lane.pieces);
        Loss loss;
        while (widthsOf(lane).all - width > kEnough) {
            Piece* p = next(lane.pieces, [](const Piece&) { return true; });
            if (!p) {
                loss.fits = false;
                break;
            }
            p->dropped = true;
            p->shown = false;
            loss.highest = p->keep;                            // never lower than the one before
            loss.always += p->keep == Keep::Always ? 1 : 0;
        }
        return loss;
    }

    static bool leavesSome(const Pieces& pieces) {
        return std::any_of(pieces.begin(), pieces.end(), [](const Piece* p) { return !p->shown && canBeOperated(p->item->type); });
    }

    // Between the blocks as they are now.
    double findRoom() {
        left_ = x_;
        right_ = x_ + width_;
        if (!shownOf(a_.lead).empty()) left_ += widthOf(a_.lead) + kZoneGap;
        if (!shownOf(a_.trail).empty()) right_ -= widthOf(a_.trail) + kZoneGap;
        return right_ - left_;
    }

    // What goes is found with all at its narrowest. In what stays, a row's times and volumes give way before a
    // block's.
    void fitWidth() {
        Pieces blocks = lead_;
        blocks.insert(blocks.end(), trail_.begin(), trail_.end());
        makeNarrowest(blocks);
        dropByKeep(blocks);

        double need = 0;
        for (const Lane& lane : lanes_) {
            if (lane.shown) need = std::max(need, widthsOf(lane).all);
        }
        giveWay(blocks, [&] { return need - findRoom(); });
        const double room = findRoom();
        for (Lane& lane : lanes_) {
            if (lane.shown) giveWay(lane.pieces, [&] { return widthsOf(lane).all - room; });
        }
    }

    void dropByKeep(const Pieces& blocks) {
        while (true) {
            const double room = findRoom();
            std::optional<Keep> highest;
            const auto count = [&](const Loss& loss) { if (loss.highest && (!highest || *highest < *loss.highest)) highest = loss.highest; };
            Lane *last = nullptr, *leaving = nullptr;
            std::map<const Lane*, Loss> losses;
            bool elsewhere = leavesSome(lead_) || leavesSome(trail_);
            for (Lane& lane : lanes_) {
                if (!lane.shown) {
                    elsewhere = elsewhere || leavesSome(lane.pieces);
                    continue;
                }
                last = &lane;
                losses[&lane] = dropFrom(lane, room, false);
                if (leavesSome(lane.pieces)) leaving = &lane;
            }
            if (elsewhere) leaving = last;
            if (leaving) {
                const Loss without = losses[leaving], with = dropFrom(*leaving, room, true);
                losses[leaving] = with;
                if (!with.fits || with.always > without.always) losses[leaving] = dropFrom(*leaving, room, false);
            }
            for (const auto& [lane, loss] : losses) count(loss);

            Piece* p = next(blocks, [](const Piece&) { return true; });
            if (!p || (room >= 0 && !(highest && *highest >= p->keep))) return;
            p->dropped = true;
            p->shown = false;
        }
    }

    // Places

    struct Band { double bottom, height; };

    void place(const Items& items, double x, double share, Band band) {
        const Item* before = nullptr;
        for (const Item* i : shownOf(items)) {
            if (before) x += gapBetween(*before, *i);
            before = i;
            const double w = widthOf(*i) + share * stretchersIn(*i);
            const double h = std::min(i->type == ItemType::Space ? std::min(band.height, points(ItemSize::Small)) : heightOf(*i), height_);
            Placed placed{.id = i->id, .frame = whole(Rect{x, band.bottom + band.height / 2 - h / 2, w, h}, scale_), .size = i->size};
            if (const auto piece = pieces_.find(i); piece != pieces_.end()) {
                placed.size = piece->second.size;
                placed.collapsed = piece->second.collapsed;
            }
            out_.items.push_back(placed);
            if (i->type == ItemType::Group) place(i->children, x + (i->background ? kGroupPaddingX : 0), share, band);
            x += w;
        }
    }

    void placeRow(const Lane& lane, std::array<Rect, 3>& zones) {
        const auto& [left, centre, right] = lane.row->zones;
        const Widths w = widthsOf(lane);
        const double room = right_ - left_;
        const int nLeft = stretchersIn(left), nCentre = stretchersIn(centre), nRight = stretchersIn(right);
        const auto shared = [](double free, int n) { return n > 0 ? std::max(0.0, free) / n : 0; };
        double shareLeft = 0, shareCentre = 0, shareRight = 0, x = 0;
        if (w.hasCentre) {
            const double low = w.hasLeft ? w.left + kZoneGap : 0;
            const double high = std::max(low, room - (w.hasRight ? w.right + kZoneGap : 0) - w.centre);
            x = nCentre > 0 ? low : std::clamp((room - w.centre) / 2, low, high);
            shareCentre = shared(high - low, nCentre);
            if (nCentre == 0) {                                // the others may grow up to it
                shareLeft = shared(x - low, nLeft);
                shareRight = shared(high - x, nRight);
            }
        } else {
            shareLeft = shareRight = shared(room - w.all, nLeft + nRight);
        }
        const double leftWidth = w.left + shareLeft * nLeft, centreWidth = w.centre + shareCentre * nCentre;
        const double rightWidth = w.right + shareRight * nRight, rightStart = right_ - rightWidth;
        const Band band{lane.bottom, lane.height};
        place(left, left_, shareLeft, band);
        place(centre, left_ + x, shareCentre, band);
        place(right, rightStart, shareRight, band);
        if (lane.button) {
            const double h = std::min(kOverflowSize, lane.height);
            out_.overflowButton = whole(Rect{right_ - kOverflowSize, lane.bottom + (lane.height - h) / 2, kOverflowSize, h}, scale_);
        }

        const auto target = [&](double start, double width) {
            const double wide = std::min(std::max(width, kLeastTargetWidth), std::max(room, 0.0));
            return Rect{std::clamp(start + (width - wide) / 2, left_, std::max(left_, right_ - wide)), lane.bottom, wide, lane.height};
        };
        zones = {target(left_, leftWidth), w.hasCentre ? target(left_ + x, centreWidth) : target(left_ + room / 2, 0),
                 target(rightStart, rightWidth)};
    }

    // Rows without items: thin strips in the gaps, or the whole height if there are no others.
    void placeEmptyRows() {
        const bool none = std::none_of(lanes_.begin(), lanes_.end(), [](const Lane& l) { return !l.pieces.empty(); });
        const double slice = height_ / static_cast<double>(std::max<std::size_t>(lanes_.size(), 1));
        double edge = (height_ + total_) / 2;                  // below the row before it
        for (std::size_t r = 0; r < lanes_.size(); r++) {
            const Lane& lane = lanes_[r];
            if (lane.shown) edge = lane.bottom;
            if (!lane.pieces.empty()) continue;
            const double h = none ? slice : std::min(kRowTargetHeight, height_);
            const double y = none ? height_ - slice * static_cast<double>(r + 1) : std::clamp(edge - gap_ / 2 - h / 2, 0.0, height_ - h);
            const double third = std::max(0.0, right_ - left_) / 3;
            for (std::size_t z = 0; z < 3; z++) out_.zones[r][z] = {left_ + third * static_cast<double>(z), y, third, h};
        }
    }

    void placeAll() {
        const Band all{0, height_};
        const auto block = [&](const Items& items, bool atEnd) {
            const bool empty = shownOf(items).empty();
            const double w = empty ? std::min(x_ > 0 ? x_ : kBlockTargetWidth, width_) : widthOf(items);
            const double edge = empty ? 0 : x_;
            const double x = atEnd ? 2 * x_ + width_ - edge - w : edge;
            place(items, x, 0, all);
            return Rect{x, 0, w, height_};
        };
        out_.lead = block(a_.lead, false);
        for (std::size_t r = 0; r < lanes_.size(); r++) {
            if (lanes_[r].shown) placeRow(lanes_[r], out_.zones[r]);
        }
        out_.trail = block(a_.trail, true);
        placeEmptyRows();
    }

    void listTheRest() {
        const auto walk = [this](const auto& self, const Items& items) -> void {
            for (const Item& i : items) {
                self(self, i.children);
                const auto piece = pieces_.find(&i);
                if (piece == pieces_.end() ? i.type == ItemType::Unknown : !piece->second.shown) {
                    (canBeOperated(i.type) ? out_.overflow : out_.hidden).push_back(i.id);
                }
            }
        };
        walk(walk, a_.lead);
        for (const Row& row : a_.rows) {
            for (const Items& zone : row.zones) walk(walk, zone);
        }
        walk(walk, a_.trail);
    }

    const Arrangement& a_;
    const std::function<Measure(const Item&)>& measure_;
    double scale_, x_, width_, height_;                        // the width without the margins
    std::map<const Item*, Piece> pieces_;
    Pieces lead_, trail_;
    std::vector<Lane> lanes_;
    double gap_ = 0, total_ = 0;                               // between and of the rows
    double left_ = 0, right_ = 0;                              // of the rows, between the blocks
    Solved out_;
};

const Rect* frameOf(const Solved& solved, ItemId id) {
    for (const Placed& p : solved.items) {
        if (p.id == id) return &p.frame;
    }
    return nullptr;
}
// Outside of these a drop goes before or after all that the row has there, however narrow or grouped its items are.
struct Ends { double left, right; };
Ends endsOf(const Solved& solved) {
    const double middle = (solved.lead.right() + solved.trail.x) / 2;
    return {std::min(solved.lead.right() + kLeastBesideTarget, middle), std::max(solved.trail.x - kLeastBesideTarget, middle)};
}
double distance(double v, double low, double high) { return v < low ? low - v : v > high ? v - high : 0; }

// Before or after which item of a list. `area` is where the line may be.
void dropIn(const Items& items, const Solved& solved, double x, const Rect& area, double emptyX, const Ends& ends, DropPlace& place) {
    const Rect *before = nullptr, *after = nullptr;
    place.index = 0;
    for (std::size_t i = 0; i < items.size() && !after; i++) {
        const Rect* frame = frameOf(solved, items[i].id);
        if (!frame) continue;
        if (x >= ends.left && (x > frame->centre().x || x >= ends.right)) {
            before = frame;
            place.index = i + 1;
        } else {
            after = frame;
        }
    }
    double at = emptyX;
    if (before && after) at = (before->right() + after->x - kDropLineWidth) / 2;
    else if (after) at = after->x - kDropLineWidth;
    else if (before) at = before->right();
    place.line = {std::clamp(at, area.x, std::max(area.x, area.right() - kDropLineWidth)), area.y, kDropLineWidth, area.h};
}
}

Measure measureOf(const Item& item, Size text) {
    const double side = points(item.size);
    switch (item.type) {
        case ItemType::Text: return {.minimum = 40, .natural = 40, .height = item.bottom ? 29.0 : 16.0, .stretches = true};
        case ItemType::Seek: return {.minimum = 80, .natural = 80, .height = 16, .stretches = true};
        case ItemType::Time: return {.minimum = std::min(30.0, text.w), .natural = text.w, .height = text.h};
        case ItemType::Volume: return {.minimum = std::min(60.0, item.width), .natural = item.width, .height = 24, .collapsed = 28};
        case ItemType::Divider: return {.minimum = 1, .natural = 1, .height = side - 8};
        case ItemType::Selector:
        case ItemType::Command: {
            if (item.face == Face::Icon) break;
            const double w = std::min(160.0, text.w + 12 + (item.face == Face::Both ? side : 0));
            return {.minimum = w, .natural = w, .height = side};
        }
        default: break;
    }
    return {.minimum = side, .natural = side, .height = side};
}

Solved solve(const Arrangement& a, const std::function<Measure(const Item&)>& measure, Size view, double scale) {
    return Solver(a, measure, view, scale).solve();
}

std::optional<DropPlace> dropAt(const Arrangement& a, const Solved& solved, Point p, bool intoGroups) {
    const std::size_t rows = std::min(a.rows.size(), solved.zones.size());
    const auto rowRect = [&](std::size_t r) { return solved.zones[r][0]; };
    std::optional<std::size_t> row;
    for (std::size_t r = 0; r < rows; r++) {
        const Rect here = rowRect(r);
        if (here.empty()) continue;
        const auto isStrip = [&] { return here.h <= kRowTargetHeight && distance(p.y, here.y, here.bottom()) == 0; };
        if (!row || isStrip() || distance(p.y, here.y, here.bottom()) < distance(p.y, rowRect(*row).y, rowRect(*row).bottom())) row = r;
        if (isStrip()) break;
    }
    if (!row) return std::nullopt;

    DropPlace place{.row = *row};
    const Items* items = nullptr;
    Rect target;
    Ends ends{-HUGE_VAL, HUGE_VAL};
    if (p.x < solved.lead.right() || p.x >= solved.trail.x) {
        const bool lead = p.x < solved.lead.right();
        place.zone = lead ? Zone::Lead : Zone::Trail;
        items = lead ? &a.lead : &a.trail;
        target = lead ? solved.lead : solved.trail;
    } else {
        const std::array<Rect, 3>& zones = solved.zones[*row];
        const auto& lists = a.rows[*row].zones;
        const auto isEmpty = [&](std::size_t z) {
            return std::none_of(lists[z].begin(), lists[z].end(), [&](const Item& i) { return frameOf(solved, i.id) != nullptr; });
        };
        const auto away = [&](std::size_t z) { return distance(p.x, zones[z].x, zones[z].right()); };
        // An empty zone at an end comes before what lies over it, the empty centre after it.
        std::optional<std::size_t> zone;
        for (const std::size_t z : {std::size_t{0}, std::size_t{2}}) if (!zone && isEmpty(z) && away(z) == 0) zone = z;
        for (std::size_t z = 0; z < 3; z++) if (!zone && !isEmpty(z) && away(z) == 0) zone = z;
        if (!zone) {
            zone = 0;
            for (std::size_t z = 1; z < 3; z++) if (away(z) < away(*zone)) zone = z;
        }
        place.zone = static_cast<Zone>(*zone);
        items = &lists[*zone];
        target = zones[*zone];
        ends = endsOf(solved);
    }

    const double emptyX = place.zone == Zone::Left || place.zone == Zone::Lead ? target.x
        : place.zone == Zone::Centre ? target.centre().x - kDropLineWidth / 2 : target.right() - kDropLineWidth;
    for (const Item& i : *items) {
        const Rect* frame = intoGroups && i.type == ItemType::Group ? frameOf(solved, i.id) : nullptr;
        const double edge = frame ? std::min(6.0, frame->w / 4) : 0;   // outside it a drop goes beside the group
        if (!frame || p.x < std::max(frame->x + edge, ends.left) || p.x >= std::min(frame->right() - edge, ends.right)) continue;
        place.group = i.id;
        dropIn(i.children, solved, p.x, *frame, emptyX, ends, place);
        return place;
    }
    dropIn(*items, solved, p.x, target, emptyX, ends, place);
    return place;
}

std::optional<ItemId> groupAt(const Arrangement& a, const Solved& solved, Point p) {
    std::optional<ItemId> found;
    const auto look = [&](const Items& items) {
        for (const Item& i : items) {
            if (i.type == ItemType::Group || i.type == ItemType::Space || i.type == ItemType::Divider) continue;
            const Rect* frame = frameOf(solved, i.id);
            if (!frame || distance(p.y, frame->y, frame->bottom()) > 0) continue;
            if (std::abs(p.x - frame->centre().x) < std::min(frame->w / 2, kMostGroupTarget) / 2) found = i.id;
        }
    };
    const Ends ends = endsOf(solved);
    if (p.x >= ends.left && p.x < ends.right) {
        for (const Row& row : a.rows) for (const Items& zone : row.zones) look(zone);
    }
    look(a.lead);
    look(a.trail);
    return found;
}

JL_COMPONENT_END
