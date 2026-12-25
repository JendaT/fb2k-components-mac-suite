//
//  IntakeTagReviewTests.mm
//  foo_jl_intake_mac
//
//  Unit tests for IntakeTagReview (tag plan Part 1, step 2): the `tags`
//  reply parsed into album rows, track rows and source columns; the groups
//  and cells; the phrases; picks per cell, per column, typed and from a
//  Pick all better dry run; merging a new reply by (path, field); stored
//  choices; the choices file; Apply's title and state; the undo list.
//  Synthetic data only.
//
//  Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//
// TEST_DEPS: src/Core/IntakePathNS.mm
// TEST_DEPS: src/Core/IntakeJsonNS.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeTagReview.h"
#include "JsonTestSupport.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace intake;

namespace {

// Three tracks: 01 and 02 writable, 03 an m4a (fsha1_key). MusicBrainz
// matched every track, Discogs only 01 (partial). The album title differs
// on 03; 01 already has a MusicBrainz album id, 02 and 03 have none.
const char *kFixture = R"JSON([{
  "id": "itk_000a0003", "root_path": "/Volumes/music/fixture-income/Fixture Album", "release_dir": null,
  "status": "proposed", "files_from": "income",
  "sources": [
    {"key": "current", "label": "tidal"},
    {"key": "mb", "release_id": "aaaaaaaa-1111-2222-3333-444444444444", "distance": 0.08, "search": true,
     "alternatives": [
       {"release_id": "aaaaaaaa-1111-2222-3333-444444444444", "distance": 0.08, "title": "Fixture Album",
        "date": "2001-05-01", "country": "DE", "format": "CD", "catno": "FX-1", "track_count": 3},
       {"release_id": "bbbbbbbb-1111-2222-3333-444444444444", "distance": 0.3, "title": "Fixture Album (Deluxe)",
        "date": null, "country": null, "format": "Digital", "catno": null, "track_count": 5}]},
    {"key": "discogs", "release_id": 12345, "alternatives": []},
    {"key": "canonical"}],
  "alignment": {"mb": "full", "discogs": "partial"},
  "album": [
    {"field": "ALBUM", "alias": "ALBUM",
     "current": [{"value": ["Fixture Album"], "paths": ["01 one.flac", "02 Two.flac"]},
                 {"value": ["Fixture album"], "paths": ["03 Three.m4a"]}],
     "candidates": [{"source": "mb", "value": ["Fixture Album"], "hint": "better", "reasons": ["fixes_case"], "agree": ["mb", "discogs"]},
                    {"source": "discogs", "value": ["Fixture Album"], "hint": "better", "reasons": ["fixes_case"], "agree": ["discogs", "mb"]}]},
    {"field": "ALBUMARTIST", "alias": "ALBUM ARTIST",
     "current": [{"value": ["Fixture Artist"], "paths": ["01 one.flac", "02 Two.flac", "03 Three.m4a"]}],
     "candidates": [{"source": "canonical", "value": ["Fixture Ärtist"], "hint": "better", "reasons": ["restores_diacritics"], "agree": ["canonical"]}]},
    {"field": "DATE", "alias": "DATE",
     "current": [{"value": ["2001"], "paths": ["01 one.flac", "02 Two.flac", "03 Three.m4a"]}],
     "candidates": [{"source": "mb", "value": ["2001-05-01"], "hint": "better", "reasons": ["more_precise"], "agree": ["mb"]},
                    {"source": "discogs", "value": ["2002"], "hint": "different", "reasons": ["date_change"], "agree": ["discogs"]}]},
    {"field": "LABEL", "alias": null,
     "current": [{"value": [], "paths": ["01 one.flac", "02 Two.flac", "03 Three.m4a"]}],
     "candidates": [{"source": "discogs", "value": ["Fixture Label"], "hint": "better", "reasons": ["fills"], "agree": ["discogs"]}]},
    {"field": "CATALOGNUMBER", "alias": "CATALOGNUMBER",
     "current": [{"value": ["FX-1"], "paths": ["01 one.flac", "02 Two.flac", "03 Three.m4a"]}], "candidates": []},
    {"field": "MUSICBRAINZ_ALBUMID", "alias": "MUSICBRAINZ_ALBUMID",
     "current": [{"value": ["cccccccc-1111-2222-3333-444444444444"], "paths": ["01 one.flac"]},
                 {"value": [], "paths": ["02 Two.flac", "03 Three.m4a"]}],
     "candidates": [{"source": "mb", "value": ["aaaaaaaa-1111-2222-3333-444444444444"], "hint": "better", "reasons": ["fills"], "agree": ["mb"]}]},
    {"field": "DISCOGS_RELEASE_ID", "alias": null,
     "current": [{"value": [], "paths": ["01 one.flac", "02 Two.flac", "03 Three.m4a"]}],
     "candidates": [{"source": "discogs", "value": ["12345"], "hint": "better", "reasons": ["fills"], "agree": ["discogs"]}]}],
  "tracks": [
    {"path": "01 one.flac", "disc": 1, "track": 1, "writable": true, "fields": [
      {"field": "TITLE", "alias": "TITLE", "current": ["one"],
       "candidates": [{"source": "mb", "value": ["One"], "hint": "better", "reasons": ["fixes_case"], "agree": ["mb", "discogs"]},
                      {"source": "discogs", "value": ["One"], "hint": "better", "reasons": ["fixes_case"], "agree": ["discogs", "mb"]}]},
      {"field": "ARTIST", "alias": "ARTIST", "current": ["Fixture Artist", "Guest"],
       "candidates": [{"source": "canonical", "value": ["Fixture Ärtist", "Guest"], "hint": "better", "reasons": ["restores_diacritics"], "agree": ["canonical"]}]},
      {"field": "TRACKNUMBER", "alias": "TRACKNUMBER", "current": ["1"], "candidates": []},
      {"field": "DISCNUMBER", "alias": null, "current": [], "candidates": []},
      {"field": "MUSICBRAINZ_TRACKID", "alias": null, "current": [],
       "candidates": [{"source": "mb", "value": ["dddddddd-0000-0000-0000-000000000001"], "hint": "better", "reasons": ["fills"], "agree": ["mb"]}]}]},
    {"path": "02 Two.flac", "disc": 1, "track": 2, "writable": true, "fields": [
      {"field": "TITLE", "alias": "TITLE", "current": ["Two"],
       "candidates": [{"source": "mb", "value": ["Two (Remix)"], "hint": "neutral", "reasons": ["adds_text", "future_reason"], "agree": ["mb"]}]},
      {"field": "ARTIST", "alias": "ARTIST", "current": ["FIXTURE ARTIST"],
       "candidates": [{"source": "mb", "value": ["Fixture Artist"], "hint": "neutral", "reasons": ["fixes_case"], "agree": ["mb"]}]},
      {"field": "TRACKNUMBER", "alias": "TRACKNUMBER", "current": ["2"], "candidates": []},
      {"field": "DISCNUMBER", "alias": null, "current": [], "candidates": []},
      {"field": "MUSICBRAINZ_TRACKID", "alias": null, "current": [],
       "candidates": [{"source": "mb", "value": ["dddddddd-0000-0000-0000-000000000002"], "hint": "better", "reasons": ["fills"], "agree": ["mb"]}]}]},
    {"path": "03 Three.m4a", "disc": null, "track": 3, "writable": false, "fields": [
      {"field": "TITLE", "alias": "©nam", "current": ["Three"],
       "candidates": [{"source": "mb", "value": ["Three!"], "hint": "better", "reasons": ["adds_punctuation"], "agree": ["mb"]}]},
      {"field": "ARTIST", "alias": "©ART", "current": ["Fixture Artist"], "candidates": []},
      {"field": "TRACKNUMBER", "alias": "trkn", "current": ["3"], "candidates": []},
      {"field": "DISCNUMBER", "alias": null, "current": [], "candidates": []},
      {"field": "MUSICBRAINZ_TRACKID", "alias": null, "current": [], "candidates": []}]}],
  "not_writable": [{"path": "03 Three.m4a", "reason": "fsha1_key"}],
  "choices": null,
  "undo": [],
  "issues": ["discogs_offline_miss", "beets_error: fixture"]
}])JSON";

id json(const char *text) {
    NSData *bytes = [NSData dataWithBytes:text length:strlen(text)];
    return [NSJSONSerialization JSONObjectWithData:bytes options:NSJSONReadingMutableContainers error:nil];
}

NSMutableArray *fixture() {
    return json(kFixture);
}

NSMutableDictionary *entry(NSMutableArray *data) {
    return data[0];
}

TagRelease parsed(NSMutableArray *data, const char *id = "itk_000a0003") {
    TagsParseResult r = parseTagsReply(jsonOf(data), TagReleaseRef{id, ""});
    if (!r.ok) printf("  parse failed: %s\n", r.error.c_str());
    return r.release;
}

NSMutableDictionary *albumField(NSMutableArray *data, NSString *field) {
    for (NSMutableDictionary *a in entry(data)[@"album"]) {
        if ([a[@"field"] isEqualToString:field]) return a;
    }
    return nil;
}

NSMutableDictionary *trackField(NSMutableArray *data, NSUInteger track, NSString *field) {
    for (NSMutableDictionary *f in entry(data)[@"tracks"][track][@"fields"]) {
        if ([f[@"field"] isEqualToString:field]) return f;
    }
    return nil;
}

NSDictionary *choicesJson(const TagChoicesFile &file) {
    return json(file.json.c_str());
}

const std::string kT1 = "01 one.flac", kT2 = "02 Two.flac", kT3 = "03 Three.m4a";

} // namespace

static void testParse() {
    g_context = "parse";
    TagsParseResult r = parseTagsReply(jsonOf(fixture()), TagReleaseRef{"itk_000a0003", ""});
    CHECK(r.ok && r.skipped == 0, "the fixture parses whole");
    const TagRelease &t = r.release;
    CHECK(t.id == "itk_000a0003" && t.status == "proposed" && t.releaseDir.empty() &&
              t.rootPath == "/Volumes/music/fixture-income/Fixture Album",
          "id, status, root_path; release_dir null before placement");
    CHECK(t.filesFrom == TagFilesFrom::Income && t.filesFromRaw == "income", "files_from");
    CHECK(t.album.size() == 7 && t.tracks.size() == 3, "seven album fields, three tracks");
    CHECK(t.tidal && t.mb.present && t.discogs.present && t.canonical, "sources: tidal current, mb, discogs, canonical");
    CHECK(t.mb.search && t.mb.hasDistance && t.mb.alternatives.size() == 2 && t.mb.alternatives[1].trackCount == 5 &&
              t.mb.alternatives[1].date.empty(),
          "mb: search hit, distance, alternatives (null labels empty)");
    CHECK(t.discogs.releaseId == "12345", "a numeric Discogs id becomes text");
    CHECK(t.mbAlignment == TagAlignment::Full && t.discogsAlignment == TagAlignment::Partial, "alignment");
    const TagFieldRow *album = t.row("", "ALBUM");
    CHECK(album && album->current.size() == 2 && album->current[1].paths == std::vector<std::string>{kT3},
          "a disagreeing album field keeps each value with its files");
    const TagFieldRow *artist = t.row(kT1, "ARTIST");
    CHECK(artist && artist->current.size() == 1 && artist->current[0].value.size() == 2 &&
              artist->current[0].paths == std::vector<std::string>{kT1},
          "a track field: one group naming its file, the list kept");
    CHECK(artist && artist->candidate(TagSource::Canonical) && !artist->candidate(TagSource::Mb), "candidates by source");
    const TagTrack *m4a = t.trackAt(kT3);
    CHECK(m4a && !m4a->writable && m4a->notWritableReason == "fsha1_key" && m4a->disc == 0 && m4a->track == 3,
          "not_writable joins its track; a null disc is 0");
    CHECK(t.row(kT3, "TITLE") && !t.row(kT3, "TITLE")->writable, "its rows take no picks");
    CHECK(t.row(kT2, "TITLE")->candidates[0].reasons.size() == 2, "an unknown reason is kept");
    CHECK(t.issues.size() == 2 && !t.recoveryPending && !t.writeInProgress, "issues");
    const TagCandidate *one = t.row(kT1, "TITLE")->candidate(TagSource::Mb);
    CHECK(one && one->hint == TagHint::Better && one->agree.size() == 2 && one->agree[1] == TagSource::Discogs,
          "a candidate: hint and agree");

    // Errors and entry selection.
    struct Bad {
        id data;
        TagReleaseRef ref;
        const char *what;
    } bad[] = {
        {nil, {"itk_000a0003", ""}, "nil data"},
        {[NSNull null], {"itk_000a0003", ""}, "null data"},
        {@{}, {"itk_000a0003", ""}, "an object, not an array"},
        {fixture(), {"itk_000a0004", ""}, "no entry for the id"},
    };
    int refused = 0;
    for (const Bad &b : bad) {
        TagsParseResult x = parseTagsReply(jsonOf(b.data), b.ref);
        if (!x.ok && !x.error.empty()) refused++;
        else printf("  not refused: %s\n", b.what);
    }
    CHECK_EQ(refused, 4, "unusable data and a missing entry are errors");
    NSMutableArray *twice = fixture();
    [twice addObject:[entry(fixture()) mutableCopy]];
    TagsParseResult dup = parseTagsReply(jsonOf(twice), TagReleaseRef{"itk_000a0003", ""});
    CHECK(!dup.ok && dup.error.find("2 entries") != std::string::npos, "two entries for one id: an error");
    NSMutableArray *noFrom = fixture();
    [entry(noFrom) removeObjectForKey:@"files_from"];
    CHECK(!parseTagsReply(jsonOf(noFrom), TagReleaseRef{"itk_000a0003", ""}).ok, "an entry without files_from: an error");
    NSMutableArray *noTracks = fixture();
    entry(noTracks)[@"tracks"] = [NSNull null];
    CHECK(!parseTagsReply(jsonOf(noTracks), TagReleaseRef{"itk_000a0003", ""}).ok, "an entry without tracks: an error");

    NSMutableArray *placed = fixture();
    entry(placed)[@"release_dir"] = @"/volume1/music/music.hq/Fixture Artist/Fixture Album";
    entry(placed)[@"id"] = [NSNull null];
    [placed addObject:[entry(fixture()) mutableCopy]];
    TagsParseResult byDir =
        parseTagsReply(jsonOf(placed), TagReleaseRef{"", "/volume1/music/music.hq/Fixture Artist/./Fixture Album/"});
    CHECK(byDir.ok && byDir.release.id.empty() && !byDir.release.releaseDir.empty(),
          "by release dir: the entry whose release_dir matches, compared lexically");
    NSMutableArray *single = fixture();
    TagsParseResult fallback = parseTagsReply(jsonOf(single), TagReleaseRef{"", "/volume1/music/elsewhere"});
    CHECK(fallback.ok, "by release dir with no match: the only entry");

    // Malformed parts are skipped and counted, never fatal.
    NSMutableArray *rough = fixture();
    [albumField(rough, @"DATE")[@"candidates"] addObject:@{@"source" : @"mb", @"value" : @"not a list"}];
    [entry(rough)[@"tracks"] addObject:@{@"path" : @"01 one.flac", @"fields" : @[]}];
    TagsParseResult skipped = parseTagsReply(jsonOf(rough), TagReleaseRef{"itk_000a0003", ""});
    CHECK(skipped.ok && skipped.skipped == 2 && skipped.release.tracks.size() == 3,
          "a malformed candidate and a duplicate track path: skipped and counted");
}

static void testLayout() {
    g_context = "layout";
    const TagRelease t = parsed(fixture());
    std::vector<TagGroup> groups = tagGroups(t);
    CHECK(groups.size() == 5 && groups[0].kind == TagGroupKind::Album && groups[4].kind == TagGroupKind::Ids,
          "Album, one group per track, IDs last");
    std::vector<std::string> albumRows;
    for (const TagRowRef &r : groups[0].rows) albumRows.push_back(r.field);
    CHECK(albumRows == std::vector<std::string>({"ALBUM", "ALBUMARTIST", "DATE", "LABEL", "CATALOGNUMBER"}),
          "the album group: the five text fields");
    CHECK(groups[1].title == "1.01  one" && groups[3].title == "03  Three" && groups[1].trackPath == kT1,
          "track groups titled disc.track  title");
    std::vector<std::string> trackRows;
    for (const TagRowRef &r : groups[1].rows) trackRows.push_back(r.field);
    CHECK(trackRows == std::vector<std::string>({"TITLE", "ARTIST", "TRACKNUMBER", "DISCNUMBER"}),
          "a track group: four fields, no track id");
    const TagGroup &ids = groups[4];
    CHECK(ids.collapsed && ids.rows.size() == 5 && ids.rows[0].field == "MUSICBRAINZ_ALBUMID" &&
              ids.rows[1].field == "DISCOGS_RELEASE_ID" && ids.rows[2].field == "MUSICBRAINZ_TRACKID" &&
              ids.rows[2].path == kT1 && ids.rows[2].label == "1.01  one",
          "IDs: the two album ids, then a MUSICBRAINZ_TRACKID row per track labelled like its group");
    CHECK(!groups[1].collapsed, "three tracks: groups open");

    NSMutableArray *big = fixture();
    NSMutableArray *tracks = entry(big)[@"tracks"];
    NSDictionary *proto = tracks[0];
    [tracks removeAllObjects];
    for (int i = 1; i <= 31; i++) {
        NSMutableDictionary *t2 = [proto mutableCopy];
        t2[@"path"] = [NSString stringWithFormat:@"%02d.flac", i];
        t2[@"track"] = @(i);
        [tracks addObject:t2];
    }
    entry(big)[@"not_writable"] = @[];
    std::vector<TagGroup> many = tagGroups(parsed(big));
    CHECK(many.size() == 33 && many[1].collapsed && many[31].collapsed, "above 30 tracks the track groups start collapsed");

    TagColumns c = tagColumns(t);
    CHECK(c.currentTitle == "Tidal" && c.mb && c.discogs && c.canonical, "every column; Current titled Tidal");
    NSMutableArray *plain = fixture();
    entry(plain)[@"sources"] = [@[ @{@"key" : @"current", @"label" : [NSNull null]}, @{@"key" : @"mb", @"release_id" : [NSNull null], @"alternatives" : @[]} ] mutableCopy];
    TagColumns p = tagColumns(parsed(plain));
    CHECK(p.currentTitle == "Current" && p.mb && !p.discogs && !p.canonical, "absent sources hide their columns");
}

static void testCells() {
    g_context = "cells";
    const TagRelease t = parsed(fixture());
    struct Row {
        std::string path;
        const char *field;
        TagSource source;
        bool present, pickable;
        const char *text, *word;
        TagHintColour colour;
        const char *tipHas;
        bool agree;
    } rows[] = {
        {kT1, "TITLE", TagSource::Mb, true, true, "One", "better", TagHintColour::Green, "Better: fixes capitals", true},
        {kT1, "ARTIST", TagSource::Canonical, true, true, "Fixture \xC3\x84rtist; Guest", "better", TagHintColour::Green,
         "restores accents", false},
        {kT2, "TITLE", TagSource::Mb, true, true, "Two (Remix)", "neutral", TagHintColour::Grey, "adds words, future_reason",
         false},
        {kT2, "ARTIST", TagSource::Mb, true, true, "Fixture Artist", "neutral", TagHintColour::Grey, kTagFixesCaseNeutralTip,
         false},
        {kT2, "TITLE", TagSource::Discogs, false, false, "", "", TagHintColour::None, "", false},
        {kT3, "TITLE", TagSource::Mb, true, false, "Three!", "better", TagHintColour::Green, "adds punctuation", false},
        {"", "DATE", TagSource::Discogs, true, true, "2002", "different", TagHintColour::Orange, "Different: another date",
         false},
        {"", "ALBUM", TagSource::Discogs, true, true, "Fixture Album", "better", TagHintColour::Green,
         "Same value from MusicBrainz", true},
    };
    int ok = 0;
    for (const Row &r : rows) {
        TagCandidateCell cell = tagCandidateCell(*t.row(r.path, r.field), r.source);
        const bool good = cell.present == r.present && cell.pickable == r.pickable && cell.text == r.text &&
                          cell.hintWord == r.word && cell.colour == r.colour &&
                          cell.tooltip.find(r.tipHas) != std::string::npos && cell.othersAgree == r.agree;
        if (good) ok++;
        else printf("  cell %s %s %s: '%s' '%s' tip '%s'\n", r.path.c_str(), r.field, tagSourceKey(r.source), cell.text.c_str(),
                    cell.hintWord.c_str(), cell.tooltip.c_str());
    }
    CHECK_EQ(ok, (int)(sizeof rows / sizeof rows[0]),
             "candidate cells: value, hint word and colour, reasons in words, agreement, unaligned and unwritable rows");
    TagCandidateCell neutral = tagCandidateCell(*t.row(kT2, "ARTIST"), TagSource::Mb);
    CHECK(neutral.accessibilityLabel == "MusicBrainz: Fixture Artist, neutral", "VoiceOver: source, value, hint word");
    TagCandidateCell better = tagCandidateCell(*t.row(kT1, "TITLE"), TagSource::Mb);
    CHECK(better.tooltip.find(kTagFixesCaseNeutralTip) == std::string::npos, "a better fixes_case gets no neutral line");

    TagCurrentCell mixed = tagCurrentCell(*t.row("", "ALBUM"));
    CHECK(mixed.mixed && mixed.text == "2 values" &&
              mixed.tooltip == "Fixture Album: 01 one.flac, 02 Two.flac\nFixture album: 03 Three.m4a",
          "a disagreeing album field: \"2 values\", each value with its files");
    const std::vector<TagCurrentLine> lines = tagCurrentLines(*t.row("", "ALBUM"));
    CHECK(lines.size() == 2 && lines[0].text == "Fixture Album" && lines[0].files == "2 files: 01 one.flac, 02 Two.flac" &&
              lines[0].tooltip == "01 one.flac\n02 Two.flac" && lines[1].text == "Fixture album" &&
              lines[1].files == "03 Three.m4a",
          "and one line per value with its files");
    TagFieldRow partly = *t.row("", "ALBUM");
    partly.current[1].value.clear();
    CHECK(tagCurrentLines(partly)[1].text == "(empty)", "files without the field: (empty)");
    CHECK(tagCurrentLines(*t.row("", "LABEL")).empty() && tagCurrentLines(*t.row(kT1, "ARTIST")).empty(),
          "a field whose files agree, a track field: no lines");
    CHECK(tagCurrentCell(*t.row("", "LABEL")).text.empty() && !tagCurrentCell(*t.row("", "LABEL")).mixed,
          "an empty album field: empty, not mixed");
    CHECK(tagCurrentCell(*t.row(kT1, "ARTIST")).text == "Fixture Artist; Guest", "lists joined with \"; \"");
}

static void testPhrases() {
    g_context = "phrases";
    const char *reasons[] = {"fills", "removes_text", "adds_text", "substantive", "restores_diacritics",
                             "drops_diacritics", "swaps_diacritics", "fixes_case", "flattens_case", "stylised_casing",
                             "adds_punctuation", "drops_punctuation", "moves_punctuation", "typography", "whitespace",
                             "more_precise", "less_precise", "date_format", "date_change", "number_change", "id_change",
                             "list_length", "id3v23_join"};
    int worded = 0;
    for (const char *r : reasons) {
        if (tagReasonText(r) != r && !tagReasonText(r).empty()) worded++;
    }
    CHECK_EQ(worded, 23, "each of the 23 reasons has words");
    CHECK(tagReasonText("restores_diacritics") == "restores accents" && tagReasonText("typography") == "punctuation style only",
          "the plan's two examples");
    CHECK(tagReasonText("future_reason") == "future_reason", "an unknown reason as given");

    const char *issues[] = {"beets_unavailable", "mb_release_not_found", "shim_timeout", "mb_offline_miss", "mb_weak_match",
                            "discogs_token_missing", "discogs_token_file_mode", "discogs_unreachable",
                            "discogs_offline_miss", "discogs_release_not_found", "discogs_weak_match", "recovery_pending",
                            "write_in_progress"};
    int issueWords = 0;
    for (const char *i : issues) {
        if (tagIssueText(i) != i) issueWords++;
    }
    CHECK_EQ(issueWords, 13, "each known issue has words");
    CHECK(tagIssueText("discogs_token_missing") == "Discogs: no token set" &&
              tagIssueText("mb_weak_match") == "MusicBrainz: only a weak match, shown as an alternative" &&
              tagIssueText("recovery_pending") == "An earlier tag write was interrupted" &&
              tagIssueText("write_in_progress") == "A tag write is running on this album",
          "the plan's issue lines");
    CHECK(tagIssueText("shim_exit_3") == "shim_exit_3", "an unknown issue as given");

    const char *notWritable[] = {"fsha1_key", "id3_unsupported", "unsupported_format", "unreadable"};
    int nw = 0;
    for (const char *n : notWritable) {
        if (tagNotWritableText(n) != n) nw++;
    }
    CHECK(nw == 4 &&
              tagNotWritableText("fsha1_key") == "tags can't be changed in this format yet (m4a, Ogg, APE, WavPack, DFF)" &&
              tagNotWritableText("locked_file") == "locked_file",
          "not_writable reasons in words, unknown as given");
    const char *skipped[] = {"conflict", "changed_since", "not_writable", "bad_path",
                             "bad_expect", "unknown_field", "ambiguous",    "weak_match"};
    int sk = 0;
    for (const char *s : skipped) {
        if (tagSkippedText(s) != s) sk++;
    }
    CHECK(sk == 8 && tagSkippedText("other") == "other", "skipped reasons in words, unknown as given");

    CHECK(tagHintColour(TagHint::Better) == TagHintColour::Green && tagHintColour(TagHint::Worse) == TagHintColour::Red &&
              tagHintColour(TagHint::Neutral) == TagHintColour::Grey &&
              tagHintColour(TagHint::Different) == TagHintColour::Orange,
          "hint colours");
    CHECK(tagTypedValue("ARTIST", "A; B") == TagValue({"A", "B"}) && tagTypedValue("ALBUMARTIST", "A;B") == TagValue({"A;B"}) &&
              tagTypedValue("TITLE", "A; B") == TagValue({"A; B"}) && tagTypedValue("TITLE", "").empty(),
          "typed values: split on \"; \" for the artist fields only; empty removes");
}

static void testHeader() {
    g_context = "header";
    const TagRelease t = parsed(fixture());
    CHECK(tagReleaseTitle(t) == "Fixture Artist \xE2\x80\x93 Fixture Album", "Artist – Album");
    CHECK(tagFilesFromLine(t) == "Read from the download files", "files_from income");
    CHECK(tagSourceLine(t, TagSource::Mb) ==
              "MusicBrainz: Fixture Album (2001-05-01, DE, CD, FX-1, 3 tracks), a search match at distance 0.08, all 3 tracks matched",
          "the MusicBrainz line");
    CHECK(tagSourceLine(t, TagSource::Discogs) == "Discogs: 12345, partly matched (values for 1 of 3 tracks)",
          "the Discogs line: partial");
    CHECK(tagSourceLine(t, TagSource::Canonical).empty(), "no line for the spelling list");
    CHECK(tagAlternativeLabel(t.mb.alternatives[1]) == "Fixture Album (Deluxe) (Digital, 5 tracks)",
          "an alternative: title, then the labels it has");
    std::vector<std::string> lines = tagIssueLines(t);
    CHECK(lines == std::vector<std::string>({"Discogs: not in the cache yet", "beets_error: fixture"}),
          "issues as grey lines, unknown as given");

    NSMutableArray *none = fixture();
    entry(none)[@"sources"][1][@"release_id"] = [NSNull null];
    CHECK(tagSourceLine(parsed(none), TagSource::Mb) == "MusicBrainz: no release taken; 2 alternatives",
          "a search with hits but no release");
    NSMutableArray *bare = fixture();
    albumField(bare, @"ALBUMARTIST")[@"current"] = [@[] mutableCopy];
    albumField(bare, @"ALBUM")[@"current"] = [@[] mutableCopy];
    CHECK(tagReleaseTitle(parsed(bare)) == "Fixture Artist; Guest \xE2\x80\x93 Fixture Album",
          "no album tags: the first track's artist and the folder name");
    NSMutableArray *lib = fixture();
    entry(lib)[@"files_from"] = @"library";
    CHECK(tagFilesFromLine(parsed(lib)) == "Read from the library files", "files_from library");
}

static void testPicks() {
    g_context = "picks";
    TagReviewModel m;
    m.open(parsed(fixture()));
    CHECK(m.picks().empty() && m.footerText() == "No changes picked", "no picks at first");
    CHECK(m.pickCandidate(kT1, "TITLE", TagSource::Mb) == TagPickStatus::Ok, "pick a cell");
    const TagPick *p = m.pick(kT1, "TITLE");
    CHECK(p && p->value == TagValue({"One"}) && p->source == TagSource::Mb && p->hint == TagHint::Better && !p->applied,
          "the pick: value, source, hint");
    CHECK(tagNewValueCell(p).text == "One" && !tagNewValueCell(p).warning, "New value shows it");
    CHECK(m.pickCandidate(kT1, "TITLE", TagSource::Discogs) == TagPickStatus::Ok &&
              m.pick(kT1, "TITLE")->source == TagSource::Discogs && m.picks().size() == 1,
          "one choice per row: another cell replaces it");
    CHECK(m.pickCurrent(kT1, "TITLE") == TagPickStatus::Ok && !m.pick(kT1, "TITLE"), "Current clears the pick");

    struct Refused {
        std::string path;
        const char *field;
        TagSource source;
        TagPickStatus want;
    } refused[] = {
        {kT3, "TITLE", TagSource::Mb, TagPickStatus::NotWritable},
        {kT2, "TITLE", TagSource::Discogs, TagPickStatus::NoCandidate},
        {"04 Four.flac", "TITLE", TagSource::Mb, TagPickStatus::NoSuchRow},
        {kT1, "COMMENT", TagSource::Mb, TagPickStatus::NoSuchRow},
        {kT1, "TITLE", TagSource::User, TagPickStatus::NoCandidate},
    };
    int refusedOk = 0;
    for (const Refused &r : refused) {
        if (m.pickCandidate(r.path, r.field, r.source) == r.want) refusedOk++;
    }
    CHECK_EQ(refusedOk, 5, "unwritable file, unaligned track, unknown row, a typed source: refused");
    CHECK(m.pickTyped(kT3, "TITLE", "x") == TagPickStatus::NotWritable, "no typed value on an unwritable file");

    CHECK(m.pickTyped(kT1, "ARTIST", "Fixture Artist; Other Guest") == TagPickStatus::Ok &&
              m.pick(kT1, "ARTIST")->value == TagValue({"Fixture Artist", "Other Guest"}) &&
              m.pick(kT1, "ARTIST")->source == TagSource::User && m.pick(kT1, "ARTIST")->hint == TagHint::Unknown,
          "a typed artist: split on \"; \", source user, no hint");
    CHECK(m.pickTyped(kT2, "TITLE", "") == TagPickStatus::Ok && m.pick(kT2, "TITLE")->value.empty() &&
              tagNewValueCell(m.pick(kT2, "TITLE")).text == "(removed)",
          "an empty typed value removes the field");
    CHECK(m.pickCandidate("", "DATE", TagSource::Discogs) == TagPickStatus::Ok &&
              tagNewValueCell(m.pick("", "DATE")).warning,
          "a different pick shows a warning");
    CHECK(m.footerText() == "3 changes picked, 1 different", "the footer counts them");
    CHECK(m.rememberArtistNames() == std::vector<std::string>({"Fixture Artist", "Other Guest"}),
          "the artist names Remember these spellings would save");
    m.pickCandidate(kT1, "ARTIST", TagSource::Canonical);
    CHECK(m.rememberArtistNames().empty(), "a spelling list pick saves nothing new");

    // Per column.
    TagColumnPlan dg = m.planColumn(TagSource::Discogs, "TITLE");
    CHECK(dg.title == "Use Discogs for TITLE on all tracks" && dg.asksFirst && dg.paths == std::vector<std::string>{kT1} &&
              dg.leftOut == std::vector<std::string>{"1.02  Two"},
          "Discogs partial: asks first, lists the track it leaves out (the unwritable one is not offered)");
    TagColumnPlan mb = m.planColumn(TagSource::Mb, "TITLE");
    CHECK(!mb.asksFirst && mb.paths == std::vector<std::string>({kT1, kT2}) && mb.leftOut.empty(),
          "MusicBrainz full: no question");
    CHECK(m.applyColumn(mb) == 2 && m.pick(kT2, "TITLE")->source == TagSource::Mb, "the column pick replaces row picks");
    CHECK(m.planColumn(TagSource::Mb, "ALBUM").paths.empty(), "no column action on an album field");

    // A worse pick.
    NSMutableArray *worse = fixture();
    [trackField(worse, 0, @"TITLE")[@"candidates"] addObject:[@{@"source" : @"canonical", @"value" : @[ @"on" ], @"hint" : @"worse",
                                                                 @"reasons" : @[ @"removes_text" ], @"agree" : @[ @"canonical" ]} mutableCopy]];
    TagReviewModel w;
    w.open(parsed(worse));
    w.pickCandidate(kT1, "TITLE", TagSource::Canonical);
    CHECK(w.footerText() == "1 change picked, 1 worse" && tagNewValueCell(w.pick(kT1, "TITLE")).warning,
          "a worse pick: marked and counted");

    // recovery_pending: picks disabled.
    NSMutableArray *owed = fixture();
    [entry(owed)[@"issues"] addObject:@"recovery_pending"];
    TagReviewModel r;
    r.open(parsed(owed));
    CHECK(!r.picksEnabled() && r.pickCandidate(kT1, "TITLE", TagSource::Mb) == TagPickStatus::Disabled &&
              r.pickTyped(kT1, "TITLE", "x") == TagPickStatus::Disabled && r.applyColumn(r.planColumn(TagSource::Mb, "TITLE")) == 0,
          "recovery_pending: no picks");
}

static void testAllBetter() {
    g_context = "all-better";
    TagReviewModel m;
    m.open(parsed(fixture()));
    m.pickCandidate("", "DATE", TagSource::Discogs);  // picked first: kept
    id reply = json(R"JSON({"id": "itk_000a0003", "root_path": "/r", "release_dir": null, "mode": "stored", "recovered": null,
      "applied": [
        {"path": "01 one.flac", "field": "TITLE", "scope": "track", "before": ["one"], "after": ["One"], "source": "mb"},
        {"path": "01 one.flac", "field": "ALBUM", "scope": "album", "before": ["Fixture Album"], "after": ["Fixture Album"], "source": "mb"},
        {"path": "03 Three.m4a", "field": "ALBUM", "scope": "album", "before": ["Fixture album"], "after": ["Fixture Album"], "source": "mb"},
        {"path": "02 Two.flac", "field": "MUSICBRAINZ_ALBUMID", "scope": "album", "before": [], "after": ["aaaaaaaa-1111-2222-3333-444444444444"], "source": "mb"},
        {"path": "03 Three.m4a", "field": "MUSICBRAINZ_ALBUMID", "scope": "album", "before": [], "after": ["aaaaaaaa-1111-2222-3333-444444444444"], "source": "mb"},
        {"path": "01 one.flac", "field": "DATE", "scope": "album", "before": ["2001"], "after": ["2001-05-01"], "source": "mb"},
        {"path": "01 one.flac", "field": "LABEL", "scope": "album", "before": [], "after": ["Fixture Label"], "source": "discogs"},
        {"path": "02 Two.flac", "field": "LABEL", "scope": "album", "before": [], "after": ["Other Label"], "source": "discogs"},
        {"path": "01 one.flac", "field": "ARTIST", "scope": "track", "before": ["Fixture Artist", "Guest"], "after": ["Fixture Ärtist", "Guest"], "source": "canonical"}],
      "skipped": [
        {"path": "02 Two.flac", "field": "TITLE", "scope": "track", "reason": "ambiguous"},
        {"path": null, "field": "DATE", "scope": "album", "reason": "weak_match"},
        {"path": "03 Three.m4a", "field": "TITLE", "scope": "track", "reason": "not_writable"}],
      "target_path": null, "replaced_spellings": [], "undo_id": null, "issues": []})JSON");
    TagApplyReply dry = parseTagApplyReply(jsonOf(reply));
    CHECK(dry.ok && dry.applied.size() == 9 && dry.skipped.size() == 3 && dry.skipped[1].pathNull, "the dry run parses");
    TagAllBetterResult r = m.applyAllBetter(dry);
    CHECK(r.added == 4 && r.alreadyPicked == 1 && r.notFolded == 1, "4 added, DATE kept, LABEL not folded (rows disagree)");
    CHECK(m.pick("", "DATE")->source == TagSource::Discogs, "it fills unpicked rows only");
    const TagPick *album = m.pick("", "ALBUM");
    CHECK(album && album->value == TagValue({"Fixture Album"}) && album->hint == TagHint::Better && !album->applied,
          "album rows folded back into one album pick, sent as your choice");
    const TagPick *mbid = m.pick("", "MUSICBRAINZ_ALBUMID");
    CHECK(mbid && mbid->value == TagValue({"aaaaaaaa-1111-2222-3333-444444444444"}),
          "the album ID rows that name only the empty files: one album pick (question 2)");
    CHECK(m.pick(kT1, "TITLE") && m.pick(kT1, "ARTIST") && m.pick(kT1, "ARTIST")->source == TagSource::Canonical,
          "track rows become track picks");
    CHECK(!m.pick("", "LABEL"), "disagreeing album rows: no pick");
    CHECK(r.listed.size() == 2 && r.listed[0].reason == "ambiguous" && r.listed[1].reason == "weak_match",
          "ambiguous and weak_match rows listed under the table");
    TagAllBetterResult again = m.applyAllBetter(dry);
    CHECK(again.added == 0 && again.alreadyPicked == 5, "a second run adds nothing");

    CHECK(tagAllBetterLine(r) == "Picked 4 better values (1 row already picked kept as it is)", "the line, one row kept");
    CHECK(tagAllBetterLine(again) == "No unpicked row has a better value (5 rows already picked kept as they are)",
          "several rows kept");
    TagAllBetterResult one;
    one.added = 1;
    CHECK(tagAllBetterLine(one) == "Picked 1 better value", "one value, no row kept");
}

static void testMerge() {
    g_context = "merge";
    TagReviewModel m;
    m.open(parsed(fixture()));
    m.pickCandidate(kT1, "TITLE", TagSource::Mb);           // unchanged below
    m.pickCandidate(kT2, "TITLE", TagSource::Mb);           // mb value changes
    m.pickCandidate("", "DATE", TagSource::Mb);             // the current value changes
    m.pickCandidate("", "LABEL", TagSource::Discogs);       // discogs drops its value
    m.pickCandidate(kT1, "MUSICBRAINZ_TRACKID", TagSource::Mb);  // the file leaves the release
    m.pickTyped(kT2, "ARTIST", "Typed Artist");             // typed: unchanged
    NSMutableArray *next = fixture();
    trackField(next, 1, @"TITLE")[@"candidates"][0][@"value"] = [@[ @"Two (Remastered)" ] mutableCopy];
    albumField(next, @"DATE")[@"current"][0][@"value"] = [@[ @"2000" ] mutableCopy];
    albumField(next, @"LABEL")[@"candidates"] = [@[] mutableCopy];
    [trackField(next, 0, @"MUSICBRAINZ_TRACKID") setObject:@"MUSICBRAINZ_TRACKID_GONE" forKey:@"field"];
    TagMergeSummary s = m.merge(parsed(next));
    CHECK(s.kept == 6 && s.dropped == 0 && s.marked == 4, "every pick kept, four marked");
    struct Want {
        std::string path;
        const char *field;
        TagPickCheck check;
    } wants[] = {
        {kT1, "TITLE", TagPickCheck::None},
        {kT2, "TITLE", TagPickCheck::SourceChanged},
        {"", "DATE", TagPickCheck::CurrentChanged},
        {"", "LABEL", TagPickCheck::SourceGone},
        {kT1, "MUSICBRAINZ_TRACKID", TagPickCheck::RowGone},
        {kT2, "ARTIST", TagPickCheck::None},
    };
    int ok = 0;
    for (const Want &w : wants) {
        const TagPick *p = m.pick(w.path, w.field);
        if (p && p->check == w.check) ok++;
        else printf("  %s %s: check %d\n", w.path.c_str(), w.field, p ? (int)p->check : -1);
    }
    CHECK_EQ(ok, 6, "each change marked by kind");
    CHECK(m.pick(kT2, "TITLE")->value == TagValue({"Two (Remix)"}), "a marked pick keeps its value, never repointed");
    CHECK(tagNewValueCell(m.pick(kT2, "TITLE")).check &&
              tagNewValueCell(m.pick(kT2, "TITLE")).tooltip == "MusicBrainz now gives another value; check this pick",
          "the mark shows in New value");
    CHECK(m.counts().leftOut == 1 && m.footerText() == "5 changes picked, 1 not sent", "a gone row's pick is not sent");
    TagMergeSummary same = m.merge(parsed(next));
    CHECK(same.marked == 0 && m.pick(kT2, "TITLE")->check == TagPickCheck::SourceChanged, "a mark stays until picked again");
    m.pickCandidate(kT2, "TITLE", TagSource::Mb);
    CHECK(m.pick(kT2, "TITLE")->check == TagPickCheck::None && m.pick(kT2, "TITLE")->value == TagValue({"Two (Remastered)"}),
          "picking again clears the mark");

    // An offline re-read has no lookup sources: a MusicBrainz or Discogs
    // pick is neither gone nor changed until a lookup's reply says so.
    TagReviewModel off;
    off.open(parsed(fixture()));
    off.pickCandidate(kT2, "TITLE", TagSource::Mb);
    off.pickCandidate("", "LABEL", TagSource::Discogs);
    NSMutableArray *offline = fixture();
    NSMutableArray *sources = [NSMutableArray array];
    for (NSDictionary *src in entry(offline)[@"sources"]) {
        if (![src[@"key"] isEqual:@"mb"] && ![src[@"key"] isEqual:@"discogs"]) [sources addObject:src];
    }
    entry(offline)[@"sources"] = sources;
    for (NSMutableDictionary *a in entry(offline)[@"album"]) {
        NSMutableArray *keep = [NSMutableArray array];
        for (NSDictionary *c in a[@"candidates"]) {
            if (![c[@"source"] isEqual:@"mb"] && ![c[@"source"] isEqual:@"discogs"]) [keep addObject:c];
        }
        a[@"candidates"] = keep;
    }
    for (NSMutableDictionary *t in entry(offline)[@"tracks"]) {
        for (NSMutableDictionary *f in t[@"fields"]) {
            NSMutableArray *keep = [NSMutableArray array];
            for (NSDictionary *c in f[@"candidates"]) {
                if (![c[@"source"] isEqual:@"mb"] && ![c[@"source"] isEqual:@"discogs"]) [keep addObject:c];
            }
            f[@"candidates"] = keep;
        }
    }
    TagMergeSummary offSummary = off.merge(parsed(offline));
    CHECK(offSummary.marked == 0 && off.pick(kT2, "TITLE")->check == TagPickCheck::None &&
              off.pick("", "LABEL")->check == TagPickCheck::None,
          "an offline re-read marks no lookup pick");
    NSMutableArray *online = fixture();
    trackField(online, 1, @"TITLE")[@"candidates"][0][@"value"] = [@[ @"Two (Remastered)" ] mutableCopy];
    off.merge(parsed(online));
    CHECK(off.pick(kT2, "TITLE")->check == TagPickCheck::SourceChanged && off.pick("", "LABEL")->check == TagPickCheck::None,
          "the lookup's reply after it compares with the value the pick was made against");

    // Placement: the same relative paths in the library.
    NSMutableArray *placed = fixture();
    entry(placed)[@"files_from"] = @"library";
    entry(placed)[@"status"] = @"placed";
    entry(placed)[@"release_dir"] = @"/volume1/music/music.hq/Fixture Artist/Fixture Album";
    TagReviewModel carry;
    carry.open(parsed(fixture()));
    carry.pickCandidate(kT1, "TITLE", TagSource::Mb);
    carry.pickCandidate("", "ALBUM", TagSource::Mb);
    TagMergeSummary reopen = carry.merge(parsed(placed), TagReviewModel::MergeKind::Reopen);
    CHECK(reopen.kept == 2 && reopen.marked == 2 && carry.pick(kT1, "TITLE")->check == TagPickCheck::Placed &&
              carry.pick("", "ALBUM")->check == TagPickCheck::Placed,
          "Reopen: picks carried across placement by (path, field), marked for checking");
    CHECK(carry.applyState().title == "Write tags" && carry.applyState().enabled, "Apply now reads Write tags");
    TagChoicesFile file = carry.choicesFile();
    CHECK(file.ok && [choicesJson(file)[@"files_from"] isEqual:@"library"], "the choices file names the library files");

    // The file stops taking writes.
    NSMutableArray *locked = fixture();
    entry(locked)[@"not_writable"] = [@[ @{@"path" : @"01 one.flac", @"reason" : @"unreadable"}, @{@"path" : @"03 Three.m4a", @"reason" : @"fsha1_key"} ] mutableCopy];
    TagReviewModel nw;
    nw.open(parsed(fixture()));
    nw.pickCandidate(kT1, "TITLE", TagSource::Mb);
    nw.merge(parsed(locked));
    CHECK(nw.pick(kT1, "TITLE")->check == TagPickCheck::NotWritable && nw.counts().leftOut == 1 && !nw.choicesFile().ok,
          "a file that stops taking writes: marked, not sent");

    // Closing: a running Apply writes the picks it sends.
    nw.pickCandidate(kT2, "TITLE", TagSource::Mb);
    nw.pickCandidate("", "ALBUM", TagSource::Mb);
    CHECK_EQ(nw.picksLostOnClose(TagRunningWrite::None), size_t(3), "no write: every unapplied pick is lost");
    CHECK_EQ(nw.picksLostOnClose(TagRunningWrite::Apply), size_t(1), "Apply runs: only the pick it left out");
    CHECK_EQ(nw.picksLostOnClose(TagRunningWrite::Other), size_t(3), "another write sends no picks");
}

static void testStoredChoices() {
    g_context = "stored";
    NSMutableArray *data = fixture();
    entry(data)[@"choices"] = json(R"JSON({"made_at": "2026-12-09T10:00:00", "by": "user",
      "releases": {"mb": "aaaaaaaa-1111-2222-3333-444444444444", "discogs": null}, "applied_at": null,
      "changes": [{"path": "01 one.flac", "field": "TITLE", "source": "mb", "value": ["One"], "expect": ["one"]},
                  {"path": null, "field": "ALBUM", "source": "user", "value": ["Fixture Album"],
                   "expect": [{"value": ["Fixture Album"], "paths": ["01 one.flac", "02 Two.flac"]}]}]})JSON");
    TagReviewModel m;
    TagMergeSummary s = m.open(parsed(data));
    CHECK(s.added == 2 && m.picks().size() == 2 && m.pick(kT1, "TITLE")->applied && m.pick("", "ALBUM")->applied,
          "stored choices become applied picks");
    CHECK(m.pick(kT1, "TITLE")->hint == TagHint::Better && m.pick("", "ALBUM")->source == TagSource::User,
          "with their sources and the candidates' hints");
    CHECK(!m.hasUnappliedPicks() && m.footerText() == "2 changes picked", "nothing unapplied");

    // The online reply: the same stored choices; nothing changes.
    TagMergeSummary again = m.merge(parsed(data));
    CHECK(again.kept == 2 && again.added == 0 && again.dropped == 0, "re-read: the stored picks stay");

    // Un-picking a stored change: not brought back while stored.
    m.pickCurrent(kT1, "TITLE");
    CHECK(m.hasUnappliedPicks(), "un-picking a stored change is an unapplied change");
    CHECK(m.picksLostOnClose(TagRunningWrite::None) == 1 && m.picksLostOnClose(TagRunningWrite::Apply) == 0 &&
              m.picksLostOnClose(TagRunningWrite::Other) == 0,
          "closing loses it, but not while a store or Clear replaces the stored picks");
    m.merge(parsed(data));
    CHECK(!m.pick(kT1, "TITLE"), "a re-read does not bring it back");

    // Store: applied rows mark the picks; then the re-read holds them.
    m.pickCandidate(kT2, "TITLE", TagSource::Mb);
    TagApplyReply stored = parseTagApplyReply(jsonOf(json(R"JSON({"mode": "stored", "applied": [
        {"path": "02 Two.flac", "field": "TITLE", "scope": "track", "before": ["Two"], "after": ["Two (Remix)"], "source": "mb"},
        {"path": "01 one.flac", "field": "ALBUM", "scope": "album", "before": ["Fixture Album"], "after": ["Fixture Album"], "source": "user"}],
      "skipped": []})JSON")));
    m.markApplied(stored);
    CHECK(!m.hasUnappliedPicks(), "after the store nothing is unapplied");
    NSMutableArray *after = fixture();
    entry(after)[@"choices"] = json(R"JSON({"made_at": "2026-12-09T10:05:00", "by": "user", "releases": {"mb": null, "discogs": null},
      "applied_at": null, "changes": [
        {"path": "02 Two.flac", "field": "TITLE", "source": "mb", "value": ["Two (Remix)"], "expect": ["Two"]},
        {"path": null, "field": "ALBUM", "source": "user", "value": ["Fixture Album"], "expect": []}]})JSON");
    TagMergeSummary held = m.merge(parsed(after));
    CHECK(held.kept == 2 && held.dropped == 0 && m.picks().size() == 2 && !m.pick(kT1, "TITLE"), "the stored set is the picks");

    // Clear: the re-read has no choices; applied picks go, unapplied stay.
    m.pickCandidate("", "DATE", TagSource::Mb);
    TagMergeSummary cleared = m.merge(parsed(fixture()));
    CHECK(cleared.dropped == 2 && m.picks().size() == 1 && m.pick("", "DATE") && !m.pick("", "DATE")->applied,
          "after Clear: stored picks dropped, the unapplied one kept");

    // Stale choices: loaded and marked; the header says so.
    NSMutableArray *stale = fixture();
    entry(stale)[@"choices"] = [entry(data)[@"choices"] mutableCopy];
    entry(stale)[@"choices"][@"stale"] = @YES;
    TagReviewModel st;
    TagMergeSummary ss = st.open(parsed(stale));
    CHECK(ss.added == 2 && ss.marked == 2 && st.pick(kT1, "TITLE")->check == TagPickCheck::StaleChoices,
          "stale stored picks are marked");
    std::vector<std::string> lines = tagIssueLines(st.release());
    CHECK(!lines.empty() && lines.back() == kTagStaleChoicesLine, "and the header line says so");

    // Written choices (applied_at) are not loaded; a library write drops applied picks.
    NSMutableArray *written = fixture();
    entry(written)[@"choices"] = [entry(data)[@"choices"] mutableCopy];
    entry(written)[@"choices"][@"applied_at"] = @"2026-12-09T11:00:00";
    TagReviewModel wr;
    CHECK(wr.open(parsed(written)).added == 0 && wr.picks().empty(), "choices execute wrote are not picks");

    NSMutableArray *lib = fixture();
    entry(lib)[@"files_from"] = @"library";
    TagReviewModel lw;
    lw.open(parsed(lib));
    lw.pickCandidate(kT1, "TITLE", TagSource::Mb);
    lw.pickCandidate(kT2, "TITLE", TagSource::Mb);
    TagApplyReply wrote = parseTagApplyReply(jsonOf(json(R"JSON({"mode": "written", "applied": [
        {"path": "01 one.flac", "field": "TITLE", "scope": "track", "before": ["one"], "after": ["One"], "source": "mb"}],
      "skipped": [{"path": "02 Two.flac", "field": "TITLE", "scope": "track", "reason": "conflict"}]})JSON")));
    lw.markApplied(wrote);
    TagMergeSummary rd = lw.merge(parsed(lib));
    CHECK(rd.dropped == 1 && !lw.pick(kT1, "TITLE") && lw.pick(kT2, "TITLE") && !lw.pick(kT2, "TITLE")->applied,
          "after a partial write: the written pick goes, the skipped one stays");
    TagApplyReply undone = parseTagApplyReply(jsonOf(json(R"JSON({"mode": "undone", "applied": [
        {"path": "02 Two.flac", "field": "TITLE", "scope": "track", "before": ["x"], "after": ["Two"], "source": "undo"}], "skipped": []})JSON")));
    lw.markApplied(undone);
    CHECK(!lw.pick(kT2, "TITLE")->applied, "an undo's rows mark no pick");
}

static void testChoicesFile() {
    g_context = "choices-file";
    TagReviewModel m;
    m.open(parsed(fixture()));
    TagChoicesFile none = m.choicesFile();
    CHECK(!none.ok && none.changes == 0, "no picks: no file (changes must not be empty)");
    m.pickCandidate(kT1, "TITLE", TagSource::Mb);
    m.pickCandidate("", "ALBUM", TagSource::Mb);
    m.pickCandidate("", "MUSICBRAINZ_ALBUMID", TagSource::Mb);
    m.pickTyped(kT2, "ARTIST", "Typed; Artist");
    m.pickTyped("", "LABEL", "");
    TagChoicesFile file = m.choicesFile();
    CHECK(file.ok && file.changes == 5 && file.leftOut == 0, "five changes");
    NSDictionary *root = choicesJson(file);
    CHECK([root[@"files_from"] isEqual:@"income"], "files_from as the reply gave it");
    CHECK([root[@"releases"][@"mb"] isEqual:@"aaaaaaaa-1111-2222-3333-444444444444"] &&
              [root[@"releases"][@"discogs"] isEqual:@"12345"],
          "releases as shown");
    NSArray *changes = root[@"changes"];
    CHECK(changes.count == 5, "every pick a change");
    NSDictionary *album = changes[0];
    NSArray *expect = album[@"expect"];
    CHECK(album[@"path"] == [NSNull null] && [album[@"field"] isEqual:@"ALBUM"] && [album[@"source"] isEqual:@"mb"] &&
              expect.count == 2 && [expect[0][@"paths"] isEqual:(@[ @"01 one.flac", @"02 Two.flac" ])] &&
              [expect[1][@"value"] isEqual:@[ @"Fixture album" ]],
          "an album change: path null, expect the album's current list, every file covered");
    NSDictionary *label = changes[1];
    CHECK([label[@"field"] isEqual:@"LABEL"] && [label[@"source"] isEqual:@"user"] && [label[@"value"] count] == 0,
          "a removal: source user, value []");
    NSDictionary *mbid = changes[2];
    NSArray *idExpect = mbid[@"expect"];
    CHECK([mbid[@"field"] isEqual:@"MUSICBRAINZ_ALBUMID"] && idExpect.count == 2 &&
              [idExpect[0][@"value"] isEqual:@[ @"cccccccc-1111-2222-3333-444444444444" ]] &&
              [idExpect[1][@"paths"] isEqual:(@[ @"02 Two.flac", @"03 Three.m4a" ])],
          "an album ID pick on a mixed album: offered, expect covering every file (the CLI fills the empty ones)");
    NSDictionary *track = changes[3];
    CHECK([track[@"path"] isEqual:@"01 one.flac"] && [track[@"expect"] isEqual:@[ @"one" ]] && [track[@"value"] isEqual:@[ @"One" ]],
          "a track change: expect the current value shown");
    NSDictionary *typed = changes[4];
    CHECK([typed[@"source"] isEqual:@"user"] && [typed[@"value"] isEqual:(@[ @"Typed", @"Artist" ])] &&
              [typed[@"expect"] isEqual:@[ @"FIXTURE ARTIST" ]],
          "a typed artist: split, source user");
    CHECK(file.json.find("\\/") == std::string::npos, "slashes are not escaped");

    NSMutableArray *noSources = fixture();
    entry(noSources)[@"sources"] = [@[ @{@"key" : @"current", @"label" : [NSNull null]} ] mutableCopy];
    TagReviewModel n;
    n.open(parsed(noSources));
    n.pickTyped(kT1, "TITLE", "x");
    NSDictionary *nr = choicesJson(n.choicesFile());
    CHECK(nr[@"releases"][@"mb"] == [NSNull null] && nr[@"releases"][@"discogs"] == [NSNull null],
          "absent sources: releases null");

    NSMutableArray *odd = fixture();
    entry(odd)[@"files_from"] = @"elsewhere";
    TagReviewModel o;
    o.open(parsed(odd));
    o.pickTyped(kT1, "TITLE", "x");
    CHECK(!o.choicesFile().ok && !o.applyState().enabled, "an unknown files_from: no file, Apply disabled");
}

static void testApplyStateAndUndo() {
    g_context = "apply-undo";
    struct Row {
        const char *status;
        const char *filesFrom;
        const char *issue;
        bool pick;
        const char *title;
        bool enabled;
    } rows[] = {
        {"proposed", "income", nullptr, true, "Store for Execute", true},
        {"approved", "income", nullptr, true, "Store for Execute", true},
        {"placed", "library", nullptr, true, "Write tags", true},
        {"placed", "library", nullptr, false, "Write tags", false},
        {"placing", "income", nullptr, true, "Store for Execute", false},
        {"new", "income", nullptr, true, "Store for Execute", false},
        {"rejected", "income", nullptr, true, "Store for Execute", false},
        {"placed", "library", "write_in_progress", true, "Write tags", false},
        {"placed", "library", "recovery_pending", false, "Write tags", false},
    };
    int ok = 0;
    for (const Row &r : rows) {
        NSMutableArray *data = fixture();
        entry(data)[@"status"] = @(r.status);
        entry(data)[@"files_from"] = @(r.filesFrom);
        if (r.issue) [entry(data)[@"issues"] addObject:@(r.issue)];
        TagReviewModel m;
        m.open(parsed(data));
        if (r.pick) m.pickCandidate(kT1, "TITLE", TagSource::Mb);
        TagApplyState s = m.applyState();
        if (s.title == r.title && s.enabled == r.enabled && s.enabled == s.why.empty()) ok++;
        else printf("  %s %s: '%s' %d '%s'\n", r.status, r.filesFrom, s.title.c_str(), s.enabled, s.why.c_str());
    }
    CHECK_EQ(ok, (int)(sizeof rows / sizeof rows[0]),
             "Apply: titled by files_from; disabled while placing, new, rejected, owed recovery, a write running, no picks");
    NSMutableArray *running = fixture();
    [entry(running)[@"issues"] addObject:@"write_in_progress"];
    TagReviewModel wip;
    wip.open(parsed(running));
    CHECK(wip.release().writeInProgress && wip.picksEnabled() &&
              wip.pickCandidate(kT1, "TITLE", TagSource::Mb) == TagPickStatus::Ok && !wip.applyState().enabled,
          "write_in_progress: picks kept and allowed, Apply disabled");

    // The undo list: done records, newest first (as given), at most 20, library only.
    NSMutableArray *lib = fixture();
    entry(lib)[@"files_from"] = @"library";
    NSMutableArray *undo = [NSMutableArray array];
    for (int i = 25; i >= 1; i--) {
        [undo addObject:@{@"undo_id" : [NSString stringWithFormat:@"u%02d", i],
                          @"ts" : [NSString stringWithFormat:@"2026-12-%02dT10:00:00", i],
                          @"tag_changes" : @(i),
                          @"state" : i == 24 ? @"rolled_back" : i == 23 ? @"pending" : @"done"}];
    }
    entry(lib)[@"undo"] = undo;
    std::vector<TagUndoRecord> menu = tagUndoMenu(parsed(lib));
    CHECK(menu.size() == 20 && menu[0].undoId == "u25" && menu[1].undoId == "u22" && menu.back().undoId == "u04",
          "done records only, newest first, at most 20");
    CHECK(tagUndoLabel(menu[0]) == "2026-12-25T10:00:00, 25 tag changes" &&
              tagUndoLabel(TagUndoRecord{"u1", "2026-12-01T10:00:00", "done", 1}) == "2026-12-01T10:00:00, 1 tag change",
          "an undo entry: when, and how many changes");
    NSMutableArray *income = fixture();
    entry(income)[@"undo"] = undo;
    CHECK(tagUndoMenu(parsed(income)).empty(), "no undo before placement");
}

static void testTagApplyReply() {
    g_context = "tag-apply-reply";
    TagApplyReply r = parseTagApplyReply(jsonOf(json(R"JSON({"id": "itk_000a0003", "root_path": "/r/a", "release_dir": null,
      "mode": "stored", "recovered": null,
      "applied": [{"path": "01 one.flac", "field": "TITLE", "scope": "track", "before": ["one"], "after": ["One"], "source": "mb"}],
      "skipped": [{"path": null, "field": "ALBUM", "scope": "album", "reason": "bad_expect"},
                  {"path": "02 Two.flac", "field": "TITLE", "scope": "track", "reason": "future_reason"}],
      "target_path": {"before": "/lib/A/Old", "after": "/lib/A/New"},
      "replaced_spellings": ["Fixture Artist"], "undo_id": null, "issues": []})JSON")));
    CHECK(r.ok && r.mode == "stored" && r.id == "itk_000a0003" && r.releaseDir.empty() && r.undoId.empty() &&
              r.recovered.empty(),
          "the reply's scalars; nulls empty");
    CHECK(r.applied.size() == 1 && r.applied[0].after == TagValue({"One"}) && r.applied[0].source == "mb",
          "applied rows");
    CHECK(r.skipped.size() == 2 && r.skipped[0].pathNull && tagSkippedText(r.skipped[0].reason) ==
                                                                 "the album's files changed since the window read them" &&
              tagSkippedText(r.skipped[1].reason) == "future_reason",
          "skipped rows: a whole album change has path null; reasons in words, unknown as given");
    CHECK(r.hasTargetPath && r.targetBefore == "/lib/A/Old" && r.targetAfter == "/lib/A/New", "target_path");
    CHECK(r.replacedSpellings == std::vector<std::string>{"Fixture Artist"}, "replaced_spellings, the array");
    CHECK(!parseTagApplyReply(Json()).ok && !parseTagApplyReply(jsonOf([NSNull null])).ok && !parseTagApplyReply(jsonOf(@[])).ok &&
              !parseTagApplyReply(jsonOf(@{@"applied" : @[]})).ok,
          "null data (every exit 2), not an object, no mode: errors");
}

static void testWindowHelpers() {
    g_context = "window-helpers";
    const TagRelease t = parsed(fixture());
    const TagColumns all = tagColumns(t);
    CHECK(tagVisibleColumns(all) == std::vector<TagColumn>({TagColumn::Field, TagColumn::Current, TagColumn::Mb,
                                                            TagColumn::Discogs, TagColumn::Canonical, TagColumn::NewValue}),
          "every column, in order");
    TagColumns mbOnly;
    mbOnly.mb = true;
    CHECK(tagVisibleColumns(mbOnly) ==
              std::vector<TagColumn>({TagColumn::Field, TagColumn::Current, TagColumn::Mb, TagColumn::NewValue}),
          "absent sources have no column");
    for (TagSource s : {TagSource::Current, TagSource::Mb, TagSource::Discogs, TagSource::Canonical}) {
        CHECK(tagColumnSource(tagSourceColumn(s)) == s, "source to column and back");
    }
    CHECK(tagColumnSource(TagColumn::Field) == TagSource::Unknown && tagColumnSource(TagColumn::NewValue) == TagSource::Unknown &&
              tagSourceColumn(TagSource::User) == TagColumn::Field,
          "Field and New value take no source; a typed source has no column");

    const TagFieldRow &title = *t.row(kT1, "TITLE");    // mb and discogs
    const TagFieldRow &artist = *t.row(kT1, "ARTIST");  // canonical only
    CHECK(tagStepCell(title, all, TagColumn::Current, 1) == TagColumn::Mb, "Right from Current: MusicBrainz");
    CHECK(tagStepCell(title, all, TagColumn::Mb, 1) == TagColumn::Discogs, "Right from MusicBrainz: Discogs");
    CHECK(tagStepCell(title, all, TagColumn::Discogs, 1) == TagColumn::Discogs, "no candidate further right: stays");
    CHECK(tagStepCell(title, all, TagColumn::Discogs, -1) == TagColumn::Mb, "Left from Discogs: MusicBrainz");
    CHECK(tagStepCell(title, all, TagColumn::Mb, -1) == TagColumn::Current, "Left from MusicBrainz: Current");
    CHECK(tagStepCell(title, all, TagColumn::Current, -1) == TagColumn::Current, "Left from Current: stays");
    CHECK(tagStepCell(artist, all, TagColumn::Current, 1) == TagColumn::Canonical, "empty cells are skipped");
    CHECK(tagStepCell(artist, all, TagColumn::Canonical, -1) == TagColumn::Current, "and skipped going left");
    CHECK(tagStepCell(title, all, TagColumn::Field, 1) == TagColumn::Current &&
              tagStepCell(title, all, TagColumn::NewValue, -1) == TagColumn::Current &&
              tagStepCell(title, mbOnly, TagColumn::Discogs, -1) == TagColumn::Current,
          "from a column that takes no pick, or a hidden one: Current");
    CHECK(tagStepCell(title, all, TagColumn::Mb, 0) == TagColumn::Mb, "no direction: stays");

    CHECK(tagWindowTitle(t) == "Review tags: Fixture Artist \xE2\x80\x93 Fixture Album", "the window title before placement");
    TagRelease lib = t;
    lib.filesFrom = TagFilesFrom::Library;
    CHECK(tagWindowTitle(lib) == "Edit library tags: Fixture Artist \xE2\x80\x93 Fixture Album", "and after");
    CHECK(tagStatusLine(t) == "Status: proposed \xC2\xB7 Read from the download files", "the status line");
    TagRelease noStatus = t;
    noStatus.status.clear();
    CHECK(tagStatusLine(noStatus) == "Read from the download files", "no status: the files line alone");
    CHECK(tagStatusChangeLine("approved", "placing") == "The status changed from approved to placing since this window opened",
          "a status change");
    CHECK(tagStatusChangeLine("approved", "approved").empty() && tagStatusChangeLine("", "placing").empty() &&
              tagStatusChangeLine("approved", "").empty(),
          "no line for the same or an unknown status");

    CHECK(tagHeaderIssueLines(t) == std::vector<std::string>({"Discogs: not in the cache yet", "beets_error: fixture"}),
          "header issues in words, unknown as given");
    TagRelease states = t;
    states.issues.push_back("recovery_pending");
    states.issues.push_back("write_in_progress");
    states.choices.present = states.choices.stale = true;
    CHECK(tagHeaderIssueLines(states) == std::vector<std::string>({"Discogs: not in the cache yet", "beets_error: fixture",
                                                                   kTagStaleChoicesLine}),
          "recovery_pending and write_in_progress are left to their rows; the stale line last");

    CHECK(tagTrackNote(*t.trackAt(kT3)) == "Tags can't be changed in this format yet (m4a, Ogg, APE, WavPack, DFF)",
          "a file that takes no writes: its reason, capitalised");
    CHECK(tagTrackNote(*t.trackAt(kT1)).empty(), "a writable file: no note");
    TagTrack noReason = *t.trackAt(kT3);
    noReason.notWritableReason.clear();
    CHECK(tagTrackNote(noReason) == "This file takes no tag writes", "no reason given");
    CHECK(tagRememberNamesText({"Fixture \xC3\x84rtist", "Guest"}) == "Saves: Fixture \xC3\x84rtist, Guest" &&
              tagRememberNamesText({}).empty(),
          "the names the spelling checkbox saves");

    CHECK(tagElapsedText(0) == "0:00" && tagElapsedText(7.9) == "0:07" && tagElapsedText(59) == "0:59" &&
              tagElapsedText(60) == "1:00" && tagElapsedText(725) == "12:05" && tagElapsedText(3723) == "1:02:03" &&
              tagElapsedText(-5) == "0:00",
          "elapsed time");
    CHECK(tagProgressText("Reading the files\xE2\x80\xA6", 12) == "Reading the files\xE2\x80\xA6 0:12" &&
              tagProgressText("Writing tags\xE2\x80\xA6", 72, "(a library write takes a few minutes)") ==
                  "Writing tags\xE2\x80\xA6 1:12 (a library write takes a few minutes)",
          "progress lines");

    TagApplyReply dry = parseTagApplyReply(jsonOf(json(R"JSON({"id": "itk_000a0003", "mode": "stored",
      "applied": [
        {"path": "01 one.flac", "field": "ALBUM", "scope": "album", "before": ["Fixture Album"], "after": ["Fixture Album!"], "source": "user"},
        {"path": "01 one.flac", "field": "TITLE", "scope": "track", "before": ["one"], "after": ["One"], "source": "mb"},
        {"path": "02 Two.flac", "field": "ALBUM", "scope": "album", "before": ["Fixture Album"], "after": ["Fixture Album!"], "source": "user"},
        {"path": "03 Three.m4a", "field": "ALBUM", "scope": "album", "before": ["Fixture album"], "after": ["Fixture Album!"], "source": "user"},
        {"path": "01 one.flac", "field": "LABEL", "scope": "album", "before": [], "after": ["Fixture Label"], "source": "discogs"},
        {"path": "02 Two.flac", "field": "DISCNUMBER", "scope": "track", "before": ["1"], "after": [], "source": "user"},
        {"path": "gone.flac", "field": "TITLE", "scope": "track", "before": ["x"], "after": ["y"], "source": "mb"}],
      "skipped": [{"path": "02 Two.flac", "field": "TITLE", "scope": "track", "reason": "conflict"},
                  {"path": null, "field": "DATE", "scope": "album", "reason": "bad_expect"}],
      "target_path": {"before": "/lib/A/Old", "after": "/lib/A/New"}})JSON")));
    const TagPreview p = tagPreview(dry, t);
    CHECK(p.changes == 5 && p.title == "Preview: 5 changes", "album fields count once, track rows each");
    CHECK(p.lines == std::vector<std::string>({
                         "The target folder changes from /lib/A/Old to /lib/A/New",
                         "ALBUM: Fixture Album \xE2\x86\x92 Fixture Album! (2 files)",
                         "ALBUM: Fixture album \xE2\x86\x92 Fixture Album! (1 file)",
                         "LABEL: (empty) \xE2\x86\x92 Fixture Label (1 file)",
                         "TITLE on 1.01  one: one \xE2\x86\x92 One",
                         "DISCNUMBER on 1.02  Two: 1 \xE2\x86\x92 (removed)",
                         "TITLE on gone.flac: x \xE2\x86\x92 y",
                         "Not changed: TITLE on 1.02  Two: the file's value changed since the window read it",
                         "Not changed: DATE: the album's files changed since the window read them",
                     }),
          "the target folder, album changes folded per value, track changes with their track, skipped rows");
    CHECK(p.info.find("stores these with the album") != std::string::npos, "a stored dry run: where they go");
    TagApplyReply nothing = parseTagApplyReply(jsonOf(json(R"JSON({"mode": "written", "applied": [], "skipped": [],
      "target_path": {"before": "/lib/A/Same", "after": "/lib/A/Same"}})JSON")));
    const TagPreview none = tagPreview(nothing, t);
    CHECK(none.changes == 0 && none.title == "Preview: nothing would change" && none.lines.empty(),
          "nothing to change; an unchanged target folder is not a line");
    CHECK(none.info == "Apply writes these to the library files now.", "a written dry run: the library files");
}

int main(void) {
    @autoreleasepool {
        testParse();
        testLayout();
        testCells();
        testPhrases();
        testHeader();
        testPicks();
        testAllBetter();
        testMerge();
        testStoredChoices();
        testChoicesFile();
        testApplyStateAndUndo();
        testTagApplyReply();
        testWindowHelpers();
    }
    TEST_MAIN_END();
}
