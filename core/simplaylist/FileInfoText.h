//
//  FileInfoText.h
//  foo_simplaylist_mac
//
//  File Info's text as one document for a read-only, selectable text control, what copying a part of it gives, where the
//  panel's parts are, and its context menu (display-profiles design B.5):
//  - A section is a title and its rows. A row is a name, a tab and its values; the values line up at one column through all
//    sections. A value's further lines (several values, a value's own line breaks) are U+2028 in the row's paragraph, so
//    they start under the value column (ParagraphLook::indent) and not under the name.
//  - A value longer than kShownValueLimit is cut and says how much is missing. Copy puts the whole value in the place of
//    whatever part of it is selected, once.
//  Offsets count UTF-16 units, as the text controls of both systems do.
//
//  Tested by tests/FileInfoTextTests.cpp.
//

#pragma once

#include "FileInfoModel.h"
#include "common/Drawing.h"
#include "common/Input.h"
#include "common/UiMetrics.h"

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace fileinfo {

// display_size as stored: 0 compact, 1 normal, 2 large; what lies outside is the nearest of them.
ui::SizeVariant sizeVariantOf(int64_t stored);

struct TextRange {
    size_t at = 0, length = 0;
    size_t end() const { return at + length; }
    bool operator==(const TextRange &) const = default;
};

enum class RunKind { Notice, Title, Name, Value, More };  // More: "(N more characters)" after a cut value

// indent: the tab stop, and where the paragraph's further lines start; 0 for a paragraph without a tab.
struct ParagraphLook {
    double before = 0, after = 0, indent = 0;
    bool operator==(const ParagraphLook &) const = default;
};

struct TextRun {
    RunKind kind = RunKind::Value;
    TextRange range;
    ParagraphLook paragraph;
};

struct CutValue {
    TextRange range;    // what shows of it, with the text that says how much is missing
    std::string whole;
};

struct FileInfoText {
    std::string text;           // no line break at the end
    std::vector<TextRun> runs;  // in order, without gaps; none is empty
    std::vector<CutValue> cuts;

    // What Copy gives for the selected parts: a line for each, line separators as line breaks. "" with nothing selected.
    std::string copied(std::span<const TextRange> selected) const;
};

FileInfoText fileInfoText(const FileInfoView &view, ui::SizeVariant size, TextMeasurer &measurer);

Font fontOf(RunKind kind, ui::SizeVariant size);
Role colourOf(RunKind kind);
// The caption, and the empty state's text, which is centred: both in Role::SecondaryText.
Font captionFont(ui::SizeVariant size);
Font emptyTextFont();

// --- The parts: a top row with the caption and two buttons, a line, the text; or the empty state's text alone ---

inline constexpr double kSidePad = 10;     // the text's, too
inline constexpr double kTextTopPad = 8;   // above and below the text
inline constexpr double kButtonSide = 22;

struct PartsShown {
    bool topRow = false;     // the caption, the buttons and the line under them
    bool text = false;
    bool emptyText = false;
    bool copyAll = false;    // enabled
    bool showFile = false;   // enabled, in the menu too
};
// wantsTopRow: jl_chrome lets it show (showsHeader).
PartsShown partsShown(const FileInfoView &view, bool wantsTopRow);

struct PartPlaces {
    Rect topRow, caption, copyAll, showFile, separator, text, emptyText;
};
double emptyTextWidth(double width);
// captionHeight: the caption's line. emptyTextHeight: the empty state's text, wrapped at emptyTextWidth.
PartPlaces placeParts(Size panel, ui::SizeVariant size, bool topRow, double captionHeight, double emptyTextHeight);

// --- The context menu ---

enum class Action : int { Copy = 1, CopyAll, CopyPath, ShowFile };

inline constexpr const char *kCopyAllTitle = "Copy All";
inline constexpr const char *kShowInFinderTitle = "Show in Finder";

// showFileTitle: the system's file manager by its name.
std::vector<MenuItem> contextMenu(bool textSelected, bool canShowFile, std::string_view showFileTitle = kShowInFinderTitle);

}  // namespace fileinfo
JL_COMPONENT_END
