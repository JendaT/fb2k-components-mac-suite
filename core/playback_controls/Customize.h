#pragma once
#include <span>
#include "playback_controls/ArrangementEditor.h"
#include "playback_controls/MenuCommands.h"

// What stands beside a panel while its arrangement is edited: the palette of what can be added, and the inspector with the
// settings of the selected item. Main thread.
JL_COMPONENT_BEGIN(playback_controls)

struct PaletteEntry {
    enum class Does { AddItem, AddRow, PickCommand };
    std::string title, symbol;                                 // some have only a title
    std::optional<Item> item;                                  // AddItem
    Does does = Does::AddItem;
};
struct PaletteSection {
    std::string title;
    std::vector<PaletteEntry> entries;
};
// The selectors are those of Selectors::list().
std::vector<PaletteSection> palette(const std::vector<std::pair<Uuid, std::string>>& selectors);

// An item while it is dragged from the palette.
std::string textOf(const Item& item);
std::optional<Item> itemOf(std::string_view text);

struct FieldValue {
    double number = 0;                                         // Choice: the index. Toggle: 0 or 1
    std::string text;
};
struct Field {
    enum class Kind { Choice, Number, Toggle, Text, Symbol, Format } kind;   // Symbol: a name of SF Symbols. Format: title formatting
    std::string label;
    FieldValue value;
    std::vector<std::string> choices;
    double low = 0, high = 0;                                  // Number: whole ones, and what is out of range is limited
    std::string usual;                                         // Symbol: the one that an empty text stands for
    // For the editor that the field was made from, until its next change. A wrong symbol or format has to be refused before.
    std::function<Status(ArrangementEditor&, const FieldValue&)> set;
};
std::string inspectorTitle(const ArrangementEditor& editor);
std::vector<Field> inspector(const ArrangementEditor& editor);   // of the whole arrangement if nothing is selected
bool isGroupSelected(const ArrangementEditor& editor);
std::optional<std::size_t> emptyRow(const Arrangement& a);     // the last one that could go. One with only spaces shows nothing either

// To choose from. All are in macOS 12.
std::span<const char* const> symbols();
std::string detailOf(const CommandEntry& entry);               // the line below its path in the list

std::string sharedNote(const Arrangement& a);                  // whom a change concerns

struct Unplaced { ItemId id; std::string title; };
struct NotShown {
    std::vector<Unplaced> noRoom;
    std::vector<Unplaced> spaces;                              // that show only beside a control that shows
    std::vector<Unplaced> unknown;                             // from a newer version
};
NotShown notShown(const Arrangement& a, const Solved& solved);

constexpr const char* kCustomize = "Customize Controls";
constexpr const char* kCustomizeHelp = "Drag controls into the panel. Drag one out to remove it. Drop one on another to group them. "
                                       "Drop a cover at an end to put it beside all rows.";
constexpr const char* kPickCommand = "Menu Command...";
constexpr const char* kSearchCommands = "Search menu commands";
constexpr const char* kNoCommands = "No menu command found";
constexpr const char* kSymbolName = "Symbol name";
constexpr const char* kUsualSymbol = "Default";
constexpr const char* kNoRoom = "No room at this size";
constexpr const char* kHiddenSpaces = "Hidden spaces";
constexpr const char* kUnknownItems = "Not available";
constexpr const char* kWrongFormat = "This title format has an error.";
constexpr const char* kWrongSymbol = "There is no symbol with this name.";

JL_COMPONENT_END
