//
//  AlbumArtistPresetTests.mm
//  foo_simplaylist_mac
//
//  The built-in preset "Album artist - album / cover" (D356, P11-2; Core/GroupPreset.h, ConfigHelper.h's default
//  presets). As defined: header [%album artist% - ][%album%], the group pattern
//  [%album%]|$if2($meta(album artist),$directory_path(%path%)) (D359, D368) on and in effect, sorting, group column and
//  disc subgroup as "Artist - album / cover". Neither pattern holds a field core/simplaylist/PatternWarnings.h notes or a typo it
//  flags, so Preferences shows no note or warning under them.
//
//  What it groups, through detection (Core/DetectionCore.h) on the texts a small model of title formatting gives for
//  each track: the user's case, an album with no album artist tags whose tracks credit "X", "X, Y" and "X feat. Z" in
//  one folder, is one group headed by its first track's artist, where [%album artist% - ][%album%] alone splits it at
//  every change of credit and [%albumartist% - ][%album%] keeps it whole with no artist; an album with an album artist
//  tag (ALBUM ARTIST) whose discs sit in folders of their own (CD1, CD2) is one group with a subgroup each, headed by
//  the tag; without the tag, such an album is a group per folder (the trade-off D359 accepts); two albums of one title
//  without the tag in two folders stay two, side by side, even by one artist; two albums of one title with one album
//  artist, side by side, merge (the other accepted trade-off); a compilation with no album artist tags is one group;
//  two albums in one folder stay two; tracks with an album artist tag head the group with it; discs in one folder are
//  one group with a subgroup each; tracks with no album tag group by folder. The model covers only what these patterns
//  use: literal text, 'quoted' text, %field% (a field of that name, so %albumartist% reads an ALBUMARTIST field only),
//  [ ] shown when a field inside has a value, $if2, $directory_path, $meta(name) (the field of that name with no
//  fallback, so $meta(album artist) reads ALBUM ARTIST only), and %album artist% falling back to the artist, as the
//  title formatting reference describes; the app runs foobar2000's own, so the real grouping is a check in the app.
//
//  Adding it once (addGroupPresetOnce, with the store's reads and writes faked): the flag set reads and writes nothing
//  else, also after the user removed the preset; no stored list sets the flag only (the defaults hold it); a failed
//  read, a list that can't be read in full and a failed save write nothing more and leave the flag unset; a stored list
//  without it gets it at the end, the active index as it was, saved before the flag; one with a preset of that name is
//  left as it is; an active index out of range is stored as 0, the one the readers took; fields of the stored list this
//  build doesn't know stay; a flag write that fails after the save leaves the next launch to find the name, with no
//  second copy. Run by Scripts/build.sh.
//
// TEST_DEPS: src/Core/GroupPreset.mm src/Core/DetectionCore.mm src/Core/GroupLayout.mm src/Core/GroupCacheCodec.mm
// TEST_DEPS: src/Core/GroupLists.mm src/Core/LayoutModel.cpp ../../shared/mac/MacBridge.mm
// TEST_CFLAGS: -DJL_OBJC_PREFIX=foo_jl_simplaylist
// TEST_FRAMEWORKS: AppKit

#import <Foundation/Foundation.h>
#import "../src/Core/DetectionCore.h"
#import "../src/Core/GroupPreset.h"
#import "TestHarness.h"
#include "simplaylist/PatternWarnings.h"
#include "../src/Core/CoreNames.h"
#include "FakeTrackSource.h"

#include <cstring>
#include <map>
#include <string>
#include <vector>

namespace {

// getDefaultGroupPresetsJSON's text, read from ConfigHelper.h beside this file, as Tests/GroupPresetTests.mm reads it:
// that header includes the SDK, so it can't be compiled here. Nil if it can't be found.
NSString *defaultPresetsJSONText() {
    NSString *here = [NSString stringWithUTF8String:__FILE__];
    NSString *path = [[[here stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"../src/Core/ConfigHelper.h"]
        stringByStandardizingPath];
    NSString *header = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSRange function = [header rangeOfString:@"getDefaultGroupPresetsJSON()"];
    if (function.location == NSNotFound) return nil;
    NSRange rest = NSMakeRange(NSMaxRange(function), header.length - NSMaxRange(function));
    NSRange open = [header rangeOfString:@"R\"JSON(" options:0 range:rest];
    if (open.location == NSNotFound) return nil;
    NSRange close = [header rangeOfString:@")JSON\""
                                  options:0
                                    range:NSMakeRange(NSMaxRange(open), header.length - NSMaxRange(open))];
    if (close.location == NSNotFound) return nil;
    return [header substringWithRange:NSMakeRange(NSMaxRange(open), close.location - NSMaxRange(open))];
}

GroupPreset *presetNamed(NSArray<GroupPreset *> *presets, NSString *name) {
    for (GroupPreset *preset in presets) {
        if ([preset.name isEqualToString:name]) return preset;
    }
    return nil;
}

// ---------------------------------------------------------------- a model of title formatting

using Tags = std::map<std::string, std::string>;  // lowercase names; "path" is the file's path

struct Value {
    std::string text;
    bool truth = false;  // a field inside had a value, or a function said so
};

class TitleFormatModel {
public:
    TitleFormatModel(const std::string &pattern, const Tags &tags) : m_pattern(pattern), m_tags(tags) {}
    std::string run() {
        m_at = 0;
        return sequence("").text;
    }

private:
    // %album artist% is the album artist, else the artist, else the composer, else the performer; any other field its
    // tag of that name.
    std::string field(const std::string &name) const {
        if (name == "album artist") {
            for (const char *tag : {"album artist", "artist", "composer", "performer"}) {
                auto it = m_tags.find(tag);
                if (it != m_tags.end() && !it->second.empty()) return it->second;
            }
            return {};
        }
        auto it = m_tags.find(name);
        return it == m_tags.end() ? std::string() : it->second;
    }

    Value call(const std::string &name, const std::vector<Value> &args) const {
        if (name == "if2" && args.size() == 2) return args[0].truth ? args[0] : args[1];
        if (name == "meta" && args.size() == 1) {  // the field of that name, no fallback
            auto it = m_tags.find(args[0].text);
            Value out{it == m_tags.end() ? std::string() : it->second, false};
            out.truth = !out.text.empty();
            return out;
        }
        if (name == "directory_path" && args.size() == 1) {
            const size_t slash = args[0].text.rfind('/');
            Value out{slash == std::string::npos ? std::string() : args[0].text.substr(0, slash), false};
            out.truth = !out.text.empty();
            return out;
        }
        return {};
    }

    // Up to the end or a character of stops at this depth.
    Value sequence(const char *stops) {
        Value out;
        while (m_at < m_pattern.size() && !std::strchr(stops, m_pattern[m_at])) {
            const char c = m_pattern[m_at++];
            if (c == '\'') {
                const size_t end = m_pattern.find('\'', m_at);
                out.text += m_pattern.substr(m_at, end - m_at);
                m_at = end == std::string::npos ? m_pattern.size() : end + 1;
            } else if (c == '%') {
                const size_t end = m_pattern.find('%', m_at);
                const std::string value = field(m_pattern.substr(m_at, end - m_at));
                m_at = end == std::string::npos ? m_pattern.size() : end + 1;
                out.text += value;
                out.truth = out.truth || !value.empty();
            } else if (c == '[') {
                const Value inner = sequence("]");
                m_at++;  // the ]
                if (inner.truth) {
                    out.text += inner.text;
                    out.truth = true;
                }
            } else if (c == '$') {
                const size_t open = m_pattern.find('(', m_at);
                const std::string name = m_pattern.substr(m_at, open - m_at);
                m_at = open + 1;
                std::vector<Value> args;
                while (m_at < m_pattern.size()) {
                    args.push_back(sequence(",)"));
                    if (m_pattern[m_at++] == ')') break;
                }
                const Value result = call(name, args);
                out.text += result.text;
                out.truth = out.truth || result.truth;
            } else {
                out.text += c;
            }
        }
        return out;
    }

    const std::string &m_pattern;
    const Tags &m_tags;
    size_t m_at = 0;
};

std::string format(NSString *pattern, const Tags &tags) {
    const std::string text = pattern.UTF8String ?: "";
    return TitleFormatModel(text, tags).run();
}

// albumArtist is a field named ALBUM ARTIST, the name %album artist% reads first and $meta(album artist) reads.
Tags track(const char *folder, const char *album, const char *artist, const char *albumArtist = nullptr,
           const char *disc = nullptr) {
    Tags tags{{"path", std::string(folder) + "/track.flac"}, {"artist", artist}};
    if (album) tags["album"] = album;
    if (albumArtist) tags["album artist"] = albumArtist;
    if (disc) tags["discnumber"] = disc;
    return tags;
}

// The track with a field named ALBUMARTIST, the one %albumartist% reads and $meta(album artist) doesn't.
Tags withAlbumArtistTag(Tags tags, const char *albumArtist) {
    tags["albumartist"] = albumArtist;
    return tags;
}

// The groups a preset's patterns make of a list: each group's header, then its subgroups' after " / ", as "Header" or
// "Header / Disc 1, Disc 2".
std::vector<std::string> groupsOf(GroupPreset *preset, const std::vector<Tags> &list) {
    GroupSpec spec;
    spec.headerPattern = preset.headerPattern.UTF8String ?: "";
    spec.subgroupPattern = preset.subgroupPattern.UTF8String ?: "";
    spec.showFirstSubgroup = true;
    spec.groupPattern = preset.effectiveGroupingPattern.UTF8String ?: "";
    Tracks tracks;
    for (const Tags &tags : list) {
        Track t;
        t.header = format(preset.headerPattern, tags);
        t.subgroup = format(preset.subgroupPattern, tags);
        t.key = spec.hasGroupPattern() ? format(preset.effectiveGroupingPattern, tags) : t.header;
        t.length = 1;
        tracks.push_back(t);
    }
    FakeSource source(tracks, spec.hasGroupPattern());
    GroupLayoutPtr layout = detectFull(source, spec, nullptr);
    std::vector<std::string> groups;
    if (!layout) return groups;
    for (NSUInteger g = 0; g < layout->groupStarts.size(); g++) {
        const NSUInteger start = layout->groupStarts[g];
        const NSUInteger end = g + 1 < layout->groupStarts.size() ? layout->groupStarts[g + 1]
                                                                  : tracks.size();
        std::string group = layout->groupHeaders[g];
        std::string subgroups;
        for (NSUInteger s = 0; s < layout->subgroupStarts.size(); s++) {
            const NSUInteger at = layout->subgroupStarts[s];
            if (at < start || at >= end) continue;
            subgroups += (subgroups.empty() ? "" : ", ") + layout->subgroupHeaders[s];
        }
        if (!subgroups.empty()) group += " / " + subgroups;
        groups.push_back(group);
    }
    return groups;
}

GroupPreset *headerOnly(NSString *header) {
    GroupPreset *preset = [GroupPreset presetWithName:@"header only"];
    preset.headerPattern = header;
    return preset;
}

using Groups = std::vector<std::string>;

// ---------------------------------------------------------------- the store, faked

struct FakeStore {
    bool flag = false;
    bool markWorks = true;
    bool saveWorks = true;
    simplaylist_config::ConfigRead read = simplaylist_config::ConfigRead::Missing;
    std::string stored;
    std::vector<std::string> calls;
    NSArray<GroupPreset *> *saved = nil;
    NSInteger savedIndex = -1;

    GroupPresetAdditionIO io() {
        GroupPresetAdditionIO io;
        io.added = [this] {
            calls.push_back("added");
            return flag;
        };
        io.readStored = [this](std::string &json) {
            calls.push_back("read");
            json = read == simplaylist_config::ConfigRead::Value ? stored : std::string();
            return read;
        };
        io.save = [this](NSArray<GroupPreset *> *presets, NSInteger index) {
            calls.push_back("save");
            if (!saveWorks) return false;
            NSString *over = read == simplaylist_config::ConfigRead::Value ? @(stored.c_str()) : nil;
            NSString *json = [GroupPreset presetsToJSON:presets activeIndex:index overJSON:over];
            if (!json) return false;
            saved = presets;
            savedIndex = index;
            stored = json.UTF8String;
            read = simplaylist_config::ConfigRead::Value;
            return true;
        };
        io.markAdded = [this] {
            calls.push_back("mark");
            if (markWorks) flag = true;
            return markWorks;
        };
        return io;
    }
};

std::string calls(const FakeStore &store) {
    std::string out;
    for (const std::string &call : store.calls) out += (out.empty() ? "" : " ") + call;
    return out;
}

NSString *storedList(NSString *activeIndexJSON, NSArray<NSString *> *names) {
    NSMutableArray *presets = [NSMutableArray array];
    for (NSString *name in names) {
        [presets addObject:[NSString stringWithFormat:@"{\"name\": \"%@\", \"header\": {\"pattern\": \"[%%album%%]\", "
                                                      @"\"display\": \"text\"}, \"subgroups\": []}",
                                                      name]];
    }
    return [NSString stringWithFormat:@"{\"presets\": [%@], \"active_index\": %@, \"later_field\": \"kept\"}",
                                      [presets componentsJoinedByString:@", "], activeIndexJSON];
}

NSDictionary *rootOf(const std::string &json) {
    NSData *data = [@(json.c_str()) dataUsingEncoding:NSUTF8StringEncoding];
    id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [root isKindOfClass:[NSDictionary class]] ? root : nil;
}

}  // namespace

int main() {
    @autoreleasepool {
        NSString *defaults = defaultPresetsJSONText();
        CHECK(defaults != nil, "the default presets found in ConfigHelper.h");
        NSArray<GroupPreset *> *presets = defaults ? [GroupPreset presetsFromJSON:defaults] : @[];
        GroupPreset *preset = presetNamed(presets, GroupPresetAlbumArtistName);
        GroupPreset *artistAlbum = presetNamed(presets, @"Artist - album / cover");

        g_context = "the preset as defined (D356)";
        CHECK([GroupPresetAlbumArtistName isEqualToString:@"Album artist - album / cover"], "its name");
        CHECK(preset != nil && artistAlbum != nil, "both in the default presets");
        if (!preset || !artistAlbum) TEST_MAIN_END();
        CHECK(presets.count == 3 && presets[2] == preset, "the last of three: the active index 0 stays the first");
        CHECK([preset.headerPattern isEqualToString:@"[%album artist% - ][%album%]"], "its header");
        CHECK([GroupPresetAlbumFolderGroupingPattern
                  isEqualToString:@"[%album%]|$if2($meta(album artist),$directory_path(%path%))"],
              "the group pattern (D368): album, then the album artist tag or the folder");
        CHECK([preset.groupingPattern isEqualToString:GroupPresetAlbumFolderGroupingPattern] &&
                  preset.groupingPatternEnabled,
              "set and on");
        CHECK([preset.effectiveGroupingPattern isEqualToString:GroupPresetAlbumFolderGroupingPattern],
              "and in effect (P9-D10): the header isn't empty and differs");
        CHECK([preset.sortingPattern isEqualToString:artistAlbum.sortingPattern], "sorting as Artist - album / cover");
        CHECK([preset.groupColumnPattern isEqualToString:artistAlbum.groupColumnPattern] &&
                  preset.groupColumnDisplayType == artistAlbum.groupColumnDisplayType &&
                  [preset.groupColumnPattern isEqualToString:@"[%album%]"] &&
                  preset.groupColumnDisplayType == GroupDisplayTypeFront,
              "the group column as Artist - album / cover: the album's front cover");
        CHECK(preset.subgroups.count == 1 && artistAlbum.subgroups.count == 1 &&
                  [preset.subgroupPattern isEqualToString:artistAlbum.subgroupPattern] &&
                  [preset.subgroupPattern isEqualToString:@"[Disc %discnumber%]"] &&
                  preset.subgroups[0].displayType == artistAlbum.subgroups[0].displayType,
              "the disc subgroup as Artist - album / cover");
        {
            NSString *saved = [GroupPreset presetsToJSON:presets activeIndex:0];
            NSArray<GroupPreset *> *again = [GroupPreset presetsFromJSON:saved];
            GroupPreset *back = presetNamed(again, GroupPresetAlbumArtistName);
            CHECK(back && [back.groupingPattern isEqualToString:GroupPresetAlbumFolderGroupingPattern] &&
                      back.groupingPatternEnabled,
                  "a save keeps its group pattern on");
        }
        {
            // What Preferences shows under the fields (SimPlaylistPreferences.mm: the typo warning, else the note for
            // PatternUse::Grouping), for this preset's header and group pattern.
            for (NSString *pattern in @[preset.headerPattern, preset.groupingPattern]) {
                const std::string text = pattern.UTF8String ?: "";
                CHECK(simplaylist::patternTypoWarning(text).empty(), "no typo warning");
                CHECK(simplaylist::patternFieldNote(text, simplaylist::PatternUse::Grouping).empty(),
                      "no note (no %albumartist% under the group pattern)");
            }
            CHECK(!simplaylist::patternFieldNote("[%album%]|$if2(%albumartist%,$directory_path(%path%))").empty(),
                  "D359's pattern showed the %albumartist% note");
        }

        g_context = "the model of title formatting";
        {
            const Tags plain = track("/Music/X/Album", "Album", "X, Y");
            CHECK(format(@"[%album artist% - ][%album%]", plain) == "X, Y - Album", "%album artist% falls back");
            CHECK(format(@"[%albumartist% - ][%album%]", plain) == "Album", "%albumartist% has no fallback");
            CHECK(format(@"[$meta(album artist)]", plain).empty(), "$meta(album artist) has no fallback");
            CHECK(format(GroupPresetAlbumFolderGroupingPattern, plain) == "Album|/Music/X/Album",
                  "no album artist tag: album and folder");
            CHECK(format(GroupPresetAlbumFolderGroupingPattern, track("/Music/X/Album", "Album", "X, Y", "X")) ==
                      "Album|X",
                  "an ALBUM ARTIST tag: album and the tag, no folder");
            CHECK(format(GroupPresetAlbumFolderGroupingPattern, withAlbumArtistTag(plain, "X")) ==
                      "Album|/Music/X/Album",
                  "a field kept under the name ALBUMARTIST isn't $meta(album artist): album and folder");
            CHECK(format(@"[Disc %discnumber%]", plain).empty(), "a block with no value shows nothing");
            CHECK(format(@"[$if2(%album artist%,%artist%) - ]['['%date%']' ][%album%]",
                         track("/M/A", "Album", "A", "Various Artists")) == "Various Artists - Album",
                  "Artist - album / cover's header, quotes and $if2");
            CHECK(format(GroupPresetAlbumFolderGroupingPattern, track("/M/A", nullptr, "A")) == "|/M/A",
                  "no album tag: the bar and the folder");
        }

        g_context = "the user's case: guest artists, no album artist tags (D356)";
        {
            const std::vector<Tags> album = {
                track("/Music/X/Album", "Album", "X"),          track("/Music/X/Album", "Album", "X"),
                track("/Music/X/Album", "Album", "X, Y"),       track("/Music/X/Album", "Album", "X"),
                track("/Music/X/Album", "Album", "X feat. Z"),  track("/Music/X/Album", "Album", "X"),
            };
            CHECK(groupsOf(preset, album) == Groups({"X - Album"}), "one group, the first track's artist in the header");
            CHECK(groupsOf(headerOnly(@"[%album artist% - ][%album%]"), album) ==
                      Groups({"X - Album", "X, Y - Album", "X - Album", "X feat. Z - Album", "X - Album"}),
                  "[%album artist% - ][%album%] alone splits it at every change of credit");
            CHECK(groupsOf(headerOnly(@"[%albumartist% - ][%album%]"), album) == Groups({"Album"}),
                  "[%albumartist% - ][%album%] keeps it whole, with no artist");
        }

        g_context = "what else it groups";
        {
            const std::vector<Tags> compilation = {
                track("/Music/Compilations/Hits", "Hits", "A"),
                track("/Music/Compilations/Hits", "Hits", "B"),
                track("/Music/Compilations/Hits", "Hits", "C"),
            };
            CHECK(groupsOf(preset, compilation) == Groups({"A - Hits"}),
                  "a compilation with no album artist tags is one group");

            const std::vector<Tags> oneFolder = {
                track("/Music/A/Singles", "First", "A"),
                track("/Music/A/Singles", "Second", "A"),
            };
            CHECK(groupsOf(preset, oneFolder) == Groups({"A - First", "A - Second"}), "two albums in one folder stay two");

            const std::vector<Tags> tagged = {
                track("/Music/V/Mix", "Mix", "A", "Various Artists"),
                track("/Music/V/Mix", "Mix", "B", "Various Artists"),
            };
            CHECK(groupsOf(preset, tagged) == Groups({"Various Artists - Mix"}), "an album artist tag heads it");

            const std::vector<Tags> discs = {
                track("/Music/A/Set", "Set", "A", nullptr, "1"),
                track("/Music/A/Set", "Set", "A, B", nullptr, "1"),
                track("/Music/A/Set", "Set", "A", nullptr, "2"),
            };
            CHECK(groupsOf(preset, discs) == Groups({"A - Set / Disc 1, Disc 2"}),
                  "discs in one folder: one group, a subgroup each");

            const std::vector<Tags> noAlbum = {
                track("/Music/Loose", nullptr, "A"),
                track("/Music/Loose", nullptr, "B"),
                track("/Music/Other", nullptr, "C"),
            };
            CHECK(groupsOf(preset, noAlbum) == Groups({"A - ", "C - "}), "no album tag: a group per folder");

        }

        g_context = "discs in folders of their own, and albums of one title (D359, D368)";
        {
            const std::vector<Tags> taggedDiscFolders = {
                track("/Music/A/Set/CD1", "Set", "B", "A", "1"),
                track("/Music/A/Set/CD1", "Set", "A feat. B", "A", "1"),
                track("/Music/A/Set/CD2", "Set", "A", "A", "2"),
            };
            CHECK(groupsOf(preset, taggedDiscFolders) == Groups({"A - Set / Disc 1, Disc 2"}),
                  "an album artist tag, discs in CD1 and CD2: one group headed by the tag, a subgroup each");

            const std::vector<Tags> discFolders = {
                track("/Music/A/Set/CD1", "Set", "A", nullptr, "1"),
                track("/Music/A/Set/CD1", "Set", "A, B", nullptr, "1"),
                track("/Music/A/Set/CD2", "Set", "A", nullptr, "2"),
            };
            CHECK(groupsOf(preset, discFolders) == Groups({"A - Set / Disc 1", "A - Set / Disc 2"}),
                  "no album artist tag, discs in CD1 and CD2: a group per folder, the accepted trade-off");

            const std::vector<Tags> sameTitle = {
                track("/Music/A/Greatest Hits", "Greatest Hits", "A"),
                track("/Music/A/Greatest Hits", "Greatest Hits", "A"),
                track("/Music/B/Greatest Hits", "Greatest Hits", "B"),
                track("/Music/B/Greatest Hits", "Greatest Hits", "B"),
            };
            CHECK(groupsOf(preset, sameTitle) == Groups({"A - Greatest Hits", "B - Greatest Hits"}),
                  "no album artist tag, two albums of one title in two folders, side by side: two groups");
            const std::vector<Tags> sameArtistSameTitle = {
                track("/Music/A/Live (1999)", "Live", "A"),
                track("/Music/A/Live (2004)", "Live", "A"),
            };
            CHECK(groupsOf(preset, sameArtistSameTitle) == Groups({"A - Live", "A - Live"}),
                  "even by one artist: the folder tells them apart");

            const std::vector<Tags> taggedSameTitle = {
                track("/Music/A/Live (1999)", "Live", "A", "A"),
                track("/Music/A/Live (2004)", "Live", "A", "A"),
            };
            CHECK(groupsOf(preset, taggedSameTitle) == Groups({"A - Live"}),
                  "one album artist, two albums of one title side by side: they merge, the accepted trade-off");
        }

        g_context = "adding it once: the flag set";
        {
            FakeStore store;
            store.flag = true;
            store.read = simplaylist_config::ConfigRead::Value;
            store.stored = storedList(@"0", @[@"Mine"]).UTF8String;
            const std::string before = store.stored;
            CHECK_EQ(addGroupPresetOnce(preset, store.io()), GroupPresetAdditionAlreadyAdded, "already added");
            CHECK(calls(store) == "added" && store.stored == before, "nothing else read, nothing written");
        }

        g_context = "adding it once: no stored list";
        {
            FakeStore store;
            CHECK_EQ(addGroupPresetOnce(preset, store.io()), GroupPresetAdditionInDefaults, "the defaults hold it");
            CHECK(calls(store) == "added read mark" && store.flag && store.stored.empty(), "the flag only");
            store.calls.clear();
            CHECK_EQ(addGroupPresetOnce(preset, store.io()), GroupPresetAdditionAlreadyAdded, "and once");

            FakeStore failing;
            failing.markWorks = false;
            CHECK_EQ(addGroupPresetOnce(preset, failing.io()), GroupPresetAdditionStopped, "a flag that doesn't take");
            CHECK(!failing.flag, "stays unset, so the next launch goes again");
        }

        g_context = "adding it once: nothing decided on a failed or partial read";
        {
            FakeStore unreadable;
            unreadable.read = simplaylist_config::ConfigRead::Unreadable;
            CHECK_EQ(addGroupPresetOnce(preset, unreadable.io()), GroupPresetAdditionStopped, "a store that can't answer");
            CHECK(calls(unreadable) == "added read" && !unreadable.flag, "nothing written, the flag unset");
            for (const char *damaged : {"not json", "[1, 2]", "{\"presets\": []}", "{\"presets\": [{\"header\": {}}]}",
                                        "{\"presets\": [{\"name\": \"A\"}, 7]}"}) {
                FakeStore store;
                store.read = simplaylist_config::ConfigRead::Value;
                store.stored = damaged;
                CHECK_EQ(addGroupPresetOnce(preset, store.io()), GroupPresetAdditionStopped, damaged);
                CHECK(calls(store) == "added read" && store.stored == damaged && !store.flag, "left alone");
            }
        }

        g_context = "adding it once: appended";
        {
            FakeStore store;
            store.read = simplaylist_config::ConfigRead::Value;
            store.stored = storedList(@"1", @[@"Artist - album / cover", @"Mine"]).UTF8String;
            CHECK_EQ(addGroupPresetOnce(preset, store.io()), GroupPresetAdditionAppended, "appended");
            CHECK(calls(store) == "added read save mark", "saved before the flag is set");
            CHECK(store.saved.count == 3 && [store.saved[0].name isEqualToString:@"Artist - album / cover"] &&
                      [store.saved[1].name isEqualToString:@"Mine"] && store.saved[2] == preset,
                  "the stored presets in order, the new one last");
            CHECK_EQ(store.savedIndex, 1, "the active index as it was: the active preset doesn't change");
            NSDictionary *root = rootOf(store.stored);
            CHECK([root[@"later_field"] isEqual:@"kept"], "a field this build doesn't know stays");
            CHECK([root[@"active_index"] isEqual:@1] && [root[@"presets"] count] == 3, "as stored");
            NSArray<GroupPreset *> *reloaded = [GroupPreset presetsFromJSON:@(store.stored.c_str())];
            GroupPreset *added = presetNamed(reloaded, GroupPresetAlbumArtistName);
            CHECK(added && [added.effectiveGroupingPattern isEqualToString:GroupPresetAlbumFolderGroupingPattern] &&
                      [added.headerPattern isEqualToString:preset.headerPattern],
                  "and reads back with its group pattern in effect");

            // The user removes it: it never comes back.
            NSMutableArray<GroupPreset *> *kept = [reloaded mutableCopy];
            [kept removeObject:added];
            store.stored = [GroupPreset presetsToJSON:kept activeIndex:1 overJSON:@(store.stored.c_str())].UTF8String;
            const std::string removed = store.stored;
            store.calls.clear();
            CHECK_EQ(addGroupPresetOnce(preset, store.io()), GroupPresetAdditionAlreadyAdded, "removed, not added again");
            CHECK(store.stored == removed && calls(store) == "added", "nothing written");
        }

        g_context = "adding it once: the name taken";
        {
            FakeStore store;
            store.read = simplaylist_config::ConfigRead::Value;
            store.stored = storedList(@"0", @[@"Mine", GroupPresetAlbumArtistName]).UTF8String;
            const std::string before = store.stored;
            CHECK_EQ(addGroupPresetOnce(preset, store.io()), GroupPresetAdditionNameTaken, "a preset of that name");
            CHECK(calls(store) == "added read mark" && store.stored == before && store.flag,
                  "left as it is, its own patterns kept; the flag set");
        }

        g_context = "adding it once: an active index out of range";
        {
            for (NSString *index in @[@"5", @"-1", @"\"x\""]) {
                FakeStore store;
                store.read = simplaylist_config::ConfigRead::Value;
                store.stored = storedList(index, @[@"A", @"B"]).UTF8String;
                CHECK_EQ(addGroupPresetOnce(preset, store.io()), GroupPresetAdditionAppended, index.UTF8String);
                CHECK_EQ(store.savedIndex, 0, "stored as 0, the one the readers took, not the added one");
            }
        }

        g_context = "adding it once: a failed save, a failed flag";
        {
            FakeStore store;
            store.read = simplaylist_config::ConfigRead::Value;
            store.stored = storedList(@"0", @[@"A"]).UTF8String;
            store.saveWorks = false;
            const std::string before = store.stored;
            CHECK_EQ(addGroupPresetOnce(preset, store.io()), GroupPresetAdditionStopped, "the save didn't take");
            CHECK(calls(store) == "added read save" && store.stored == before && !store.flag, "no flag without it");

            FakeStore flagless;
            flagless.read = simplaylist_config::ConfigRead::Value;
            flagless.stored = storedList(@"0", @[@"A"]).UTF8String;
            flagless.markWorks = false;
            CHECK_EQ(addGroupPresetOnce(preset, flagless.io()), GroupPresetAdditionStopped, "saved, the flag didn't take");
            CHECK([rootOf(flagless.stored)[@"presets"] count] == 2, "the list holds it");
            flagless.markWorks = true;
            flagless.calls.clear();
            CHECK_EQ(addGroupPresetOnce(preset, flagless.io()), GroupPresetAdditionNameTaken,
                     "the next launch finds the name");
            CHECK([rootOf(flagless.stored)[@"presets"] count] == 2 && flagless.flag, "no second copy; the flag set");
        }
    }
    TEST_MAIN_END();
}
