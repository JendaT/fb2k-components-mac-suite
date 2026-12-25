//
//  IntakeTagReview.mm
//  foo_jl_intake
//

#include "IntakeTagReview.h"

#include "IntakeJsonNS.h"

#include "intake/IntakePath.h"
#include "IntakePathNS.h"

#include <algorithm>
#include <cstdio>

namespace intake JL_HIDDEN {

namespace {

const char *const kAlbumMain[] = {"ALBUM", "ALBUMARTIST", "DATE", "LABEL", "CATALOGNUMBER"};
const char *const kAlbumIds[] = {"MUSICBRAINZ_ALBUMID", "DISCOGS_RELEASE_ID"};
const char *const kTrackMain[] = {"TITLE", "ARTIST", "TRACKNUMBER", "DISCNUMBER"};
const char *const kTrackId = "MUSICBRAINZ_TRACKID";

template <size_t N>
bool inList(const char *const (&list)[N], std::string_view value) {
    for (const char *item : list) {
        if (value == item) return true;
    }
    return false;
}

struct Phrase {
    const char *key;
    const char *text;
};

template <size_t N>
std::string phraseFor(const Phrase (&table)[N], std::string_view key) {
    for (const Phrase &p : table) {
        if (key == p.key) return p.text;
    }
    return std::string(key);
}

const Phrase kReasons[] = {
    {"fills", "fills an empty field"},
    {"removes_text", "removes words"},
    {"adds_text", "adds words"},
    {"substantive", "different text"},
    {"restores_diacritics", "restores accents"},
    {"drops_diacritics", "drops accents"},
    {"swaps_diacritics", "other accents"},
    {"fixes_case", "fixes capitals"},
    {"flattens_case", "all capitals or all lower case"},
    {"stylised_casing", "other capitals"},
    {"adds_punctuation", "adds punctuation"},
    {"drops_punctuation", "drops punctuation"},
    {"moves_punctuation", "moves punctuation"},
    {"typography", "punctuation style only"},
    {"whitespace", "spacing only"},
    {"more_precise", "more precise date"},
    {"less_precise", "less precise date"},
    {"date_format", "same date, written differently"},
    {"date_change", "another date"},
    {"number_change", "another number"},
    {"id_change", "changes an existing ID"},
    {"list_length", "another number of values"},
    {"id3v23_join", "same values, joined as ID3v2.3 stores them"},
};

const Phrase kIssues[] = {
    {"beets_unavailable", "MusicBrainz: beets is not available"},
    {"mb_release_not_found", "MusicBrainz: release not found, or MusicBrainz not reachable"},
    {"shim_timeout", "MusicBrainz: the lookup took too long"},
    {"mb_offline_miss", "MusicBrainz: not in the cache yet"},
    {"mb_weak_match", "MusicBrainz: only a weak match, shown as an alternative"},
    {"discogs_token_missing", "Discogs: no token set"},
    {"discogs_token_file_mode", "Discogs: the token file can be read by others, so it is not used"},
    {"discogs_unreachable", "Discogs: not reachable"},
    {"discogs_offline_miss", "Discogs: not in the cache yet"},
    {"discogs_release_not_found", "Discogs: release not found"},
    {"discogs_weak_match", "Discogs: only weak matches, shown as alternatives"},
    {"recovery_pending", "An earlier tag write was interrupted"},
    {"write_in_progress", "A tag write is running on this album"},
};

const Phrase kNotWritable[] = {
    {"fsha1_key", "tags can't be changed in this format yet (m4a, Ogg, APE, WavPack, DFF)"},
    {"id3_unsupported", "its ID3 tag can't be written safely"},
    {"unsupported_format", "the tag helper can't write this format"},
    {"unreadable", "the file can't be read"},
};

const Phrase kSkipped[] = {
    {"conflict", "the file's value changed since the window read it"},
    {"changed_since", "changed since that write"},
    {"not_writable", "the file takes no tag writes"},
    {"bad_path", "not a file of this release"},
    {"bad_expect", "the album's files changed since the window read them"},
    {"unknown_field", "not a field at this level"},
    {"ambiguous", "the sources disagree on a better value"},
    {"weak_match", "only a weak MusicBrainz match"},
};

// --- JSON helpers ---

bool isJsonBool(id value) {
    return value != nil && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

bool isJsonNumber(id value) {
    return [value isKindOfClass:[NSNumber class]] && !isJsonBool(value);
}

bool getString(id value, std::string &out) {
    if (![value isKindOfClass:[NSString class]]) return false;
    copyUTF8(value, out);
    return true;
}

// A string, or "" for null or absent; false for any other type.
bool getStringOrNull(id value, std::string &out) {
    out.clear();
    if (value == nil || value == [NSNull null]) return true;
    return getString(value, out);
}

// A string or a number as text (Discogs ids), "" for null.
std::string idText(id value) {
    std::string out;
    if (getString(value, out)) return out;
    if (isJsonNumber(value)) {
        copyUTF8([(NSNumber *)value stringValue], out);
    }
    return out;
}

bool getStringList(id value, std::vector<std::string> &out) {
    out.clear();
    if (![value isKindOfClass:[NSArray class]]) return false;
    for (id item in (NSArray *)value) {
        std::string s;
        if (!getString(item, s)) return false;
        out.push_back(std::move(s));
    }
    return true;
}

int intOrZero(id value) {
    return isJsonNumber(value) ? [(NSNumber *)value intValue] : 0;
}

NSArray *arrayOf(id value) {
    return [value isKindOfClass:[NSArray class]] ? (NSArray *)value : @[];
}

TagHint hintFromKey(std::string_view key) {
    if (key == "better") return TagHint::Better;
    if (key == "worse") return TagHint::Worse;
    if (key == "neutral") return TagHint::Neutral;
    if (key == "different") return TagHint::Different;
    return TagHint::Unknown;
}

TagAlignment alignmentFromKey(id value) {
    std::string key;
    getString(value, key);
    if (key == "full") return TagAlignment::Full;
    if (key == "partial") return TagAlignment::Partial;
    return TagAlignment::None;
}

bool parseCandidates(id value, std::vector<TagCandidate> &out, size_t &skipped) {
    if (![value isKindOfClass:[NSArray class]]) return false;
    for (id item in (NSArray *)value) {
        if (![item isKindOfClass:[NSDictionary class]]) {
            skipped++;
            continue;
        }
        NSDictionary *d = item;
        TagCandidate c;
        if (!getString(d[@"source"], c.sourceKey) || !getStringList(d[@"value"], c.value)) {
            skipped++;
            continue;
        }
        c.source = tagSourceFromKey(c.sourceKey);
        getString(d[@"hint"], c.hintRaw);
        c.hint = hintFromKey(c.hintRaw);
        getStringList(d[@"reasons"], c.reasons);
        std::vector<std::string> agree;
        getStringList(d[@"agree"], agree);
        for (const std::string &a : agree) c.agree.push_back(tagSourceFromKey(a));
        out.push_back(std::move(c));
    }
    return true;
}

std::vector<TagAlternative> parseAlternatives(id value) {
    std::vector<TagAlternative> out;
    for (id item in arrayOf(value)) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = item;
        TagAlternative a;
        a.releaseId = idText(d[@"release_id"]);
        if (a.releaseId.empty()) continue;
        getString(d[@"title"], a.title);
        a.date = idText(d[@"date"]);
        getString(d[@"country"], a.country);
        getString(d[@"format"], a.format);
        getString(d[@"catno"], a.catno);
        if (isJsonNumber(d[@"distance"])) {
            a.hasDistance = true;
            a.distance = [d[@"distance"] doubleValue];
        }
        if (isJsonNumber(d[@"track_count"])) a.trackCount = [d[@"track_count"] intValue];
        out.push_back(std::move(a));
    }
    return out;
}

void parseSources(id value, TagRelease &r) {
    for (id item in arrayOf(value)) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = item;
        std::string key;
        if (!getString(d[@"key"], key)) continue;
        if (key == "current") {
            std::string label;
            getString(d[@"label"], label);
            r.tidal = label == "tidal";
        } else if (key == "mb" || key == "discogs") {
            TagSourceRelease &s = key == "mb" ? r.mb : r.discogs;
            s.present = true;
            s.releaseId = idText(d[@"release_id"]);
            if (isJsonNumber(d[@"distance"])) {
                s.hasDistance = true;
                s.distance = [d[@"distance"] doubleValue];
            }
            s.search = isJsonBool(d[@"search"]) && [d[@"search"] boolValue];
            s.alternatives = parseAlternatives(d[@"alternatives"]);
        } else if (key == "canonical") {
            r.canonical = true;
        }
    }
}

void parseChoices(id value, TagStoredChoices &c, size_t &skipped) {
    if (![value isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *d = value;
    c.present = true;
    c.stale = isJsonBool(d[@"stale"]) && [d[@"stale"] boolValue];
    getString(d[@"by"], c.by);
    getString(d[@"made_at"], c.madeAt);
    getStringOrNull(d[@"applied_at"], c.appliedAt);
    c.written = !c.appliedAt.empty();
    NSDictionary *releases = [d[@"releases"] isKindOfClass:[NSDictionary class]] ? d[@"releases"] : nil;
    c.releaseMb = idText(releases[@"mb"]);
    c.releaseDiscogs = idText(releases[@"discogs"]);
    for (id item in arrayOf(d[@"changes"])) {
        if (![item isKindOfClass:[NSDictionary class]]) {
            skipped++;
            continue;
        }
        NSDictionary *ch = item;
        TagStoredChange change;
        std::string source;
        if (!getStringOrNull(ch[@"path"], change.path) || !getString(ch[@"field"], change.field) ||
            !getString(ch[@"source"], source) || !getStringList(ch[@"value"], change.value)) {
            skipped++;
            continue;
        }
        change.source = tagSourceFromKey(source);
        c.changes.push_back(std::move(change));
    }
}

bool parseEntry(NSDictionary *d, TagRelease &r, std::string &error, size_t &skipped) {
    getStringOrNull(d[@"id"], r.id);
    getStringOrNull(d[@"root_path"], r.rootPath);
    getStringOrNull(d[@"release_dir"], r.releaseDir);
    getStringOrNull(d[@"status"], r.status);
    if (!getString(d[@"files_from"], r.filesFromRaw)) {
        error = "tags entry has no files_from";
        return false;
    }
    r.filesFrom = r.filesFromRaw == "income"    ? TagFilesFrom::Income
                  : r.filesFromRaw == "library" ? TagFilesFrom::Library
                                                : TagFilesFrom::Unknown;
    parseSources(d[@"sources"], r);
    NSDictionary *alignment = [d[@"alignment"] isKindOfClass:[NSDictionary class]] ? d[@"alignment"] : nil;
    r.mbAlignment = alignmentFromKey(alignment[@"mb"]);
    r.discogsAlignment = alignmentFromKey(alignment[@"discogs"]);

    if (![d[@"album"] isKindOfClass:[NSArray class]] || ![d[@"tracks"] isKindOfClass:[NSArray class]]) {
        error = "tags entry has no album or tracks array";
        return false;
    }
    for (id item in (NSArray *)d[@"album"]) {
        if (![item isKindOfClass:[NSDictionary class]]) {
            skipped++;
            continue;
        }
        NSDictionary *a = item;
        TagFieldRow row;
        if (!getString(a[@"field"], row.field) || row.field.empty() || r.row("", row.field)) {
            skipped++;
            continue;
        }
        getStringOrNull(a[@"alias"], row.alias);
        bool good = [a[@"current"] isKindOfClass:[NSArray class]];
        for (id g in arrayOf(a[@"current"])) {
            TagCurrentGroup group;
            if (![g isKindOfClass:[NSDictionary class]] || !getStringList(g[@"value"], group.value) ||
                !getStringList(g[@"paths"], group.paths)) {
                good = false;
                break;
            }
            row.current.push_back(std::move(group));
        }
        if (!good || !parseCandidates(a[@"candidates"], row.candidates, skipped)) {
            skipped++;
            continue;
        }
        r.album.push_back(std::move(row));
    }
    for (id item in (NSArray *)d[@"tracks"]) {
        if (![item isKindOfClass:[NSDictionary class]]) {
            skipped++;
            continue;
        }
        NSDictionary *t = item;
        TagTrack track;
        if (!getString(t[@"path"], track.path) || track.path.empty() || r.trackAt(track.path)) {
            skipped++;
            continue;
        }
        track.disc = intOrZero(t[@"disc"]);
        track.track = intOrZero(t[@"track"]);
        track.writable = !isJsonBool(t[@"writable"]) || [t[@"writable"] boolValue];
        for (id f in arrayOf(t[@"fields"])) {
            if (![f isKindOfClass:[NSDictionary class]]) {
                skipped++;
                continue;
            }
            NSDictionary *fd = f;
            TagFieldRow row;
            row.path = track.path;
            TagCurrentGroup group;
            if (!getString(fd[@"field"], row.field) || row.field.empty() || track.field(row.field) ||
                !getStringList(fd[@"current"], group.value) ||
                !parseCandidates(fd[@"candidates"], row.candidates, skipped)) {
                skipped++;
                continue;
            }
            getStringOrNull(fd[@"alias"], row.alias);
            group.paths.push_back(track.path);
            row.current.push_back(std::move(group));
            row.writable = track.writable;
            track.fields.push_back(std::move(row));
        }
        r.tracks.push_back(std::move(track));
    }
    for (id item in arrayOf(d[@"not_writable"])) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        std::string path, reason;
        if (!getString(item[@"path"], path)) continue;
        getString(item[@"reason"], reason);
        r.notWritable.emplace_back(path, reason);
        for (TagTrack &track : r.tracks) {
            if (track.path != path) continue;
            track.writable = false;
            track.notWritableReason = reason;
            for (TagFieldRow &row : track.fields) row.writable = false;
        }
    }
    parseChoices(d[@"choices"], r.choices, skipped);
    for (id item in arrayOf(d[@"undo"])) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        TagUndoRecord u;
        if (!getString(item[@"undo_id"], u.undoId)) continue;
        getString(item[@"ts"], u.ts);
        getString(item[@"state"], u.state);
        u.tagChanges = intOrZero(item[@"tag_changes"]);
        r.undo.push_back(std::move(u));
    }
    for (id item in arrayOf(d[@"issues"])) {
        std::string issue;
        if (!getString(item, issue)) continue;
        if (issue == "recovery_pending") r.recoveryPending = true;
        if (issue == "write_in_progress") r.writeInProgress = true;
        r.issues.push_back(std::move(issue));
    }
    return true;
}

std::string pathKey(std::string_view path) {
    std::string out;
    return normalizePath(path, out) == PathStatus::Ok ? out : std::string(path);
}

std::string lastComponent(const std::string &path) {
    size_t end = path.size();
    while (end > 1 && path[end - 1] == '/') end--;
    const size_t slash = path.rfind('/', end - 1);
    return slash == std::string::npos ? path.substr(0, end) : path.substr(slash + 1, end - slash - 1);
}

std::string capitalised(std::string text) {
    if (!text.empty() && text[0] >= 'a' && text[0] <= 'z') text[0] = char(text[0] - 'a' + 'A');
    return text;
}

std::string plural(size_t n, const char *one, const char *many) {
    return std::to_string(n) + " " + (n == 1 ? one : many);
}

const TagAlignment *alignmentOf(const TagRelease &r, TagSource source) {
    if (source == TagSource::Mb) return &r.mbAlignment;
    if (source == TagSource::Discogs) return &r.discogsAlignment;
    return nullptr;
}

// A track the source gave any value for (the reply has no per-track
// alignment; a matched track whose values all equal the file's has no
// candidate and is not counted).
bool trackHasSource(const TagTrack &track, TagSource source) {
    for (const TagFieldRow &row : track.fields) {
        if (row.candidate(source)) return true;
    }
    return false;
}

bool isCandidateSource(TagSource s) {
    return s == TagSource::Mb || s == TagSource::Discogs || s == TagSource::Canonical;
}

const TagStoredChange *storedChange(const TagStoredChoices &c, const std::string &path, const std::string &field) {
    for (const TagStoredChange &ch : c.changes) {
        if (ch.path == path && ch.field == field) return &ch;
    }
    return nullptr;
}

NSArray *nsList(const TagValue &value) {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:value.size()];
    for (const std::string &s : value) {
        NSString *ns = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
        [out addObject:ns ?: @""];
    }
    return out;
}

NSString *nsText(const std::string &s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] ?: @"";
}

} // anonymous namespace

// --- vocabulary ---

const char *const kTagFixesCaseNeutralTip =
    "Fixes capitals, but only one source writes it this way, so Pick all better leaves it";
const char *const kTagStaleChoicesLine = "Stored picks were made for another release; check them";

const char *tagSourceKey(TagSource source) {
    switch (source) {
        case TagSource::Current: return "current";
        case TagSource::Mb: return "mb";
        case TagSource::Discogs: return "discogs";
        case TagSource::Canonical: return "canonical";
        case TagSource::User: return "user";
        case TagSource::Undo: return "undo";
        case TagSource::Unknown: break;
    }
    return "";
}

TagSource tagSourceFromKey(std::string_view key) {
    if (key == "mb") return TagSource::Mb;
    if (key == "discogs") return TagSource::Discogs;
    if (key == "canonical") return TagSource::Canonical;
    if (key == "user") return TagSource::User;
    if (key == "current") return TagSource::Current;
    if (key == "undo") return TagSource::Undo;
    return TagSource::Unknown;
}

const char *tagSourceTitle(TagSource source) {
    switch (source) {
        case TagSource::Current: return "Current";
        case TagSource::Mb: return "MusicBrainz";
        case TagSource::Discogs: return "Discogs";
        case TagSource::Canonical: return "Spelling list";
        case TagSource::User: return "Typed";
        case TagSource::Undo: return "Undo";
        case TagSource::Unknown: break;
    }
    return "";
}

const char *tagHintWord(TagHint hint) {
    switch (hint) {
        case TagHint::Better: return "better";
        case TagHint::Worse: return "worse";
        case TagHint::Neutral: return "neutral";
        case TagHint::Different: return "different";
        case TagHint::Unknown: break;
    }
    return "";
}

TagHintColour tagHintColour(TagHint hint) {
    switch (hint) {
        case TagHint::Better: return TagHintColour::Green;
        case TagHint::Worse: return TagHintColour::Red;
        case TagHint::Neutral: return TagHintColour::Grey;
        case TagHint::Different: return TagHintColour::Orange;
        case TagHint::Unknown: break;
    }
    return TagHintColour::None;
}

std::string tagValueText(const TagValue &value) {
    std::string out;
    for (size_t i = 0; i < value.size(); i++) {
        if (i) out += "; ";
        out += value[i];
    }
    return out;
}

bool tagIsArtistField(std::string_view field) {
    return field == "ARTIST" || field == "ALBUMARTIST";
}

bool tagIsAlbumField(std::string_view field) {
    return inList(kAlbumMain, field) || inList(kAlbumIds, field);
}

TagValue tagTypedValue(std::string_view field, std::string_view text) {
    TagValue out;
    if (text.empty()) return out;
    if (!tagIsArtistField(field)) {
        out.emplace_back(text);
        return out;
    }
    size_t start = 0;
    while (true) {
        const size_t sep = text.find("; ", start);
        std::string_view part = text.substr(start, sep == std::string_view::npos ? std::string_view::npos : sep - start);
        if (!part.empty()) out.emplace_back(part);
        if (sep == std::string_view::npos) break;
        start = sep + 2;
    }
    return out;
}

std::string tagReasonText(std::string_view reason) { return phraseFor(kReasons, reason); }
std::string tagIssueText(std::string_view issue) { return phraseFor(kIssues, issue); }
std::string tagNotWritableText(std::string_view reason) { return phraseFor(kNotWritable, reason); }
std::string tagSkippedText(std::string_view reason) { return phraseFor(kSkipped, reason); }

// --- reply structs ---

const TagCandidate *TagFieldRow::candidate(TagSource source) const {
    for (const TagCandidate &c : candidates) {
        if (c.source == source) return &c;
    }
    return nullptr;
}

const TagFieldRow *TagTrack::field(std::string_view name) const {
    for (const TagFieldRow &row : fields) {
        if (row.field == name) return &row;
    }
    return nullptr;
}

const TagFieldRow *TagRelease::row(std::string_view path, std::string_view field) const {
    if (path.empty()) {
        for (const TagFieldRow &r : album) {
            if (r.field == field) return &r;
        }
        return nullptr;
    }
    const TagTrack *t = trackAt(path);
    return t ? t->field(field) : nullptr;
}

const TagTrack *TagRelease::trackAt(std::string_view path) const {
    for (const TagTrack &t : tracks) {
        if (t.path == path) return &t;
    }
    return nullptr;
}

TagsParseResult parseTagsReply(const Json &json, const TagReleaseRef &want) {
    const id data = foundationValue(json);
    TagsParseResult out;
    @autoreleasepool {
        if (![data isKindOfClass:[NSArray class]]) {
            out.error = data == nil || data == [NSNull null] ? "tags data is null" : "tags data is not an array";
            return out;
        }
        std::vector<NSDictionary *> entries;
        for (id item in (NSArray *)data) {
            if ([item isKindOfClass:[NSDictionary class]]) entries.push_back(item);
        }
        std::vector<NSDictionary *> matches;
        if (!want.id.empty()) {
            for (NSDictionary *e : entries) {
                std::string id;
                if (getString(e[@"id"], id) && id == want.id) matches.push_back(e);
            }
        } else if (!want.releaseDir.empty()) {
            const std::string key = pathKey(want.releaseDir);
            for (NSDictionary *e : entries) {
                std::string dir;
                if (getString(e[@"release_dir"], dir) && pathKey(dir) == key) matches.push_back(e);
            }
            if (matches.empty() && entries.size() == 1) matches = entries;
        } else {
            matches = entries;
        }
        const std::string what = !want.id.empty() ? want.id : !want.releaseDir.empty() ? want.releaseDir : "the release";
        if (matches.empty()) {
            out.error = "tags data has no entry for " + what;
            return out;
        }
        if (matches.size() > 1) {
            out.error = "tags data has " + std::to_string(matches.size()) + " entries for " + what;
            return out;
        }
        out.ok = parseEntry(matches[0], out.release, out.error, out.skipped);
    }
    return out;
}

TagApplyReply parseTagApplyReply(const Json &json) {
    const id data = foundationValue(json);
    TagApplyReply out;
    @autoreleasepool {
        if (![data isKindOfClass:[NSDictionary class]]) {
            out.error = data == nil || data == [NSNull null] ? "tag-apply data is null" : "tag-apply data is not an object";
            return out;
        }
        NSDictionary *d = data;
        if (!getString(d[@"mode"], out.mode)) {
            out.error = "tag-apply data has no mode";
            return out;
        }
        getStringOrNull(d[@"id"], out.id);
        getStringOrNull(d[@"root_path"], out.rootPath);
        getStringOrNull(d[@"release_dir"], out.releaseDir);
        getStringOrNull(d[@"recovered"], out.recovered);
        getStringOrNull(d[@"undo_id"], out.undoId);
        auto rows = [](id value, std::vector<TagApplyRow> &into) {
            for (id item in arrayOf(value)) {
                if (![item isKindOfClass:[NSDictionary class]]) continue;
                NSDictionary *r = item;
                TagApplyRow row;
                if (!getString(r[@"field"], row.field)) continue;
                if (r[@"path"] == nil || r[@"path"] == [NSNull null]) row.pathNull = true;
                else if (!getString(r[@"path"], row.path)) continue;
                getString(r[@"scope"], row.scope);
                getString(r[@"source"], row.source);
                getString(r[@"reason"], row.reason);
                getStringList(r[@"before"], row.before);
                getStringList(r[@"after"], row.after);
                into.push_back(std::move(row));
            }
        };
        rows(d[@"applied"], out.applied);
        rows(d[@"skipped"], out.skipped);
        if ([d[@"target_path"] isKindOfClass:[NSDictionary class]]) {
            out.hasTargetPath = true;
            getString(d[@"target_path"][@"before"], out.targetBefore);
            getString(d[@"target_path"][@"after"], out.targetAfter);
        }
        getStringList(d[@"replaced_spellings"], out.replacedSpellings);
        getStringList(d[@"issues"], out.issues);
        out.ok = true;
    }
    return out;
}

// --- layout and cells ---

std::string tagTrackLabel(const TagTrack &track) {
    std::string title;
    if (const TagFieldRow *t = track.field("TITLE")) {
        if (!t->current.empty()) title = tagValueText(t->current[0].value);
    }
    if (title.empty()) title = lastComponent(track.path);
    if (track.track <= 0) return title;
    char number[32];
    if (track.disc > 0) snprintf(number, sizeof number, "%d.%02d", track.disc, track.track);
    else snprintf(number, sizeof number, "%02d", track.track);
    return std::string(number) + "  " + title;
}

std::vector<TagGroup> tagGroups(const TagRelease &r) {
    std::vector<TagGroup> out;
    TagGroup album;
    album.kind = TagGroupKind::Album;
    album.title = "Album";
    for (const char *field : kAlbumMain) {
        if (r.row("", field)) album.rows.push_back({"", field, field});
    }
    for (const TagFieldRow &row : r.album) {
        if (!inList(kAlbumMain, row.field) && !inList(kAlbumIds, row.field)) {
            album.rows.push_back({"", row.field, row.field});
        }
    }
    out.push_back(std::move(album));

    const bool collapse = r.tracks.size() > kTagCollapseTracksAbove;
    for (const TagTrack &track : r.tracks) {
        TagGroup g;
        g.kind = TagGroupKind::Track;
        g.title = tagTrackLabel(track);
        g.trackPath = track.path;
        g.collapsed = collapse;
        for (const char *field : kTrackMain) {
            if (track.field(field)) g.rows.push_back({track.path, field, field});
        }
        for (const TagFieldRow &row : track.fields) {
            if (!inList(kTrackMain, row.field) && row.field != kTrackId) {
                g.rows.push_back({track.path, row.field, row.field});
            }
        }
        out.push_back(std::move(g));
    }

    TagGroup ids;
    ids.kind = TagGroupKind::Ids;
    ids.title = "IDs";
    ids.collapsed = true;
    for (const char *field : kAlbumIds) {
        if (r.row("", field)) ids.rows.push_back({"", field, field});
    }
    for (const TagTrack &track : r.tracks) {
        if (track.field(kTrackId)) ids.rows.push_back({track.path, kTrackId, tagTrackLabel(track)});
    }
    out.push_back(std::move(ids));
    return out;
}

TagColumns tagColumns(const TagRelease &r) {
    TagColumns c;
    c.currentTitle = r.tidal ? "Tidal" : "Current";
    c.mb = r.mb.present;
    c.discogs = r.discogs.present;
    c.canonical = r.canonical;
    return c;
}

TagCurrentCell tagCurrentCell(const TagFieldRow &row) {
    TagCurrentCell cell;
    if (row.current.size() == 1) {
        cell.text = tagValueText(row.current[0].value);
        return cell;
    }
    if (row.current.empty()) return cell;
    cell.mixed = true;
    cell.text = std::to_string(row.current.size()) + " values";
    for (const TagCurrentGroup &g : row.current) {
        if (!cell.tooltip.empty()) cell.tooltip += "\n";
        const std::string value = tagValueText(g.value);
        cell.tooltip += (value.empty() ? std::string("(empty)") : value) + ": ";
        for (size_t i = 0; i < g.paths.size(); i++) {
            if (i) cell.tooltip += ", ";
            cell.tooltip += g.paths[i];
        }
    }
    return cell;
}

std::vector<TagCurrentLine> tagCurrentLines(const TagFieldRow &row) {
    std::vector<TagCurrentLine> out;
    if (row.current.size() < 2) return out;
    for (const TagCurrentGroup &g : row.current) {
        TagCurrentLine line;
        const std::string value = tagValueText(g.value);
        line.text = value.empty() ? std::string("(empty)") : value;
        for (const std::string &path : g.paths) {
            if (!line.files.empty()) line.files += ", ";
            line.files += path;
            if (!line.tooltip.empty()) line.tooltip += "\n";
            line.tooltip += path;
        }
        if (g.paths.size() > 1) line.files = std::to_string(g.paths.size()) + " files: " + line.files;
        out.push_back(std::move(line));
    }
    return out;
}

TagCandidateCell tagCandidateCell(const TagFieldRow &row, TagSource source) {
    TagCandidateCell cell;
    const TagCandidate *c = row.candidate(source);
    if (!c) return cell;
    cell.present = true;
    cell.pickable = row.writable;
    cell.text = c->value.empty() ? std::string("(removed)") : tagValueText(c->value);
    cell.hint = c->hint;
    cell.hintWord = c->hint == TagHint::Unknown ? c->hintRaw : tagHintWord(c->hint);
    cell.colour = tagHintColour(c->hint);
    std::string reasons;
    bool fixesCase = false;
    for (const std::string &reason : c->reasons) {
        if (!reasons.empty()) reasons += ", ";
        reasons += tagReasonText(reason);
        if (reason == "fixes_case") fixesCase = true;
    }
    std::vector<std::string> lines;
    if (!cell.hintWord.empty()) lines.push_back(capitalised(cell.hintWord) + (reasons.empty() ? "" : ": " + reasons));
    else if (!reasons.empty()) lines.push_back(capitalised(reasons));
    if (fixesCase && c->hint == TagHint::Neutral) lines.push_back(kTagFixesCaseNeutralTip);
    std::string others;
    for (TagSource a : c->agree) {
        if (a == source || a == TagSource::Unknown) continue;
        if (!others.empty()) others += ", ";
        others += tagSourceTitle(a);
    }
    if (!others.empty()) {
        cell.othersAgree = true;
        lines.push_back("Same value from " + others);
    }
    for (const std::string &line : lines) {
        if (!cell.tooltip.empty()) cell.tooltip += "\n";
        cell.tooltip += line;
    }
    cell.accessibilityLabel = std::string(tagSourceTitle(source)) + ": " + cell.text;
    if (!cell.hintWord.empty()) cell.accessibilityLabel += ", " + cell.hintWord;
    return cell;
}

std::string tagReleaseTitle(const TagRelease &r) {
    auto first = [](const TagFieldRow *row) {
        for (const TagCurrentGroup &g : row ? row->current : std::vector<TagCurrentGroup>()) {
            std::string text = tagValueText(g.value);
            if (!text.empty()) return text;
        }
        return std::string();
    };
    std::string artist = first(r.row("", "ALBUMARTIST"));
    if (artist.empty() && !r.tracks.empty()) artist = first(r.tracks[0].field("ARTIST"));
    std::string album = first(r.row("", "ALBUM"));
    if (album.empty()) {
        const std::string &dir = !r.releaseDir.empty() ? r.releaseDir : r.rootPath;
        album = dir.empty() ? std::string("Unknown album") : lastComponent(dir);
    }
    return artist.empty() ? album : artist + " \xE2\x80\x93 " + album;
}

std::string tagFilesFromLine(const TagRelease &r) {
    switch (r.filesFrom) {
        case TagFilesFrom::Income: return "Read from the download files";
        case TagFilesFrom::Library: return "Read from the library files";
        case TagFilesFrom::Unknown: break;
    }
    return "Read from " + r.filesFromRaw;
}

std::string tagAlternativeLabel(const TagAlternative &a) {
    std::vector<std::string> parts;
    for (const std::string *s : {&a.date, &a.country, &a.format, &a.catno}) {
        if (!s->empty()) parts.push_back(*s);
    }
    if (a.trackCount >= 0) parts.push_back(plural(size_t(a.trackCount), "track", "tracks"));
    std::string out = a.title.empty() ? a.releaseId : a.title;
    if (parts.empty()) return out;
    out += " (";
    for (size_t i = 0; i < parts.size(); i++) {
        if (i) out += ", ";
        out += parts[i];
    }
    return out + ")";
}

std::string tagSourceLine(const TagRelease &r, TagSource source) {
    const TagSourceRelease *s = source == TagSource::Mb ? &r.mb : source == TagSource::Discogs ? &r.discogs : nullptr;
    if (!s || !s->present) return std::string();
    std::string line = std::string(tagSourceTitle(source)) + ": ";
    if (s->releaseId.empty()) {
        line += "no release taken";
        if (!s->alternatives.empty()) line += "; " + plural(s->alternatives.size(), "alternative", "alternatives");
        return line;
    }
    std::string name = s->releaseId;
    for (const TagAlternative &a : s->alternatives) {
        if (a.releaseId == s->releaseId) name = tagAlternativeLabel(a);
    }
    line += name;
    if (s->search && s->hasDistance) {
        char distance[32];
        snprintf(distance, sizeof distance, "%.2f", s->distance);
        line += std::string(", a search match at distance ") + distance;
    }
    const size_t total = r.tracks.size();
    switch (*alignmentOf(r, source)) {
        case TagAlignment::Full:
            line += ", all " + plural(total, "track", "tracks") + " matched";
            break;
        case TagAlignment::Partial: {
            size_t with = 0;
            for (const TagTrack &t : r.tracks) {
                if (trackHasSource(t, source)) with++;
            }
            line += ", partly matched (values for " + std::to_string(with) + " of " + plural(total, "track", "tracks") + ")";
            break;
        }
        case TagAlignment::None:
            line += ", no tracks matched";
            break;
    }
    return line;
}

std::vector<std::string> tagIssueLines(const TagRelease &r) {
    std::vector<std::string> out;
    for (const std::string &issue : r.issues) out.push_back(tagIssueText(issue));
    if (r.choices.present && r.choices.stale) out.push_back(kTagStaleChoicesLine);
    return out;
}

std::vector<TagUndoRecord> tagUndoMenu(const TagRelease &r) {
    std::vector<TagUndoRecord> out;
    if (r.filesFrom != TagFilesFrom::Library) return out;
    for (const TagUndoRecord &u : r.undo) {
        if (u.state != "done") continue;
        out.push_back(u);
        if (out.size() == kTagUndoMenuMax) break;
    }
    return out;
}

std::string tagUndoLabel(const TagUndoRecord &u) {
    return (u.ts.empty() ? u.undoId : u.ts) + ", " + plural(size_t(std::max(0, u.tagChanges)), "tag change", "tag changes");
}

// --- picks ---

std::string tagPickCheckText(const TagPick &p) {
    const std::string source = tagSourceTitle(p.source);
    switch (p.check) {
        case TagPickCheck::None: return std::string();
        case TagPickCheck::CurrentChanged: return "The current value changed since this pick; check it";
        case TagPickCheck::SourceChanged: return source + " now gives another value; check this pick";
        case TagPickCheck::SourceGone: return source + " no longer gives a value; check this pick";
        case TagPickCheck::RowGone: return "This file or field is no longer in the release; the pick is not sent";
        case TagPickCheck::NotWritable: return "This file takes no tag writes now; the pick is not sent";
        case TagPickCheck::Placed: return "The album was placed since this pick; check it";
        case TagPickCheck::StaleChoices: return "Stored for another release; check it";
    }
    return std::string();
}

TagNewValueCell tagNewValueCell(const TagPick *p) {
    TagNewValueCell cell;
    if (!p) return cell;
    cell.text = p->value.empty() ? std::string("(removed)") : tagValueText(p->value);
    std::vector<std::string> lines;
    if (p->hint == TagHint::Worse || p->hint == TagHint::Different) {
        cell.warning = true;
        lines.push_back(p->hint == TagHint::Worse ? "Worse than the current value" : "Different from the current value");
    }
    if (p->check != TagPickCheck::None) {
        cell.check = true;
        lines.push_back(tagPickCheckText(*p));
    }
    for (const std::string &line : lines) {
        if (!cell.tooltip.empty()) cell.tooltip += "\n";
        cell.tooltip += line;
    }
    return cell;
}

const TagPick *TagReviewModel::pick(std::string_view path, std::string_view field) const {
    auto it = picks_.find(Key(std::string(path), std::string(field)));
    return it == picks_.end() ? nullptr : &it->second;
}

TagPick TagReviewModel::makePick(const TagFieldRow &row, TagSource source, TagValue value) const {
    TagPick p;
    p.path = row.path;
    p.field = row.field;
    p.source = source;
    p.value = std::move(value);
    p.seenCurrent = row.current;
    if (isCandidateSource(source)) {
        if (const TagCandidate *c = row.candidate(source)) {
            p.hadSourceValue = true;
            p.seenSourceValue = c->value;
            if (c->value == p.value) p.hint = c->hint;
        }
    }
    return p;
}

bool TagReviewModel::sendable(const TagPick &p) const {
    const TagFieldRow *row = release_.row(p.path, p.field);
    return row && row->writable;
}

TagMergeSummary TagReviewModel::open(TagRelease release) {
    picks_.clear();
    dismissedStored_.clear();
    return merge(std::move(release));
}

TagMergeSummary TagReviewModel::merge(TagRelease release, MergeKind kind) {
    TagMergeSummary s;
    const TagStoredChoices &stored = release.choices;
    const bool storedLive = stored.present && !stored.written && release.filesFrom != TagFilesFrom::Library;
    for (auto it = picks_.begin(); it != picks_.end();) {
        TagPick &p = it->second;
        const TagFieldRow *row = release.row(p.path, p.field);
        const TagCandidate *cand = row && isCandidateSource(p.source) ? row->candidate(p.source) : nullptr;
        // An offline reply has no lookup sources at all: a MusicBrainz or
        // Discogs pick is neither gone nor changed until the lookup's reply
        // says so (the flow reads offline first after every write).
        const bool sourceUnread = (p.source == TagSource::Mb && !release.mb.present) ||
                                  (p.source == TagSource::Discogs && !release.discogs.present);
        if (p.applied) {
            const TagStoredChange *c = storedLive ? storedChange(stored, p.path, p.field) : nullptr;
            if (!c || c->value != p.value || c->source != p.source) {
                it = picks_.erase(it);
                s.dropped++;
                continue;
            }
            if (stored.stale && p.check == TagPickCheck::None) {
                p.check = TagPickCheck::StaleChoices;
                s.marked++;
            }
        } else {
            TagPickCheck why = TagPickCheck::None;
            if (!row) why = TagPickCheck::RowGone;
            else if (!row->writable) why = TagPickCheck::NotWritable;
            else if (kind == MergeKind::Reopen) why = TagPickCheck::Placed;
            else if (row->current != p.seenCurrent) why = TagPickCheck::CurrentChanged;
            else if (isCandidateSource(p.source) && !sourceUnread) {
                if (!cand) {
                    if (p.hadSourceValue) why = TagPickCheck::SourceGone;
                } else if (!p.hadSourceValue || cand->value != p.seenSourceValue) {
                    why = TagPickCheck::SourceChanged;
                }
            }
            if (why != TagPickCheck::None) {
                if (p.check == TagPickCheck::None) s.marked++;
                p.check = why;
            }
        }
        if (row) {
            p.seenCurrent = row->current;
            if (!sourceUnread) {
                p.hadSourceValue = cand != nullptr;
                p.seenSourceValue = cand ? cand->value : TagValue();
                if (cand && cand->value == p.value) p.hint = cand->hint;
            }
        }
        s.kept++;
        ++it;
    }
    // Dismissed stored changes stay dismissed only while they are stored.
    for (auto it = dismissedStored_.begin(); it != dismissedStored_.end();) {
        if (storedLive && storedChange(stored, it->first, it->second)) ++it;
        else it = dismissedStored_.erase(it);
    }
    if (storedLive) {
        for (const TagStoredChange &c : stored.changes) {
            const Key key(c.path, c.field);
            if (picks_.count(key) || dismissedStored_.count(key)) continue;
            TagPick p;
            if (const TagFieldRow *row = release.row(c.path, c.field)) {
                p = makePick(*row, c.source, c.value);
            } else {
                p.path = c.path;
                p.field = c.field;
                p.source = c.source;
                p.value = c.value;
                p.check = TagPickCheck::RowGone;
            }
            p.applied = true;
            if (stored.stale && p.check == TagPickCheck::None) p.check = TagPickCheck::StaleChoices;
            if (p.check != TagPickCheck::None) s.marked++;
            picks_.emplace(key, std::move(p));
            s.added++;
        }
    }
    release_ = std::move(release);
    return s;
}

TagPickStatus TagReviewModel::pickCandidate(std::string_view path, std::string_view field, TagSource source) {
    if (!picksEnabled()) return TagPickStatus::Disabled;
    const TagFieldRow *row = release_.row(path, field);
    if (!row) return TagPickStatus::NoSuchRow;
    if (!row->writable) return TagPickStatus::NotWritable;
    const TagCandidate *c = isCandidateSource(source) ? row->candidate(source) : nullptr;
    if (!c) return TagPickStatus::NoCandidate;
    TagPick p = makePick(*row, source, c->value);
    const Key key(row->path, row->field);
    auto it = picks_.find(key);
    if (it != picks_.end() && it->second.applied && it->second.source == source && it->second.value == p.value) {
        p.applied = true;  // the stored pick clicked again
    }
    picks_[key] = std::move(p);
    return TagPickStatus::Ok;
}

TagPickStatus TagReviewModel::pickCurrent(std::string_view path, std::string_view field) {
    if (!picksEnabled()) return TagPickStatus::Disabled;
    const Key key{std::string(path), std::string(field)};
    auto it = picks_.find(key);
    if (it != picks_.end()) {
        if (it->second.applied) dismissedStored_.insert(key);
        picks_.erase(it);
        return TagPickStatus::Ok;
    }
    return release_.row(path, field) ? TagPickStatus::Ok : TagPickStatus::NoSuchRow;
}

TagPickStatus TagReviewModel::pickTyped(std::string_view path, std::string_view field, std::string_view text) {
    if (!picksEnabled()) return TagPickStatus::Disabled;
    const TagFieldRow *row = release_.row(path, field);
    if (!row) return TagPickStatus::NoSuchRow;
    if (!row->writable) return TagPickStatus::NotWritable;
    picks_[Key(row->path, row->field)] = makePick(*row, TagSource::User, tagTypedValue(field, text));
    return TagPickStatus::Ok;
}

TagColumnPlan TagReviewModel::planColumn(TagSource source, std::string_view field) const {
    TagColumnPlan plan;
    plan.source = source;
    plan.field = std::string(field);
    plan.title = std::string("Use ") + tagSourceTitle(source) + " for " + plan.field + " on all tracks";
    if (tagIsAlbumField(field) || !isCandidateSource(source)) return plan;
    for (const TagTrack &track : release_.tracks) {
        if (!track.writable) continue;
        const TagFieldRow *row = track.field(field);
        if (row && row->candidate(source)) plan.paths.push_back(track.path);
        else if (!trackHasSource(track, source)) plan.leftOut.push_back(tagTrackLabel(track));
    }
    const TagAlignment *alignment = alignmentOf(release_, source);
    plan.asksFirst = alignment && *alignment != TagAlignment::Full;
    return plan;
}

size_t TagReviewModel::applyColumn(const TagColumnPlan &plan) {
    size_t n = 0;
    for (const std::string &path : plan.paths) {
        if (pickCandidate(path, plan.field, plan.source) == TagPickStatus::Ok) n++;
    }
    return n;
}

TagAllBetterResult TagReviewModel::applyAllBetter(const TagApplyReply &dryRun) {
    TagAllBetterResult out;
    for (const TagApplyRow &row : dryRun.skipped) {
        if (row.reason == "ambiguous" || row.reason == "weak_match") out.listed.push_back(row);
    }
    if (!picksEnabled()) return out;
    auto add = [this, &out](const TagFieldRow &row, TagSource source, const TagValue &value) {
        const Key key(row.path, row.field);
        if (picks_.count(key)) {
            out.alreadyPicked++;
            return;
        }
        if (!row.writable || !isCandidateSource(source)) return;
        picks_.emplace(key, makePick(row, source, value));
        out.added++;
    };
    // Album rows come per file: one album pick per field when they agree.
    std::vector<std::string> albumFields;
    for (const TagApplyRow &row : dryRun.applied) {
        const bool album = row.scope == "album" || row.pathNull;
        if (!album) {
            if (const TagFieldRow *r = release_.row(row.path, row.field)) add(*r, tagSourceFromKey(row.source), row.after);
            continue;
        }
        if (std::find(albumFields.begin(), albumFields.end(), row.field) == albumFields.end()) {
            albumFields.push_back(row.field);
        }
    }
    for (const std::string &field : albumFields) {
        const TagApplyRow *first = nullptr;
        bool agree = true;
        for (const TagApplyRow &row : dryRun.applied) {
            if (!(row.scope == "album" || row.pathNull) || row.field != field) continue;
            if (!first) first = &row;
            else if (row.after != first->after || row.source != first->source) agree = false;
        }
        const TagFieldRow *r = release_.row("", field);
        if (!agree || !r) {
            out.notFolded++;
            continue;
        }
        add(*r, tagSourceFromKey(first->source), first->after);
    }
    return out;
}

std::string tagAllBetterLine(const TagAllBetterResult &r) {
    std::string line = r.added == 0 ? std::string("No unpicked row has a better value")
                                    : "Picked " + plural(r.added, "better value", "better values");
    if (r.alreadyPicked > 0) {
        line += " (" + plural(r.alreadyPicked, "row", "rows") + " already picked kept as " +
                (r.alreadyPicked == 1 ? "it is)" : "they are)");
    }
    return line;
}

void TagReviewModel::markApplied(const TagApplyReply &reply) {
    if (reply.mode != "stored" && reply.mode != "written") return;
    for (const TagApplyRow &row : reply.applied) {
        const bool album = row.scope == "album" || row.pathNull;
        auto it = picks_.find(Key(album ? std::string() : row.path, row.field));
        if (it != picks_.end()) it->second.applied = true;
    }
    if (reply.mode == "stored") dismissedStored_.clear();
}

TagCounts TagReviewModel::counts() const {
    TagCounts c;
    for (const auto &[key, p] : picks_) {
        if (!p.applied) c.unapplied++;
        if (p.check != TagPickCheck::None) c.checks++;
        if (!sendable(p)) {
            c.leftOut++;
            continue;
        }
        c.picked++;
        if (p.hint == TagHint::Worse) c.worse++;
        if (p.hint == TagHint::Different) c.different++;
    }
    return c;
}

std::string TagReviewModel::footerText() const {
    const TagCounts c = counts();
    std::string out = c.picked == 0 ? std::string("No changes picked") : plural(c.picked, "change", "changes") + " picked";
    if (c.worse) out += ", " + std::to_string(c.worse) + " worse";
    if (c.different) out += ", " + std::to_string(c.different) + " different";
    if (c.leftOut) out += ", " + std::to_string(c.leftOut) + " not sent";
    return out;
}

bool TagReviewModel::hasUnappliedPicks() const {
    if (!dismissedStored_.empty()) return true;
    for (const auto &[key, p] : picks_) {
        if (!p.applied) return true;
    }
    return false;
}

size_t TagReviewModel::picksLostOnClose(TagRunningWrite running) const {
    size_t lost = 0;
    for (const auto &[key, p] : picks_) {
        const bool written = p.applied || (running == TagRunningWrite::Apply && sendable(p));
        if (!written) lost++;
    }
    if (lost == 0 && running == TagRunningWrite::None && !dismissedStored_.empty()) return 1;
    return lost;
}

TagApplyState TagReviewModel::applyState() const {
    TagApplyState s;
    s.title = release_.filesFrom == TagFilesFrom::Library ? "Write tags" : "Store for Execute";
    const std::string &status = release_.status;
    if (status == "placing") s.why = "Intake is placing this album now";
    else if (status == "new") s.why = "The album is not resolved yet";
    else if (status == "rejected") s.why = "The album was rejected";
    else if (release_.recoveryPending) s.why = "An earlier tag write was interrupted: finish it first";
    else if (release_.writeInProgress) s.why = "A tag write is running on this album";
    else if (release_.filesFrom == TagFilesFrom::Unknown) s.why = "Intake named no files to write";
    else if (counts().picked == 0) s.why = "No changes picked";
    s.enabled = s.why.empty();
    return s;
}

std::vector<std::string> TagReviewModel::rememberArtistNames() const {
    std::vector<std::string> out;
    for (const auto &[key, p] : picks_) {
        if (!tagIsArtistField(p.field) || p.source == TagSource::Canonical || !sendable(p)) continue;
        for (const std::string &name : p.value) {
            if (!name.empty() && std::find(out.begin(), out.end(), name) == out.end()) out.push_back(name);
        }
    }
    return out;
}

TagChoicesFile TagReviewModel::choicesFile() const {
    TagChoicesFile out;
    if (release_.filesFrom == TagFilesFrom::Unknown) {
        out.error = "the reply named no files_from";
        return out;
    }
    @autoreleasepool {
        NSMutableArray *changes = [NSMutableArray array];
        auto emit = [&](const TagFieldRow &row) {
            const TagPick *p = pick(row.path, row.field);
            if (!p) return;
            if (!row.writable) {
                out.leftOut++;
                return;
            }
            NSMutableDictionary *ch = [NSMutableDictionary dictionary];
            ch[@"field"] = nsText(row.field);
            ch[@"source"] = nsText(tagSourceKey(p->source));
            ch[@"value"] = nsList(p->value);
            if (row.album()) {
                ch[@"path"] = [NSNull null];
                NSMutableArray *expect = [NSMutableArray array];
                for (const TagCurrentGroup &g : row.current) {
                    [expect addObject:@{@"value" : nsList(g.value), @"paths" : nsList(g.paths)}];
                }
                ch[@"expect"] = expect;
            } else {
                ch[@"path"] = nsText(row.path);
                ch[@"expect"] = row.current.empty() ? @[] : nsList(row.current[0].value);
            }
            [changes addObject:ch];
        };
        for (const TagFieldRow &row : release_.album) emit(row);
        for (const TagTrack &track : release_.tracks) {
            for (const TagFieldRow &row : track.fields) emit(row);
        }
        for (const auto &[key, p] : picks_) {
            if (!release_.row(p.path, p.field)) out.leftOut++;
        }
        out.changes = changes.count;
        if (out.changes == 0) {
            out.error = "no changes picked";
            return out;
        }
        id mb = release_.mb.releaseId.empty() ? (id)[NSNull null] : nsText(release_.mb.releaseId);
        id discogs = release_.discogs.releaseId.empty() ? (id)[NSNull null] : nsText(release_.discogs.releaseId);
        NSDictionary *root = @{
            @"files_from" : nsText(release_.filesFromRaw),
            @"releases" : @{@"mb" : mb, @"discogs" : discogs},
            @"changes" : changes,
        };
        NSError *error = nil;
        NSData *json = [NSJSONSerialization dataWithJSONObject:root
                                                       options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
                                                         error:&error];
        if (!json) {
            out.error = "the choices could not be written as JSON";
            return out;
        }
        out.json.assign(static_cast<const char *>(json.bytes), json.length);
        out.ok = true;
    }
    return out;
}

// --- the window ---

std::vector<TagColumn> tagVisibleColumns(const TagColumns &c) {
    std::vector<TagColumn> out{TagColumn::Field, TagColumn::Current};
    if (c.mb) out.push_back(TagColumn::Mb);
    if (c.discogs) out.push_back(TagColumn::Discogs);
    if (c.canonical) out.push_back(TagColumn::Canonical);
    out.push_back(TagColumn::NewValue);
    return out;
}

TagSource tagColumnSource(TagColumn column) {
    switch (column) {
        case TagColumn::Current: return TagSource::Current;
        case TagColumn::Mb: return TagSource::Mb;
        case TagColumn::Discogs: return TagSource::Discogs;
        case TagColumn::Canonical: return TagSource::Canonical;
        case TagColumn::Field:
        case TagColumn::NewValue: break;
    }
    return TagSource::Unknown;
}

TagColumn tagSourceColumn(TagSource source) {
    switch (source) {
        case TagSource::Current: return TagColumn::Current;
        case TagSource::Mb: return TagColumn::Mb;
        case TagSource::Discogs: return TagColumn::Discogs;
        case TagSource::Canonical: return TagColumn::Canonical;
        default: break;
    }
    return TagColumn::Field;
}

TagColumn tagStepCell(const TagFieldRow &row, const TagColumns &columns, TagColumn from, int direction) {
    std::vector<TagColumn> order;
    for (TagColumn c : tagVisibleColumns(columns)) {
        if (c != TagColumn::Field && c != TagColumn::NewValue) order.push_back(c);
    }
    const auto at = std::find(order.begin(), order.end(), from);
    if (at == order.end()) return TagColumn::Current;
    if (direction == 0) return from;
    const long step = direction < 0 ? -1 : 1;
    for (long i = long(at - order.begin()) + step; i >= 0 && i < long(order.size()); i += step) {
        const TagColumn c = order[size_t(i)];
        if (c == TagColumn::Current || row.candidate(tagColumnSource(c))) return c;
    }
    return from;
}

std::string tagWindowTitle(const TagRelease &r) {
    return std::string(r.filesFrom == TagFilesFrom::Library ? "Edit library tags: " : "Review tags: ") + tagReleaseTitle(r);
}

std::string tagStatusLine(const TagRelease &r) {
    const std::string files = tagFilesFromLine(r);
    if (r.status.empty()) return files;
    return "Status: " + r.status + " \xC2\xB7 " + files;
}

std::string tagStatusChangeLine(std::string_view opened, std::string_view now) {
    if (opened.empty() || now.empty() || opened == now) return std::string();
    return "The status changed from " + std::string(opened) + " to " + std::string(now) + " since this window opened";
}

std::vector<std::string> tagHeaderIssueLines(const TagRelease &r) {
    std::vector<std::string> out;
    for (const std::string &issue : r.issues) {
        if (issue == "recovery_pending" || issue == "write_in_progress") continue;
        out.push_back(tagIssueText(issue));
    }
    if (r.choices.present && r.choices.stale) out.push_back(kTagStaleChoicesLine);
    return out;
}

std::string tagTrackNote(const TagTrack &track) {
    if (track.writable) return std::string();
    if (track.notWritableReason.empty()) return "This file takes no tag writes";
    return capitalised(tagNotWritableText(track.notWritableReason));
}

std::string tagRememberNamesText(const std::vector<std::string> &names) {
    if (names.empty()) return std::string();
    std::string out = "Saves: ";
    for (size_t i = 0; i < names.size(); i++) {
        if (i) out += ", ";
        out += names[i];
    }
    return out;
}

std::string tagElapsedText(double seconds) {
    const long total = seconds > 0 ? long(seconds) : 0;
    const long h = total / 3600, m = (total / 60) % 60, s = total % 60;
    char text[32];
    if (h > 0) snprintf(text, sizeof text, "%ld:%02ld:%02ld", h, m, s);
    else snprintf(text, sizeof text, "%ld:%02ld", m, s);
    return text;
}

std::string tagProgressText(std::string_view activity, double seconds, std::string_view detail) {
    std::string out = std::string(activity) + " " + tagElapsedText(seconds);
    if (!detail.empty()) out += " " + std::string(detail);
    return out;
}

namespace {

std::string previewValue(const TagValue &value, const char *empty) {
    return value.empty() ? std::string(empty) : tagValueText(value);
}

std::string previewTrack(const TagRelease &r, const std::string &path) {
    const TagTrack *t = r.trackAt(path);
    return t ? tagTrackLabel(*t) : path;
}

} // anonymous namespace

TagPreview tagPreview(const TagApplyReply &reply, const TagRelease &release) {
    TagPreview p;
    if (reply.hasTargetPath && reply.targetBefore != reply.targetAfter) {
        p.lines.push_back("The target folder changes from " + reply.targetBefore + " to " + reply.targetAfter);
    }
    // Album rows come per file: one line per field and value change, in the
    // order of their first row, with the number of files.
    struct Fold {
        std::string field;
        TagValue before, after;
        size_t files = 0;
    };
    std::vector<Fold> folds;
    std::vector<std::string> albumFields;
    std::vector<std::string> trackLines;
    for (const TagApplyRow &row : reply.applied) {
        if (row.scope == "album" || row.pathNull) {
            auto it = std::find_if(folds.begin(), folds.end(), [&](const Fold &f) {
                return f.field == row.field && f.before == row.before && f.after == row.after;
            });
            if (it == folds.end()) {
                folds.push_back({row.field, row.before, row.after, 0});
                it = folds.end() - 1;
            }
            it->files++;
            if (std::find(albumFields.begin(), albumFields.end(), row.field) == albumFields.end()) {
                albumFields.push_back(row.field);
            }
            continue;
        }
        trackLines.push_back(row.field + " on " + previewTrack(release, row.path) + ": " +
                             previewValue(row.before, "(empty)") + " \xE2\x86\x92 " + previewValue(row.after, "(removed)"));
    }
    for (const Fold &f : folds) {
        p.lines.push_back(f.field + ": " + previewValue(f.before, "(empty)") + " \xE2\x86\x92 " +
                          previewValue(f.after, "(removed)") + " (" + plural(f.files, "file", "files") + ")");
    }
    p.lines.insert(p.lines.end(), trackLines.begin(), trackLines.end());
    for (const TagApplyRow &row : reply.skipped) {
        std::string where = row.field;
        if (!(row.scope == "album" || row.pathNull) && !row.path.empty()) where += " on " + previewTrack(release, row.path);
        p.lines.push_back("Not changed: " + where + ": " + tagSkippedText(row.reason));
    }
    p.changes = albumFields.size() + trackLines.size();
    p.title = p.changes == 0 ? std::string("Preview: nothing would change")
                             : "Preview: " + plural(p.changes, "change", "changes");
    const bool write = reply.mode == "written" || (reply.mode.empty() && release.filesFrom == TagFilesFrom::Library);
    p.info = write ? "Apply writes these to the library files now."
                   : "Apply stores these with the album; they are written into the library copies at Execute. "
                     "The download files are not touched.";
    return p;
}

} // namespace intake
