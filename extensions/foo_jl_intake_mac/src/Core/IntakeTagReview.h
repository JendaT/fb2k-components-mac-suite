//
//  IntakeTagReview.h
//  foo_jl_intake
//
//  The tag review window's model (tag plan Part 1 step 2, "The window",
//  "The choices file"; doc 03 v1.3 "Tag command data"). Core: Foundation
//  for the JSON only, no AppKit, no SDK.
//
//  Input: the `data` of `tags --json` (an array, one entry per release; the
//  window takes the entry it addressed, more than one match is an error)
//  and of `tag-apply --json` (one object). Unknown keys are ignored; the
//  open vocabularies (reasons, issues, not_writable and skipped reasons)
//  are shown as given when unknown. `hint` is the only closed set.
//
//  Layout (tagGroups, tagColumns):
//   - groups: Album (ALBUM, ALBUMARTIST, DATE, LABEL, CATALOGNUMBER, and any
//     album field a later CLI adds), one group per track (`disc.track
//     title`: TITLE, ARTIST, TRACKNUMBER, DISCNUMBER, and any later track
//     field), and IDs last, collapsed: MUSICBRAINZ_ALBUMID,
//     DISCOGS_RELEASE_ID, then one MUSICBRAINZ_TRACKID row per track
//     labelled like its group. Above 30 tracks the track groups start
//     collapsed.
//   - columns: Field, Current ("Tidal" when the current source's label is
//     tidal), MusicBrainz, Discogs, Spelling list, New value; a source
//     column is hidden when the reply lists no such source.
//
//  Picks: one per (path, field), "" the path of an album field. A pick is
//  a candidate's value (per cell, per column, or from a Pick all better
//  dry run), a typed value (source user, split on "; " for ARTIST and
//  ALBUMARTIST only; empty removes the field), or none (Current clicked).
//  Each remembers the current and source values it was made against.
//
//  Album ID fields (question 2 as recommended, 2026-12-09): the CLI fills
//  album IDs only into files that have none, in every form, and a typed ID
//  still overwrites. So album ID candidates are offered as the reply gives
//  them, and an album ID pick is an album change like any other: its
//  `expect` covers every file.
//
//  Replies merge, never replace (TagReviewModel::merge):
//   - an applied pick (stored or written as is) is kept only while the
//     reply's stored choices, not yet written, hold the same change;
//     otherwise it is dropped: written, cleared or replaced;
//   - every other pick is kept by (path, field). A pick whose row is gone,
//     whose file no longer takes writes, whose current value or source
//     value changed or disappeared is marked (TagPickCheck), never pointed
//     at another value. A Reopen after a placement marks every one. A mark
//     stays until the row is picked again;
//   - stored choices not yet written become applied picks; stale ones are
//     marked. A stored change the user un-picked (Current clicked) is not
//     brought back while it stays stored, and counts as unapplied.
//  File paths are relative to the release and stay the same across
//  placement, so picks survive it.
//
//  The choices file (choicesFile): `files_from` as the last reply gave it,
//  `releases` as shown, the picks as changes with `expect` the current
//  value shown (a track's string list; an album's `[{value, paths}]` list,
//  covering every file). Picks on a gone row or a file that takes no
//  writes are left out and counted.
//
//  Thread-safety: none. Parse on any queue (each parse adds its own
//  autorelease pool), then hand the result to the main thread, which owns
//  the TagReviewModel.
//

#pragma once

#import <Foundation/Foundation.h>

#include <cstddef>
#include <map>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "IntakeNames.h"
#include "common/Json.h"

NS_ASSUME_NONNULL_BEGIN

namespace intake JL_HIDDEN {

using TagValue = std::vector<std::string>;

// --- vocabulary ---

enum class TagSource { Current, Mb, Discogs, Canonical, User, Undo, Unknown };
enum class TagHint { Better, Worse, Neutral, Different, Unknown };
enum class TagHintColour { Green, Red, Grey, Orange, None };
enum class TagAlignment { Full, Partial, None };
enum class TagFilesFrom { Income, Library, Unknown };

const char *tagSourceKey(TagSource source);       // "mb", "discogs", "canonical", "user", ...
TagSource tagSourceFromKey(std::string_view key); // Unknown for anything else
const char *tagSourceTitle(TagSource source);     // "MusicBrainz", "Discogs", "Spelling list", "Typed", ...
const char *tagHintWord(TagHint hint);            // "better", "worse", "neutral", "different", ""
TagHintColour tagHintColour(TagHint hint);

// One field's values shown as one string: the list joined with "; ".
std::string tagValueText(const TagValue &value);
// A typed value: split on "; " for ARTIST and ALBUMARTIST, one value
// otherwise; empty text is a removal ([]).
TagValue tagTypedValue(std::string_view field, std::string_view text);
bool tagIsArtistField(std::string_view field);
bool tagIsAlbumField(std::string_view field);  // the 7 album fields of doc 03 v1.3

// Phrases. Known values get words; an unknown one is returned as given.
std::string tagReasonText(std::string_view reason);         // the 23 REASONS
std::string tagIssueText(std::string_view issue);           // `tags` entry issues
std::string tagNotWritableText(std::string_view reason);    // not_writable[].reason
std::string tagSkippedText(std::string_view reason);        // tag-apply skipped[].reason
extern const char *const kTagFixesCaseNeutralTip;
extern const char *const kTagStaleChoicesLine;

// --- the `tags` reply ---

struct TagCandidate {
    TagSource source = TagSource::Unknown;
    std::string sourceKey;  // as given
    TagValue value;
    TagHint hint = TagHint::Unknown;
    std::string hintRaw;
    std::vector<std::string> reasons;
    std::vector<TagSource> agree;  // every source with this value, itself included
};

struct TagCurrentGroup {
    TagValue value;
    std::vector<std::string> paths;
    bool operator==(const TagCurrentGroup &o) const { return value == o.value && paths == o.paths; }
};

// One field of the album ("" path) or of one track.
struct TagFieldRow {
    std::string field;
    std::string alias;                     // empty when null
    std::string path;                      // "" for an album field
    std::vector<TagCurrentGroup> current;  // album: as given; track: one group naming its file
    std::vector<TagCandidate> candidates;
    bool writable = true;                  // track rows: the file takes writes

    bool album() const { return path.empty(); }
    const TagCandidate *_Nullable candidate(TagSource source) const;
};

struct TagTrack {
    std::string path;
    int disc = 0;   // 0: null
    int track = 0;  // 0: null
    bool writable = true;
    std::string notWritableReason;
    std::vector<TagFieldRow> fields;
    const TagFieldRow *_Nullable field(std::string_view name) const;
};

struct TagAlternative {
    std::string releaseId, title, date, country, format, catno;
    bool hasDistance = false;
    double distance = 0;
    int trackCount = -1;  // -1: null
};

struct TagSourceRelease {
    bool present = false;
    std::string releaseId;  // empty: a search found hits but took none
    bool hasDistance = false;
    double distance = 0;
    bool search = false;    // mb: the release is a search hit
    std::vector<TagAlternative> alternatives;
};

struct TagUndoRecord {
    std::string undoId, ts, state;
    int tagChanges = 0;
};

struct TagStoredChange {
    std::string path;  // "" for an album change
    std::string field;
    TagSource source = TagSource::Unknown;
    TagValue value;
};

struct TagStoredChoices {
    bool present = false;
    bool stale = false;
    bool written = false;  // applied_at set: execute wrote them
    std::string by, madeAt, appliedAt, releaseMb, releaseDiscogs;
    std::vector<TagStoredChange> changes;
};

struct TagRelease {
    std::string id, rootPath, releaseDir, status;  // empty where null
    TagFilesFrom filesFrom = TagFilesFrom::Unknown;
    std::string filesFromRaw;
    bool tidal = false;
    TagSourceRelease mb, discogs;
    bool canonical = false;
    TagAlignment mbAlignment = TagAlignment::None;
    TagAlignment discogsAlignment = TagAlignment::None;
    std::vector<TagFieldRow> album;
    std::vector<TagTrack> tracks;
    std::vector<std::pair<std::string, std::string>> notWritable;  // (path, reason)
    TagStoredChoices choices;
    std::vector<TagUndoRecord> undo;
    std::vector<std::string> issues;
    bool recoveryPending = false;
    bool writeInProgress = false;

    const TagFieldRow *_Nullable row(std::string_view path, std::string_view field) const;
    const TagTrack *_Nullable trackAt(std::string_view path) const;
};

// Which entry of the array to take: by id when set, else by release dir
// (an entry whose release_dir matches; failing that, the only entry).
struct TagReleaseRef {
    std::string id;
    std::string releaseDir;
};

struct TagsParseResult {
    bool ok = false;
    std::string error;
    TagRelease release;
    size_t skipped = 0;  // malformed candidates, rows or records left out
};

TagsParseResult parseTagsReply(const Json &data, const TagReleaseRef &want);

// --- the `tag-apply` reply ---

struct TagApplyRow {
    std::string path;  // empty with pathNull
    bool pathNull = false;
    std::string field, scope, source, reason;
    TagValue before, after;
};

struct TagApplyReply {
    bool ok = false;
    std::string error;
    std::string id, rootPath, releaseDir, mode, recovered, undoId;
    std::vector<TagApplyRow> applied, skipped;
    bool hasTargetPath = false;
    std::string targetBefore, targetAfter;
    std::vector<std::string> replacedSpellings;
    std::vector<std::string> issues;
};

TagApplyReply parseTagApplyReply(const Json &data);

// --- layout and cells ---

enum class TagGroupKind { Album, Track, Ids };

struct TagRowRef {
    std::string path;   // "" for an album field
    std::string field;
    std::string label;  // the Field column: the field, or a track label in the IDs group
};

struct TagGroup {
    TagGroupKind kind = TagGroupKind::Album;
    std::string title;
    std::string trackPath;  // Track groups
    bool collapsed = false;
    std::vector<TagRowRef> rows;
};

struct TagColumns {
    std::string currentTitle;  // "Current" or "Tidal"
    bool mb = false, discogs = false, canonical = false;
};

inline constexpr size_t kTagCollapseTracksAbove = 30;
inline constexpr size_t kTagUndoMenuMax = 20;

std::vector<TagGroup> tagGroups(const TagRelease &release);
TagColumns tagColumns(const TagRelease &release);
std::string tagTrackLabel(const TagTrack &track);  // "1.03  Title", "03  Title", or the file name

struct TagCurrentCell {
    std::string text;     // the value, or "3 values"
    std::string tooltip;  // a mixed album field: each value with its files
    bool mixed = false;
};
TagCurrentCell tagCurrentCell(const TagFieldRow &row);

// One value of a mixed album field and the files that have it: a line
// under the field's row when it is expanded.
struct TagCurrentLine {
    std::string text;     // the value, "(empty)" for none
    std::string files;    // "01 One.wav", or "2 files: 01 One.wav, 02 Two.wav"
    std::string tooltip;  // the files, one per line
};
std::vector<TagCurrentLine> tagCurrentLines(const TagFieldRow &row);  // empty when the files agree

struct TagCandidateCell {
    bool present = false;   // false: no candidate (an unaligned track among them)
    bool pickable = false;  // present on a writable row
    std::string text;
    TagHint hint = TagHint::Unknown;
    std::string hintWord;
    TagHintColour colour = TagHintColour::None;
    std::string tooltip;    // the reasons in words; the fixes_case and agreement lines
    bool othersAgree = false;
    std::string accessibilityLabel;
};
TagCandidateCell tagCandidateCell(const TagFieldRow &row, TagSource source);

// Header lines.
std::string tagReleaseTitle(const TagRelease &release);  // "Artist – Album"
std::string tagFilesFromLine(const TagRelease &release);
std::string tagSourceLine(const TagRelease &release, TagSource source);  // "" when absent
std::string tagAlternativeLabel(const TagAlternative &alternative);
std::vector<std::string> tagIssueLines(const TagRelease &release);  // issues, then the stale line
std::vector<TagUndoRecord> tagUndoMenu(const TagRelease &release);  // done records, newest first, at most 20
std::string tagUndoLabel(const TagUndoRecord &record);

// --- picks ---

enum class TagPickCheck { None, CurrentChanged, SourceChanged, SourceGone, RowGone, NotWritable, Placed, StaleChoices };

struct TagPick {
    std::string path;  // "" for an album field
    std::string field;
    TagSource source = TagSource::User;  // Mb, Discogs, Canonical or User
    TagValue value;
    TagHint hint = TagHint::Unknown;     // the candidate's when picked; Unknown for a typed value
    bool applied = false;                // stored or written as is
    TagPickCheck check = TagPickCheck::None;
    std::vector<TagCurrentGroup> seenCurrent;
    bool hadSourceValue = false;
    TagValue seenSourceValue;
};

struct TagNewValueCell {
    std::string text;      // the value, "(removed)", or "" without a pick
    bool warning = false;  // a worse or different pick
    bool check = false;    // marked by a merge
    std::string tooltip;
};
TagNewValueCell tagNewValueCell(const TagPick *_Nullable pick);
std::string tagPickCheckText(const TagPick &pick);

enum class TagPickStatus { Ok, NoSuchRow, NotWritable, NoCandidate, Disabled };

struct TagColumnPlan {
    TagSource source = TagSource::Unknown;
    std::string field;
    std::vector<std::string> paths;    // the tracks it picks
    std::vector<std::string> leftOut;  // track labels the source did not match
    bool asksFirst = false;            // the source's alignment is not full
    std::string title;                 // "Use Discogs for TITLE on all tracks"
};

struct TagAllBetterResult {
    size_t added = 0;
    size_t alreadyPicked = 0;
    size_t notFolded = 0;  // album fields whose per-file rows disagreed
    std::vector<TagApplyRow> listed;  // skipped `ambiguous` and `weak_match` rows
};
// "Picked 2 better values (1 row already picked kept as it is)".
std::string tagAllBetterLine(const TagAllBetterResult &result);

struct TagMergeSummary {
    size_t kept = 0, dropped = 0, marked = 0, added = 0;
};

struct TagCounts {
    size_t picked = 0;  // picks sent with the choices file
    size_t worse = 0, different = 0, checks = 0, leftOut = 0, unapplied = 0;
};

struct TagChoicesFile {
    bool ok = false;
    std::string error;
    std::string json;
    size_t changes = 0;
    size_t leftOut = 0;
};

struct TagApplyState {
    std::string title;  // "Store for Execute" or "Write tags"
    bool enabled = false;
    std::string why;    // when disabled
};

// The write that runs now, for picksLostOnClose: Apply sends the picks, the
// others (Clear, Undo, Finish) none.
enum class TagRunningWrite { None, Apply, Other };

class TagReviewModel {
public:
    enum class MergeKind { Reread, Reopen };

    using Key = std::pair<std::string, std::string>;  // (path, field)

    // The first reply: no picks yet, the stored choices become picks.
    TagMergeSummary open(TagRelease release);
    // Every later reply (online, release switch, re-read, Reopen).
    TagMergeSummary merge(TagRelease release, MergeKind kind = MergeKind::Reread);

    const TagRelease &release() const { return release_; }
    const std::map<Key, TagPick> &picks() const { return picks_; }
    const TagPick *_Nullable pick(std::string_view path, std::string_view field) const;

    bool picksEnabled() const { return !release_.recoveryPending; }
    TagPickStatus pickCandidate(std::string_view path, std::string_view field, TagSource source);
    TagPickStatus pickCurrent(std::string_view path, std::string_view field);  // clears the pick
    TagPickStatus pickTyped(std::string_view path, std::string_view field, std::string_view text);
    TagColumnPlan planColumn(TagSource source, std::string_view field) const;
    size_t applyColumn(const TagColumnPlan &plan);
    TagAllBetterResult applyAllBetter(const TagApplyReply &dryRun);
    // After a real tag-apply ended with exit 0: the picks its `applied`
    // rows name are applied.
    void markApplied(const TagApplyReply &reply);
    void clearPicks() { picks_.clear(); }

    TagCounts counts() const;
    std::string footerText() const;  // "12 changes picked, 1 worse"
    bool hasUnappliedPicks() const;
    // How many unapplied picks go when the window closes now. A running
    // write is never cut off, so Apply's own picks don't count: only those
    // the choices file left out. An un-picked stored change counts (as one,
    // without other picks) only while no write runs: a store replaces it and
    // Clear removes it.
    size_t picksLostOnClose(TagRunningWrite running) const;
    TagApplyState applyState() const;
    std::vector<std::string> rememberArtistNames() const;
    TagChoicesFile choicesFile() const;

private:
    bool sendable(const TagPick &pick) const;
    TagPick makePick(const TagFieldRow &row, TagSource source, TagValue value) const;

    TagRelease release_;
    std::map<Key, TagPick> picks_;
    std::set<Key> dismissedStored_;  // stored changes the user un-picked; not re-added while stored
};

// --- the window (UI/IntakeTagReviewWindow.h) ---

enum class TagColumn { Field, Current, Mb, Discogs, Canonical, NewValue };

// Field, Current, each source column the reply has (MusicBrainz, Discogs,
// Spelling list), New value.
std::vector<TagColumn> tagVisibleColumns(const TagColumns &columns);
TagSource tagColumnSource(TagColumn column);  // Unknown for Field and New value
TagColumn tagSourceColumn(TagSource source);  // Field for a source with no column
// Left and Right between the cells a row can pick from: one step from
// `from` in `direction` (< 0 left, > 0 right) to the next shown column where
// the row has a candidate; Current always counts. `from` when there is none
// that way; Current when `from` is not Current or a shown source column.
TagColumn tagStepCell(const TagFieldRow &row, const TagColumns &columns, TagColumn from, int direction);

std::string tagWindowTitle(const TagRelease &release);  // "Review tags: Artist – Album", "Edit library tags: …"
std::string tagStatusLine(const TagRelease &release);   // "Status: proposed · Read from the download files"
// The header line when a reload shows another status than the window was
// opened with; "" when either is unknown or they are the same.
std::string tagStatusChangeLine(std::string_view opened, std::string_view now);
// The issues in words except recovery_pending and write_in_progress (the
// header shows those with their buttons), then the stale choices line.
std::vector<std::string> tagHeaderIssueLines(const TagRelease &release);
std::string tagTrackNote(const TagTrack &track);  // why the file takes no writes; "" when it does
std::string tagRememberNamesText(const std::vector<std::string> &names);  // "Saves: A, B"; "" for none

// Elapsed time only (Q5): "0:07", "12:05", "1:02:03".
std::string tagElapsedText(double seconds);
// "Reading the files… 0:12"; with a detail, "Writing tags… 1:12 (a library
// write takes a few minutes)".
std::string tagProgressText(std::string_view activity, double seconds, std::string_view detail = {});

// What a Preview dry run would change, in words: the target folder change,
// album changes folded per field and value (rows come per file), track
// changes with their track, then the rows it would skip with the reason.
struct TagPreview {
    std::string title;  // "Preview: 3 changes", "Preview: nothing would change"
    std::string info;   // where Apply puts them
    std::vector<std::string> lines;
    size_t changes = 0;  // album fields and track rows
};
TagPreview tagPreview(const TagApplyReply &reply, const TagRelease &release);

} // namespace intake

NS_ASSUME_NONNULL_END
