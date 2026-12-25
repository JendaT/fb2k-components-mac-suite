//
//  Columns.h
//  foo_simplaylist_mac
//
//  Columns: the model, the built-in ones, what choosers and layouts do with them, and their JSON (the config keys columns,
//  rows_columns and custom_columns). ColumnDocuments.h has the rules for the stored documents, ColumnStore.h a launch's
//  reads and saves of them.
//
//  A layout holds its columns by pointer, because the header, the view and the layout share them: a width set through one
//  is the one that gets saved, and "the same column" is the same object.
//
//  Unit tested in tests/ColumnsTests.cpp and the component's Tests/ColumnDefinitionTests.mm.
//

#pragma once

#include "common/Json.h"

#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace columns {

enum class Alignment { Left, Center, Right };
enum class Kind { TitleFormat, QueuePosition };
// Only built-in ids get specialized typography or abbreviated values.
enum class Presentation { Default, Title, Credit, Duration, Number, Metadata, SampleRate, MusicalKey };
// Whose columns: List's, which Grid's open group draws too, or Rows'. Each has its own stored layout.
enum class Set { List, Rows };

// What a column's id starts with, and so what it is:
//   builtin.<key>   a template below, by its explicit key
//   sdk.<GUID>      a provider's column, by playlistColumnProvider::columnID
//   custom.<uuid>   a catalogue entry, whose id is stored in the catalogue
//   legacy.<name>   a stored entry nothing else claims
// Ids are permanent user data: never reuse or change one.
inline constexpr const char *kBuiltinPrefix = "builtin.";
inline constexpr const char *kSdkPrefix = "sdk.";
inline constexpr const char *kCustomPrefix = "custom.";
inline constexpr const char *kLegacyPrefix = "legacy.";

class Column {
public:
    Column() = default;
    Column(std::string name, std::string pattern, double width, Alignment alignment, bool stretch = false);

    // Stable id, stored as "id". Empty until something gives it one. See ColumnDocuments.h.
    const std::string &id() const { return m_id; }
    void setId(std::string id);
    // An id that says which column this is. legacy.<name> only repeats the name.
    bool hasOwnId() const;

    // Title formatting pattern
    const std::string &pattern() const { return m_pattern; }
    void setPattern(std::string pattern);
    // What the cells show, worked out from the pattern alone: a custom column using the queue position sentinel works like
    // the built-in one. Set with the pattern, so reading it per cell per frame costs no string compare.
    Kind kind() const { return m_kind; }

    // Resolved once per column, with the id, outside the scrolling and drawing path. Custom columns can have the same names
    // or patterns as built-ins and keep their text.
    Presentation presentation() const { return m_presentation; }
    const char *shortHeading() const { return m_shortHeading; }  // nullptr for none

    // Display only. The provider and the sort still see their original values. Nothing means the value as it is.
    std::optional<std::string> displayValue(std::string_view value) const;
    // The same as Rows draws it: a built-in column's missing value ("?") is blank there, where List has "–" or "?".
    // Another column's "?" is what its pattern gave, and stays.
    std::optional<std::string> rowsDisplayValue(std::string_view value) const;

    std::string name;    // displayed in the header
    double width = 100;  // current width in points
    Alignment alignment = Alignment::Left;
    bool stretch = false;  // whether it should expand to fill available space
    // Kept in the layout but not shown, for one whose provider isn't there now. Worked out at load and never stored.
    bool hidden = false;
    // The stored entry as it was read, so fields this build doesn't know survive a save (1.6.x's clickable among them). Set
    // by the parser, kept by a copy, and read only by the encoder, where the known fields win. A column made here has none,
    // and so does one going into the other document: a catalogue entry's fields stay in the catalogue, a layout entry's in
    // the layout.
    Json stored;

private:
    std::string m_id, m_pattern;
    Kind m_kind = Kind::TitleFormat;
    Presentation m_presentation = Presentation::Default;
    const char *m_shortHeading = nullptr;
};

using ColumnPtr = std::shared_ptr<Column>;
using Columns = std::vector<ColumnPtr>;

ColumnPtr copied(const ColumnPtr &column);
Alignment alignmentFromText(std::string_view text);  // without regard to case; Left for anything else
const char *alignmentText(Alignment alignment);

// Built-in columns, new ones at each call. Those that other components provide come from fb2k/ColumnProviders.h.
Columns templates();
// What List shows with nothing stored (ConfigDefaults.h).
Columns defaultListColumns();
// What Rows shows before anyone has chosen: Duration alone, with the pattern that leaves a stream's length out. Worked out
// here and never written as such.
Columns defaultRowsColumns();

// Whether any of these shows the queue position: a queue change then leaves what's been formatted stale.
bool showsQueuePosition(const Columns &columns);
// Whether Rows gives these the width of their text: Duration alone. Any other set has a slot of the stored width for each
// column (RowsBand.h).
bool rowsSizesToText(const Columns &columns);
// Playing, Title and Artist, which Rows draws in every row's text block and so doesn't take as columns.
bool rowsAlwaysShows(const Column &column);
Columns rowsAlwaysShownColumns();  // the three, in that order

// The columns a panel draws: a stored layout less its hidden ones. The same objects.
Columns shown(const Columns &layout);
// Move a column to just before another, nullptr for the end. Everything else, hidden columns among it, keeps its place.
// Nothing if moved isn't in the layout, or before is moved.
std::optional<Columns> moving(const Columns &layout, const ColumnPtr &moved, const ColumnPtr &before);

// What a set's chooser offers, in order: the built-in columns, those of other components, the custom ones. Rows' has none
// that its rows always show, and its Duration has defaultRowsColumns' pattern.
Columns chooserItems(Set set, const Columns &components, const Columns &custom);
// Which of the shown columns a column chooser item stands for: one with its id, so two columns of one name are separate.
// Failing that, a column with no id to go by (legacy.*, or none at all) belongs to the first item of its name, so it can
// still be taken off from the menu. Hidden columns aren't anything's.
std::optional<std::size_t> indexForChooserItem(const ColumnPtr &item, const Columns &columns, const Columns &items);
// Whether the menu may toggle that item: anything but taking off the last column a panel shows. List's with nothing shown
// can't be saved (saveLayout in ColumnDocuments.h).
bool canToggle(const ColumnPtr &item, const Columns &columns, const Columns &items);
// A set's layout with one of its chooser's items, or one of its own shown columns, taken on or off: the header menu's choice
// and the Columns page's check alike. Off takes out the column it stands for; on adds a copy after the others, with none of a
// catalogue entry's fields from a later version. Nothing for the last column List shows, which stays.
std::optional<Columns> toggling(const Columns &layout, const ColumnPtr &item, const Columns &items, Set set);
// Where a column read earlier is among these, read since: by its id, or, with none that says which column it is, by name and
// pattern, among those with no id either and then among the rest, as a save in between gives every entry one.
std::optional<std::size_t> indexOf(const Column &column, const Columns &columns);

// Strips the legacy "$if(%isplaying%,>,)" pattern from Playing columns, now that the view draws the indicator itself. Nothing
// if no column needed it.
std::optional<Columns> withoutLegacyPlayingPattern(const Columns &columns);
// The built-in Key column stored with the pattern it had up to 2.0.1, which found no key in an MP3: given today's
// (TagEdit::kKeyPattern). By its id, or its name in a layout from before ids. Any other pattern, and a custom column, is the
// user's. Nothing if no column needed it.
std::optional<Columns> withTodaysKeyPattern(const Columns &columns);

// What a stored document says. No columns for corrupt or unusable text, a document with entries and none of them usable
// included; an empty list for a real empty one. Entries with wrong types are skipped: rewriting the document from the result
// loses them.
struct Parsed {
    std::optional<Columns> columns;
    std::size_t skipped = 0;
};
Parsed parse(std::string_view json);

// Over the stored document, so a later version's fields survive this build's save, as group_presets' do:
//   - Each entry starts from its column's stored fields, and the known fields always win: name, pattern, width and alignment
//     are written; auto_resize only when on and id only when there is one, and either is taken out when not, even if the
//     stored entry had it.
//   - The root starts from the stored one's, and "columns" is this build's. "schema" is the higher of the stored one and this
//     build's, so a later version's number stays.
//   - A stored root that doesn't parse or isn't an object keeps nothing, and a "schema" that isn't a number counts as absent.
// Keys are written sorted, so the same columns over the same document give the same bytes however either was put together.
// 1.6.x reads "columns" and each entry's named fields only, so it reads what this writes the same.
std::string write(const Columns &columns, std::string_view storedJson = {});

}  // namespace columns
JL_COMPONENT_END
