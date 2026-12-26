//
//  SearchStrip.h
//  foo_simplaylist_mac
//
//  The search element's strip (unified-search design 2.3, 3.5): a line per source, then at most one notice, each with an
//  optional button at its right end; a prompt, whose text wraps and whose one or two buttons are on a row under it, the
//  first at the right; a spinner and the search view's three style icons at the right end of the first line. What its lines
//  look like, where everything is, what a click means and the right-click menu.
//
//  The sizes of texts and controls are the window's (SearchStripControls). Points, y down. Tested by tests/SearchStripTests.cpp.
//

#pragma once

#include "SearchElementPolicy.h"
#include "common/Drawing.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

struct SearchStripLine {
    std::string text;
    std::string action;        // a button's title; "" none
    int64_t tag = 0;           // a source's number, or below 0 for what isn't a source's
    std::string secondAction;  // a prompt's second button; "" none
    int64_t secondTag = 0;
    bool prompt = false;
    bool lit = false;          // the source that Return shows, among several (S46)
    std::string toolTip;
};

struct SearchStripControls {
    virtual ~SearchStripControls() = default;
    virtual Size button(size_t line, bool second) = 0;
    virtual double textHeight(size_t line) = 0;                    // of a line that doesn't wrap
    virtual double promptHeight(size_t line, double width) = 0;    // wrapped at width, never below 1
    virtual Size styleIcons() = 0;
};

struct SearchStripPlaces {
    struct Line {
        Rect text;
        std::optional<Rect> button, secondButton;
        std::optional<Rect> toolTip;  // where the line's tooltip shows
    };
    std::vector<Line> lines;
    Rect spinner, styleIcons;  // also while they are hidden
};

struct SearchStrip {
    std::vector<SearchStripLine> lines;
    bool spinning = false;
    bool styleIcons = false;  // shown

    double heightFor(double width, SearchStripControls &controls) const;  // 0 with no lines
    SearchStripPlaces place(double width, SearchStripControls &controls) const;
    std::optional<size_t> lineAt(Point point, double width, SearchStripControls &controls) const;
    // The source a click there marks, outside the controls: none on a notice or a prompt.
    std::optional<int64_t> sourceAt(Point point, double width, SearchStripControls &controls) const;
    std::optional<Rect> border(Size size) const;  // the line under the strip, where it has one
    // The lit line for a screen reader: without its Return sign, or with "Return" for one inside. None lit: nothing.
    std::optional<std::string> litLineSpoken() const;

    static bool hasButton(const SearchStripLine &line) { return !line.action.empty(); }
    static bool hasSecondButton(const SearchStripLine &line) { return line.prompt && !line.secondAction.empty(); }
    static Font fontOf(const SearchStripLine &line);
    static Font buttonFont() { return fontOf({}); }
    static Role colourOf(const SearchStripLine &line) { return line.lit ? Role::Text : Role::SecondaryText; }

private:
    double heightOf(size_t line, double width, SearchStripControls &controls) const;
    double promptWidth(size_t line, double width, SearchStripControls &controls) const;
    double iconsRoom(SearchStripControls &controls) const;
};

// The style icons, by DisplayStyle's number.
struct SearchStyleIcon {
    const char *name;
    const char *toolTip;
};
inline constexpr SearchStyleIcon kSearchStyleIcons[] = {
    {"List", "Show the search view as List"},
    {"Rows", "Show the search view as Rows"},
    {"Grid", "Show the search view as Grid"},
};
inline constexpr int64_t kSearchStyleIconCount = 3;
// The icon that is lit for a style, none for a number that is no style.
std::optional<int64_t> searchStyleIconOf(int64_t style);

// --- The right-click menu (S43, K5) ---

enum class SearchStripCommand : int { None = 0, Preview, Instant, SplitLocal, Preferences };

struct SearchStripMenuItem {
    SearchStripCommand command = SearchStripCommand::None;  // None: a separator
    std::string title;
    std::string toolTip;
    bool checked = false;
};
std::vector<SearchStripMenuItem> searchStripMenu(SearchMode mode, bool splitLocal);

JL_COMPONENT_END
