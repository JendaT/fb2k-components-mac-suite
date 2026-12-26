#pragma once
#include "common/Executor.h"
#include "common/Input.h"
#include "simplaylist/DisplayStyleOptions.h"
JL_COMPONENT_BEGIN(simplaylist)

// The Display Style menu (p6-design 2.7, D180): its items, and the live preview while it's open (Y14, D179).

inline constexpr const char* kStyleMenuTitle = "Display Style";
inline constexpr const char* kStyleMenuLayoutTitle = "Set by the layout";
inline constexpr const char* kStyleMenuSameAsTitle = "Same as Playlists";
inline constexpr const char* kStyleMenuAlbumColorsTitle = "Album Colors (Experimental)";

struct StyleMenuFacts {
    std::optional<SimPlaylistSettings> settings;                   // the check marks go by them. None: no panel to choose for
    std::optional<DisplayStyle> layoutStyle;                       // the style the panel's layout fixes (jl_style, D221)
    std::string kindTitle;                                         // a linked playlist's or the search view's (display-profiles A.5), empty for any other
    bool kindFollowsPlaylists = false;
};
// jl_style's value as a style, none for one that isn't.
std::optional<DisplayStyle> layoutStyleOf(std::int64_t value);

// The ids, in the track menu's too: a choice's, which is its index in kDisplayStyleChoices or
// kStyleChoiceSameAsPlaylists, and the album colors toggle's.
inline constexpr int kStyleChoiceId = 0x300, kAlbumColorsId = 0x3ff;
std::optional<std::int64_t> styleChoiceOf(int id);                 // such an item is indented under its title
std::vector<MenuItem> styleMenu(const StyleMenuFacts& facts);

// What the open menu asks of its panel: an option rested on is shown, and gone again when the menu closes without a
// choice. Nothing is asked where the layout fixes the style. Main thread only.
class StyleMenuPreview {
public:
    struct Panel {
        virtual ~Panel() = default;
        virtual bool styleFixed() = 0;                             // by the layout, asked each time
        virtual void beginPreview() = 0;                           // or carries on with the one under way
        virtual void preview(std::int64_t choice) = 0;             // -1: the settings as stored
        virtual void revertPreview() = 0;
        virtual void endPreview() = 0;
    };
    // Runs the task on the main thread, also while the menu is open: Executor's after with WhileTracking::Fire.
    using After = std::function<TimerToken(Millis delay, Task task)>;
    static constexpr Millis kDelay{80};                            // how long the pointer rests on an option first

    StyleMenuPreview(Panel& panel, After after) : panel_(panel), after_(std::move(after)) {}

    void menuOpened();
    void highlighted(std::int64_t choice);                         // -1 for anything that is no choice
    void menuClosed();
    // The call that showed the menu is over: the panel's session ends a turn later, after the revert.
    void menuReturned();
    void choiceTaken();                                            // before the panel stores it
    void albumColorsTaken();                                       // the revert still comes, and finds them as stored
    bool flush();                                                  // the preview that waits, now. Whether one did

private:
    void previewWaiting();

    Panel& panel_;
    After after_;
    std::optional<std::int64_t> waiting_;
    TimerToken previewTimer_, revertTimer_, endTimer_;
};
JL_COMPONENT_END
