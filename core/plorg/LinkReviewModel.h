//
//  LinkReviewModel.h
//  foo_plorg
//
//  The window that shows what updating linked playlists would change, and
//  asks: a list of links, and the changes of the selected one.
//

#pragma once

#include "common/Executor.h"
#include "plorg/LinkModel.h"

#include <cstddef>
#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

namespace review_window {

inline constexpr Size kSize = {860, 500}, kMinSize = {640, 340};
inline constexpr double kListWidth = 260, kMinListWidth = 180, kMinDetailsWidth = 435;
inline constexpr const char *kTitle = "Review Changes";
inline constexpr const char *kList = "Linked playlists", *kLines = "Changes", *kWarning = "Warning";  // for a screen reader, as kModes
inline constexpr const char *kModes = "What to do";
inline constexpr const char *kOrder = "Order:", *kOrderTip = "The tracks were put in another order on both sides.";
inline constexpr const char *kNoChanges = "No changes.";
inline constexpr const char *kSkip = "Skip", *kSkipTip = "Leaves this playlist alone until it changes again on one of the sides.";
inline constexpr const char *kUpdate = "Update", *kUpdateTip = "Updates the ticked playlists.";

inline constexpr const char *kSide = "side", *kKind = "kind", *kTrack = "track", *kReason = "reason";
inline constexpr ListColumn kColumns[] = {{kSide, "Where", 84, 80, ListColumn::Sizing::User},
                                          {kKind, "Change", 92, 80, ListColumn::Sizing::User},
                                          {kTrack, "Track", 220, 80},
                                          {kReason, "Reason", 160, 80}};

} // namespace review_window

// Main thread only.
class LinkReviewModel {
public:
    // changed: everything is to be shown anew. The setters don't call it: after them only the row of that link, its
    // details and the buttons are another.
    LinkReviewModel(PlaylistLinks &links, std::function<void()> changed) : links_(links), changed_(std::move(changed)) {}

    // linkId: the link to show, although there may be nothing to decide. wasOpen: the window.
    void open(const std::optional<std::string> &linkId, bool wasOpen);
    void linksChanged(bool open);
    void closed();

    // The list
    enum class Icon { None, Link, Done, Clock, Warning };
    struct Row {
        std::string name, detail, toolTip;
        bool canTick = false, ticked = false;
        std::string tickLabel;                 // for a screen reader
        Icon icon = Icon::None;                // where the tick would be
    };
    size_t count() const { return items_.size(); }
    Row row(size_t index);
    std::optional<size_t> selected() const { return selected_; }
    void select(size_t index);
    std::string whyNothing();                  // in place of an empty list
    bool busy() const { return busy_; }        // an update runs

    // The selected link
    struct Details {
        std::string name, path, notes;
        std::optional<std::string> warning;
        bool undecided = false;                // the modes show
        bool canDecide = false, askOrder = false;
        std::vector<std::pair<LinkMode, std::string>> modes;
        std::vector<std::pair<LinkOrder, std::string>> orders;
        LinkMode mode = LinkMode::Merge;
        LinkOrder order = LinkOrder::Remote;
        LinkLines lines;                       // the same pointer as long as nothing in it changed
        bool reasons = false;                  // a line has one
        bool noChanges = false;
        std::string remoteName;
    };
    Details details();
    struct Buttons {
        bool skip = false, update = false;
        std::string later;
    };
    Buttons buttons() const;

    void setTicked(size_t index, bool on);
    bool toggleSelected();                     // false: it can't be ticked
    void setMode(LinkMode mode);
    void setOrder(LinkOrder order);
    void skip();
    void update();                             // the ticked ones

private:
    // One link in the window.
    struct Item {
        LinkInfo link;
        LinkReviewPtr review;                  // none: nothing to decide
        bool ticked = false;                   // the user's, as the next two
        LinkMode mode = LinkMode::Merge;
        LinkOrder order = LinkOrder::Remote;   // with an order conflict
        bool updating = false;                 // of the last update, as the result
        std::optional<LinkResult> result;

        void take(const LinkReviewPtr &review);
        void decisionChanged();
        const LinkPreview *preview();
        std::optional<std::string> message() const;  // besides the changes

    private:
        std::optional<LinkPreview> preview_;
    };
    Item *current() { return selected_ ? &items_[*selected_] : nullptr; }
    void takeReviews(const std::optional<std::string> &show = std::nullopt);
    void refresh(const std::optional<std::string> &show = std::nullopt);
    void selectLink(const std::string &linkId);
    void updated(const std::vector<LinkResult> &results);

    PlaylistLinks &links_;
    std::function<void()> changed_;
    std::vector<Item> items_;
    std::optional<size_t> selected_;
    std::string shown_;                        // the link of the details
    std::optional<std::string> wanted_;        // shown although there may be nothing to decide
    bool busy_ = false;
    LifeToken life_;
};

std::string_view kindText(LinkRow::Kind kind);

JL_COMPONENT_END
