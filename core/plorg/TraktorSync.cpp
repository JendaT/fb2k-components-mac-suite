//
//  TraktorSync.mm
//  foo_plorg_mac
//
//  Playlist links and Traktor's collection. See TraktorSync.h.
//

#include "TraktorSync.h"

#import <Foundation/Foundation.h>

#include <algorithm>
#include <cstring>
#include <unordered_map>
#include <unordered_set>
#include <utility>

namespace plorg_link JL_HIDDEN {

namespace {

typedef std::vector<std::string> StringList;

const char kFileScheme[] = "file://";
const char kVolumeScheme[] = "mac-volume://";
const char kTidalTrack[] = "tidal://track/";
const char kSubsong[] = "#subsong=";

bool startsWith(const std::string &s, const char *start) {
    return s.compare(0, strlen(start), start) == 0;
}

bool isDigits(const std::string &s) {
    return !s.empty() && s.find_first_not_of("0123456789") == std::string::npos;
}

// The last name in a path, with Traktor's "/:" as a separator too.
std::string fileName(const std::string &path) {
    size_t slash = path.rfind('/');
    if (slash == std::string::npos) return path;
    size_t from = slash + 1;
    if (from < path.size() && path[from] == ':') from++;
    return path.substr(from);
}

std::string trackLabel(const std::string &artist, const std::string &title, const std::string &file) {
    if (title.empty()) {
        const std::string name = fileName(file);
        return name.empty() ? file : name;
    }
    return artist.empty() ? title : artist + " - " + title;
}

// Entries at the same place as far as a file system that ignores case can
// tell. Volume names differ by case: they are names of different disks.
std::string placeKey(const NmlLocation &loc) {
    return loc.volume + '\0' + foldPath(loc.dir + loc.file);
}

// Characters XML allows, see TraktorNml.
bool isWritable(const std::string &s) {
    for (char c : s) {
        if ((unsigned char)c < 0x20) return false;
    }
    if (s.find("\xEF\xBF\xBE") != std::string::npos || s.find("\xEF\xBF\xBF") != std::string::npos) return false;
    @autoreleasepool {
        return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] != nil;
    }
}

// A tag as Traktor can store it.
std::string writableTag(const std::string &s) {
    std::string out;
    for (char c : s) out += (unsigned char)c < 0x20 ? ' ' : c;
    return isWritable(out) ? out : std::string();
}

std::set<std::string> idsIn(const StringList &list) {
    return std::set<std::string>(list.begin(), list.end());
}

std::map<std::string, size_t> countsOf(const StringList &list) {
    std::map<std::string, size_t> counts;
    for (const std::string &s : list) counts[s]++;
    return counts;
}

bool isUnmatchedId(const std::string &id) {
    return startsWith(id, "hub:") || startsWith(id, "remote:");
}

} // namespace

// --- foobar2000 locations ---------------------------------------------------

std::string hubNative(const std::string &location, uint32_t subsong) {
    return subsong == 0 ? location : location + kSubsong + std::to_string(subsong);
}

HubLocation parseHubNative(const std::string &native) {
    HubLocation out;
    size_t subsong = native.rfind(kSubsong);
    if (subsong != std::string::npos && isDigits(native.substr(subsong + strlen(kSubsong)))) return out;

    if (startsWith(native, kFileScheme)) {
        std::string path = native.substr(strlen(kFileScheme));
        if (path.empty() || path[0] != '/') return out;
        out.kind = HubLocation::Kind::File;
        out.path = path;
    } else if (!native.empty() && native[0] == '/') {
        out.kind = HubLocation::Kind::File;
        out.path = native;
    } else if (startsWith(native, kVolumeScheme)) {
        const size_t from = strlen(kVolumeScheme);
        size_t slash = native.find('/', from);
        if (slash == std::string::npos || slash == from || slash + 1 == native.size()) return out;
        out.kind = HubLocation::Kind::Volume;
        out.volumeUUID = native.substr(from, slash - from);
        out.path = native.substr(slash + 1);
    } else if (startsWith(native, kTidalTrack)) {
        std::string id = native.substr(strlen(kTidalTrack));
        id = id.substr(0, id.find_first_of("?/#"));
        if (!isDigits(id)) return out;
        out.kind = HubLocation::Kind::Tidal;
        out.tidalId = id;
    }
    return out;
}

// --- Links ------------------------------------------------------------------

std::string TraktorSync::idOfPath(const std::string &posix) const {
    return foldPath(_map.hubPath(posix));
}

void TraktorSync::readPlaylist(TraktorLink &link) const {
    link.keys.clear();
    link.folderPath.clear();
    link.name.clear();
    link.problem.clear();
    int node = _doc.findPlaylist(link.uuid);
    if (node < 0) {
        link.state = link.create ? TraktorLink::State::New : TraktorLink::State::Gone;
        return;
    }
    const std::vector<NmlNode> &nodes = _doc.nodes();
    link.name = nodes[(size_t)node].name;
    for (int up = nodes[(size_t)node].parent; up > 0; up = nodes[(size_t)up].parent) {
        link.folderPath.insert(link.folderPath.begin(), nodes[(size_t)up].name);
    }
    if (!_doc.playlistEditable(node, link.problem)) {
        link.state = TraktorLink::State::NotUsable;
        return;
    }
    link.keys = _doc.playlistKeys(node);
    link.state = TraktorLink::State::Ok;
    for (const std::string &key : link.keys) {
        if (_doc.findEntry(key) >= 0) continue;
        link.state = TraktorLink::State::NotUsable;
        link.problem = "it holds a track that is not in the collection";
        return;
    }
}

void TraktorSync::assignLinkIds(TraktorLink &link) const {
    StringList natives;
    std::unordered_map<std::string, const HubTrack *> tracks;
    natives.reserve(link.hub.size());
    for (const HubTrack &track : link.hub) {
        natives.push_back(track.native);
        tracks.emplace(track.native, &track);
    }
    link.hubIds = assignIds(natives, link.baseHub, {}, [&](const std::string &native) {
        auto found = tracks.find(native);
        if (found == tracks.end() || found->second->path.empty()) return "hub:" + native;
        return idOfPath(found->second->path);
    });
    link.remoteIds = assignIds(link.keys, link.baseRemote, {}, [&](const std::string &key) {
        int entry = _doc.findEntry(key);
        std::string posix;
        if (entry < 0 || !_map.toHub(_doc.entryLocation((size_t)entry), posix)) return "remote:" + key;
        return foldPath(posix);
    });
}

void TraktorSync::placeTracks(const std::vector<TraktorLink *> &links, const TraktorPlaces &places) const {
    struct Wanted {
        TraktorPathMap::Target target;
        std::string key;  // of the entry that is there; "" = none
        bool analysed = false;
        FileState file = FileState::Unknown;
        uint64_t sizeKB = 0;
    };
    struct OnlyHub {
        TraktorLink *link;
        std::string id;
        const HubTrack *track;
        std::string place;  // key of wanted
    };
    struct OnlyRemote {
        TraktorLink *link;
        std::string id, key;
    };
    std::map<std::string, Wanted> wanted;  // by placeKey
    std::unordered_set<std::string> wantedFiles;
    std::vector<OnlyHub> onlyHub;
    std::vector<OnlyRemote> onlyRemote;
    std::set<std::string> wantedIds;

    for (TraktorLink *link : links) {
        link->notInRemote.clear();
        link->notInHub.clear();
        link->hubLocations.clear();
        link->labels.clear();
        link->newKeys.clear();
        link->newEntries.clear();
        if (link->state != TraktorLink::State::Ok && link->state != TraktorLink::State::New) continue;

        // What the review has to name: tracks one side has more copies of.
        const std::map<std::string, size_t> inHub = countsOf(link->hubIds), inRemote = countsOf(link->remoteIds);
        auto differs = [&](const std::string &id) {
            auto h = inHub.find(id), r = inRemote.find(id);
            return (h == inHub.end() ? 0 : h->second) != (r == inRemote.end() ? 0 : r->second);
        };
        for (size_t i = 0; i < link->hubIds.size(); i++) {
            const std::string &id = link->hubIds[i];
            if (!differs(id) || link->labels.count(id)) continue;
            const HubTrack &track = link->hub[i];
            TrackTags tags;
            if (places.hubTags) tags = places.hubTags(track.native);
            link->labels[id] = trackLabel(tags.artist, tags.title, track.path.empty() ? track.native : track.path);
        }
        for (size_t i = 0; i < link->remoteIds.size(); i++) {
            const std::string &id = link->remoteIds[i];
            if (!differs(id) || link->labels.count(id)) continue;
            int entry = _doc.findEntry(link->keys[i]);
            link->labels[id] = entry < 0 ? fileName(link->keys[i])
                                         : trackLabel(_doc.entryArtist((size_t)entry), _doc.entryTitle((size_t)entry),
                                                      link->keys[i]);
        }

        std::unordered_set<std::string> done;
        for (size_t i = 0; i < link->hubIds.size(); i++) {
            const std::string &id = link->hubIds[i];
            const HubTrack &track = link->hub[i];
            if (inRemote.count(id) || done.count(id)) continue;
            if (track.path.empty()) {
                link->notInRemote[id] = track.problem;  // unless a later copy has a file
                continue;
            }
            done.insert(id);
            link->notInRemote.erase(id);
            TraktorPathMap::Target target;
            if (!_map.toTraktor(track.path, places.volumeNameByUUID, target)) {
                link->notInRemote[id] = "No folder rule for new tracks from there";
                continue;
            }
            if (!isWritable(target.loc.key())) {
                link->notInRemote[id] = "Traktor can't store this file name";
                continue;
            }
            const std::string place = placeKey(target.loc);
            wantedFiles.insert(foldPath(target.loc.file));
            wanted[place].target = target;
            onlyHub.push_back({link, id, &track, place});
        }

        done.clear();
        for (size_t i = 0; i < link->remoteIds.size(); i++) {
            const std::string &id = link->remoteIds[i];
            if (inHub.count(id) || !done.insert(id).second) continue;
            if (isUnmatchedId(id)) {
                link->notInHub[id] = "No folder rule for its disk or folder";
                continue;
            }
            wantedIds.insert(id);
            onlyRemote.push_back({link, id, link->keys[i]});
        }
    }

    // foobar2000 -> Traktor: the entry that is there already, else a new one.
    if (!wanted.empty()) {
        for (size_t i = 0; i < _doc.entryCount(); i++) {
            NmlLocation loc = _doc.entryLocation(i);
            if (!wantedFiles.count(foldPath(loc.file))) continue;
            auto found = wanted.find(placeKey(loc));
            if (found == wanted.end()) continue;
            Wanted &w = found->second;
            bool analysed = _doc.entryAnalysed(i);
            if (!w.key.empty() && (w.analysed || !analysed)) continue;
            w.key = loc.key();
            w.analysed = analysed;
        }
        for (auto &w : wanted) {
            if (!w.second.key.empty() || !places.traktorFile) continue;
            w.second.file = places.traktorFile(w.second.target, w.second.sizeKB);
        }
    }
    for (const OnlyHub &item : onlyHub) {
        const Wanted &w = wanted[item.place];
        if (!w.key.empty()) {
            item.link->newKeys[item.id] = w.key;
            continue;
        }
        const std::string &disk = w.target.loc.volume;
        switch (w.file) {
            case FileState::Exists: {
                TrackTags tags;
                if (places.hubTags) tags = places.hubTags(item.track->native);
                NmlNewEntry entry;
                entry.loc = w.target.loc;
                entry.title = writableTag(tags.title);
                entry.artist = writableTag(tags.artist);
                entry.album = writableTag(tags.album);
                entry.importDate = places.importDate;
                entry.sizeKB = w.sizeKB;
                item.link->newKeys[item.id] = entry.loc.key();
                item.link->newEntries[item.id] = std::move(entry);
                break;
            }
            case FileState::Missing:
                item.link->notInRemote[item.id] = "Not on the disk \"" + disk + "\"";
                break;
            case FileState::NotConnected:
                item.link->notInRemote[item.id] = "The disk \"" + disk + "\" is not connected";
                break;
            case FileState::Unknown:
                item.link->notInRemote[item.id] = "Its file can't be checked now";
                break;
        }
    }

    // Traktor -> foobar2000: the Media Library's track, else the file itself.
    std::map<std::string, std::string> inLibrary;
    if (!wantedIds.empty() && places.libraryLocations) inLibrary = places.libraryLocations(wantedIds);
    for (const OnlyRemote &item : onlyRemote) {
        auto found = inLibrary.find(item.id);
        if (found != inLibrary.end()) {
            item.link->hubLocations[item.id] = found->second;
            continue;
        }
        int entry = _doc.findEntry(item.key);
        std::string posix;
        if (entry < 0 || !_map.toHub(_doc.entryLocation((size_t)entry), posix)) {
            item.link->notInHub[item.id] = "No folder rule for its disk or folder";
            continue;
        }
        switch (places.hubFile ? places.hubFile(posix) : FileState::Unknown) {
            case FileState::Exists:
                item.link->hubLocations[item.id] = kFileScheme + posix;
                break;
            case FileState::Missing:
                item.link->notInHub[item.id] = "File not found";
                break;
            case FileState::NotConnected:
                item.link->notInHub[item.id] = "Its disk is not connected";
                break;
            case FileState::Unknown:
                item.link->notInHub[item.id] = "Its file can't be checked now";
                break;
        }
    }
}

std::string TraktorSync::writeProblem(const TraktorWrite &write) const {
    const TraktorLink &link = *write.link;
    if (link.state == TraktorLink::State::New) {
        std::string problem = traktorNameProblem(write.name);
        for (const std::string &folder : write.folderPath) {
            if (problem.empty()) problem = traktorNameProblem(folder);
        }
        if (!problem.empty()) return problem;
    } else if (link.state == TraktorLink::State::Gone) {
        return "The playlist is gone from Traktor.";
    } else if (link.state == TraktorLink::State::NotUsable) {
        return "The playlist can't be changed: " + link.problem + ".";
    }
    const std::set<std::string> own = idsIn(link.remoteIds);
    for (const std::string &id : write.ids) {
        if (!own.count(id) && !link.newKeys.count(id)) return "One of its tracks has no place in Traktor's collection.";
    }
    return "";
}

NmlEdit TraktorSync::buildEdit(const std::vector<TraktorWrite> &writes) const {
    const std::vector<NmlNode> &nodes = _doc.nodes();
    NmlEdit out;
    std::set<std::string> newKeys;
    std::map<std::string, std::string> newFolders;  // path -> tempId
    std::set<std::pair<std::string, std::string>> newNames;  // folder, playlist name

    for (const TraktorWrite &write : writes) {
        const TraktorLink &link = *write.link;

        // The playlist's own entries first, copy by copy.
        std::unordered_map<std::string, StringList> own;
        for (size_t i = 0; i < link.remoteIds.size(); i++) own[link.remoteIds[i]].push_back(link.keys[i]);
        std::unordered_map<std::string, size_t> used;
        StringList keys;
        for (const std::string &id : write.ids) {
            auto mine = own.find(id);
            if (mine != own.end()) {
                size_t copy = std::min(used[id]++, mine->second.size() - 1);
                keys.push_back(mine->second[copy]);
                continue;
            }
            auto fresh = link.newKeys.find(id);
            if (fresh == link.newKeys.end()) continue;  // see writeProblem()
            auto entry = link.newEntries.find(id);
            if (entry != link.newEntries.end() && newKeys.insert(fresh->second).second) {
                out.newEntries.push_back(entry->second);
            }
            keys.push_back(fresh->second);
        }

        if (link.state == TraktorLink::State::New) {
            int parent = 0;
            std::string path, tempParent;
            for (const std::string &folder : write.folderPath) {
                path += folder + '\0';
                int found = -1;
                if (tempParent.empty()) {
                    for (int child : nodes[(size_t)parent].children) {
                        const NmlNode &n = nodes[(size_t)child];
                        if (n.folder && n.name == folder) found = child;
                    }
                }
                if (found >= 0) {
                    parent = found;
                    continue;
                }
                auto added = newFolders.emplace(path, "folder" + std::to_string(newFolders.size()));
                if (added.second) {
                    NmlNewNode n;
                    n.tempId = added.first->second;
                    n.folder = true;
                    n.name = folder;
                    n.parent = tempParent.empty() ? parent : -1;
                    n.parentTempId = tempParent;
                    out.newNodes.push_back(std::move(n));
                }
                tempParent = added.first->second;
            }
            auto taken = [&](const std::string &candidate) {
                if (newNames.count({path, candidate})) return true;
                if (!tempParent.empty()) return false;
                const std::vector<int> &children = nodes[(size_t)parent].children;
                return std::any_of(children.begin(), children.end(), [&](int child) {
                    return !nodes[(size_t)child].folder && nodes[(size_t)child].name == candidate;
                });
            };
            std::string unique = write.name;
            for (int n = 2; taken(unique); n++) unique = write.name + " " + std::to_string(n);
            newNames.insert({path, unique});

            NmlNewNode n;
            n.tempId = link.uuid;
            n.name = unique;
            n.uuid = link.uuid;
            n.parent = tempParent.empty() ? parent : -1;
            n.parentTempId = tempParent;
            out.newNodes.push_back(std::move(n));
        } else if (keys == link.keys) {
            continue;
        }
        out.playlistKeys[link.uuid] = std::move(keys);
    }
    return out;
}

std::string traktorNameProblem(const std::string &name) {
    if (name.find_first_not_of(' ') == std::string::npos) return "The name is empty.";
    if (name.find('\\') != std::string::npos) return "Traktor doesn't allow a backslash in names.";
    if (!isWritable(name)) return "Traktor doesn't allow this name.";
    return "";
}

// --- Folder rules -------------------------------------------------------------

namespace {

bool readString(NSDictionary *object, NSString *key, std::string &out) {
    id value = object[key];
    if (!value) return true;
    if (![value isKindOfClass:[NSString class]]) return false;
    const char *utf8 = [(NSString *)value UTF8String];
    if (!utf8) return false;
    out = utf8;
    return true;
}

NSString *jsonString(const std::string &s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] ?: @"";
}

} // namespace

bool rulesFromJSON(const std::string &json, std::vector<FolderRule> &rules) {
    @autoreleasepool {
        rules.clear();
        NSData *data = [NSData dataWithBytes:json.data() length:json.size()];
        id parsed = data.length > 0 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (![parsed isKindOfClass:[NSArray class]]) return false;
        std::vector<FolderRule> out;
        for (id value in (NSArray *)parsed) {
            if (![value isKindOfClass:[NSDictionary class]]) return false;
            FolderRule rule;
            id newTracks = value[@"newTracks"];
            if (newTracks && ![newTracks isKindOfClass:[NSNumber class]]) return false;
            rule.newTracks = [newTracks boolValue];
            if (!readString(value, @"volume", rule.volume) || !readString(value, @"prefix", rule.prefix) ||
                !readString(value, @"folder", rule.folder) ||
                !readString(value, @"volumeUUID", rule.volumeUUID)) return false;
            out.push_back(std::move(rule));
        }
        rules = std::move(out);
        return true;
    }
}

std::string rulesToJSON(const std::vector<FolderRule> &rules) {
    @autoreleasepool {
        NSMutableArray *list = [NSMutableArray array];
        for (const FolderRule &rule : rules) {
            [list addObject:@{
                @"volume": jsonString(rule.volume),
                @"prefix": jsonString(rule.prefix),
                @"folder": jsonString(rule.folder),
                @"volumeUUID": jsonString(rule.volumeUUID),
                @"newTracks": @(rule.newTracks),
            }];
        }
        NSData *data = [NSJSONSerialization dataWithJSONObject:list options:NSJSONWritingWithoutEscapingSlashes
                                                         error:nil];
        return std::string((const char *)data.bytes, data.length);
    }
}

std::set<std::string> topFoldersBelow(const std::string &folder, const std::vector<std::string> &paths) {
    std::set<std::string> out;
    if (folder.empty()) return out;
    const std::string start = folder.back() == '/' ? folder : folder + "/";
    for (const std::string &path : paths) {
        if (path.compare(0, start.size(), start) != 0) continue;
        size_t slash = path.find('/', start.size());
        if (slash != std::string::npos && slash > start.size()) out.insert(path.substr(start.size(), slash - start.size()));
    }
    return out;
}

std::vector<FolderRule> withPresentNames(const std::vector<FolderRule> &rules,
                                         const std::map<std::string, std::string> &volumeNameByUUID) {
    std::vector<FolderRule> out = rules;
    for (const FolderRule &rule : rules) {
        auto named = rule.volumeUUID.empty() ? volumeNameByUUID.end() : volumeNameByUUID.find(rule.volumeUUID);
        if (named == volumeNameByUUID.end() || named->second == rule.volume) continue;
        FolderRule present = rule;
        present.volume = named->second;
        present.newTracks = false;  // the rule itself sees to that
        out.push_back(std::move(present));
    }
    return out;
}

std::vector<FolderRule> defaultRules(const NmlDocument &doc, const RuleHints &hints) {
    std::vector<FolderRule> rules;
    if (!hints.bootVolume.empty()) {
        FolderRule rule;
        rule.volume = hints.bootVolume;
        rule.folder = "/";
        rule.newTracks = true;
        rules.push_back(std::move(rule));
    }
    if (hints.shareFolder.empty()) return rules;

    if (!hints.ssdUUID.empty()) {
        auto inShare = [&](const std::set<std::string> &folders) {
            std::set<std::string> share;
            for (const std::string &f : hints.shareTopFolders) share.insert(foldPath(f));
            return std::count_if(folders.begin(), folders.end(),
                                 [&](const std::string &f) { return share.count(foldPath(f)) > 0; });
        };
        FolderRule rule;
        rule.volume = hints.ssdName;
        rule.prefix = hints.ssdSubfolder;
        if (hints.ssdConnected && inShare(hints.ssdTopFolders) > inShare(hints.ssdSubfolderFolders)) rule.prefix.clear();
        rule.folder = hints.shareFolder;
        rule.volumeUUID = hints.ssdUUID;
        rule.newTracks = true;
        rules.push_back(std::move(rule));
    }
    const std::vector<FolderStat> stats =
        folderStats(doc.entryCount(), [&](size_t i) { return doc.entryLocation(i); });
    for (FolderRule &rule : suggestRules(stats, hints.shareFolder, hints.shareTopFolders)) {
        if (rule.volume == hints.bootVolume && rule.prefix.empty()) continue;
        rules.push_back(std::move(rule));
    }
    return rules;
}

// --- Processes ------------------------------------------------------------------

bool isTraktorExecutable(const std::string &path) {
    static const char kInside[] = ".app/Contents/MacOS/";
    size_t inside = path.rfind(kInside);
    if (inside == std::string::npos || inside == 0) return false;
    size_t slash = path.rfind('/', inside);
    if (slash == std::string::npos) return false;
    // Not the crash reporter beside it: it can outlive Traktor.
    return path.compare(slash + 1, 8, "Traktor ") == 0 &&
           path.compare(inside + sizeof(kInside) - 1, 7, "Traktor") == 0;
}

} // namespace plorg_link
