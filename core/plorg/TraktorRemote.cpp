//
//  TraktorRemote.cpp
//  foo_plorg
//

#include "plorg/TraktorRemote.h"

#include "common/Path.h"
#include "common/ShutdownGate.h"
#include "common/Text.h"
#include "plorg/LinkPolicy.h"
#include "plorg/LocalTrackIndex.h"
#include "plorg/MirrorIndex.h"
#include "plorg/PlorgSettings.h"
#include "plorg/TraktorCollectionFile.h"
#include "plorg/TraktorSync.h"

#include <atomic>
#include <cerrno>
#include <exception>
#include <unordered_map>
#include <unordered_set>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

using StringList = std::vector<std::string>;

// What the work on the lane needs of the settings.
struct Settings {
    std::string collection, rules;
    std::string shareFolder, ssdUuid, ssdName, ssdSubfolder;
};

Settings settingsNow(const TraktorServices &services) {
    SettingsStore &store = *services.settings;
    Settings s;
    s.collection = normalizeFolderSetting(textSetting(store, settings::kTraktorCollection), services.home, services.style);
    s.rules = textSetting(store, settings::kTraktorRules);
    s.shareFolder = normalizeFolderSetting(textSetting(store, settings::kMirrorShareFolder), services.home, services.style);
    if (mirrorEnabled(store)) {
        s.ssdUuid = text::upper(textSetting(store, settings::kMirrorVolumeUUID));
        s.ssdName = textSetting(store, settings::kMirrorVolumeName);
        if (!normalizeSubfolder(textSetting(store, settings::kMirrorSubfolder), s.ssdSubfolder, services.style)) s.ssdUuid.clear();
    }
    return s;
}

struct Disks {
    std::string boot;                                 // name
    std::map<std::string, std::string> names, paths;  // by UUID

    explicit Disks(TraktorHost &host) : boot(host.bootVolume()) {
        for (const MirrorVolume &volume : host.volumes()) {
            if (volume.uuid.empty() || volume.mountPath.empty()) continue;
            names[volume.uuid] = volume.name;
            paths[volume.uuid] = volume.mountPath;
        }
    }
};

// The files at foobar2000's locations, one question per volume.
class Locations {
public:
    explicit Locations(LinkHub &hub) : hub_(hub) {}

    std::string path(const HubLocation &location, const std::string &native) {
        if (location.kind == HubLocation::Kind::File) return location.path;
        if (location.kind != HubLocation::Kind::Volume) return "";
        auto known = roots_.find(location.volumeUUID);
        if (known == roots_.end()) {
            std::string root = hub_.nativePath(native);
            const std::string end = "/" + location.path;
            if (root.starts_with('/') && root.ends_with(end)) root.resize(root.size() - end.size());
            else root.clear();
            known = roots_.emplace(location.volumeUUID, std::move(root)).first;
        }
        return known->second.empty() ? std::string() : known->second + "/" + location.path;
    }
    std::string path(const std::string &native) { return path(parseHubNative(native), native); }

private:
    LinkHub &hub_;
    std::unordered_map<std::string, std::string> roots_;  // "" = foobar2000 can't tell
};

bool factsOf(const HubTracks &tracks, size_t i, TrackFacts &facts) {
    const std::optional<TrackInfo> info = tracks.info(i);
    if (!info) return false;
    facts.artist = text::join(info->artists, "; ");
    facts.title = text::join(info->titles, " ");
    facts.isrc = text::join(info->isrcs, "; ");
    facts.tidalId = text::join(info->tidalIds, "; ");
    facts.seconds = info->seconds;
    return true;
}

// Where a track is among those of a job.
struct TrackAt {
    const HubTracks *tracks;
    size_t row;
};

struct TidalMatch {
    std::string location;  // "" = no local file
    bool searched = false;
};

// What a write needs of the read before it.
struct TraktorSession final : LinkSession {
    std::string path, stamp;
    std::unique_ptr<NmlDocument> doc;
    std::unique_ptr<TraktorPathMap> map;
    std::map<std::string, TraktorLink> links;  // by link ID
};

RemoteNode treeNode(const NmlDocument &doc, int index, const StringList &path) {
    const NmlNode &node = doc.nodes()[static_cast<size_t>(index)];
    RemoteNode out;
    out.name = node.name;
    out.path = path;
    if (!node.folder) {
        std::string why;
        out.remoteId = node.uuid;
        out.trackCount = node.entryCount;
        if (!doc.playlistEditable(index, why)) out.problem = why;
        return out;
    }
    const bool root = index == 0;
    StringList inside = path;
    if (root) out.name = "Traktor";
    else inside.push_back(node.name);
    out.isFolder = true;
    for (const int child : node.children) {
        // Traktor's own lists, which it does not show among the playlists.
        const std::string &childName = doc.nodes()[static_cast<size_t>(child)].name;
        if (root && (childName == "_LOOPS" || childName == "_RECORDINGS")) continue;
        out.children.push_back(treeNode(doc, child, inside));
    }
    return out;
}

// What a look at the collection found, for the status text.
struct Look {
    std::string path, problem;
    size_t entries = 0, playlists = 0;
};

// The work on the lane. It can outlast the remote.
class Collection {
public:
    using Looked = std::function<void(Look)>;  // called on the lane
    Collection(const TraktorServices &services, Looked looked) : services_(services), looked_(std::move(looked)) {}

    // Any thread
    void cancel() { cancelled_.store(true); }
    // Once the new collection is being written (a second or two), let it come
    // to its end, so that its temporary file does not stay behind.
    void waitForSwap() {
        gate_.beginShutdown();
        (void)gate_.waitForDrain(Millis(5000));
    }

    // Lane only
    std::unique_ptr<NmlDocument> read(const Settings &settings, std::string &err) {
        std::string stamp;
        return read(pathOf(settings), stamp, err);
    }
    void waitUntilSaved(const Settings &settings);
    std::vector<FolderRule> rulesFor(const NmlDocument &doc, const Settings &settings, const LinkReadJob &job) {
        const Disks disks(*services_.host);
        return suggestedRules(doc, settings, disks, aliasesOf(settings), job);
    }
    LinkReadResultPtr readJob(LinkReadJob &job, const Settings &settings);
    void write(const std::vector<LinkWrite> &writes, TraktorSession &session, const std::function<bool()> &beforeWrite, LinkWriteResult &result);

private:
    using TidalRows = std::unordered_map<std::string, std::vector<HubTrack *>>;  // by TIDAL id
    using TracksByNative = std::unordered_map<std::string, TrackAt>;

    FileState fileState(const std::string &path, uint64_t &sizeKB);
    FileState fileStateAnySpelling(const std::string &path, uint64_t &sizeKB);
    FileState traktorFile(const TraktorPathMap::Target &target, const Disks &disks, uint64_t &sizeKB);
    std::set<std::string> foldersIn(const std::string &folder);
    std::string pathOf(const Settings &settings);
    std::unique_ptr<NmlDocument> parse(const std::string &path, std::string &stamp, std::string &err);
    std::unique_ptr<NmlDocument> read(const std::string &path, std::string &stamp, std::string &err);
    std::vector<FolderAlias> aliasesOf(const Settings &settings);
    std::vector<FolderRule> suggestedRules(const NmlDocument &doc, const Settings &settings, const Disks &disks, const std::vector<FolderAlias> &aliases,
                                           const LinkReadJob &job);
    void matchTidal(const TidalRows &rows, const TracksByNative &tracks, const LinkReadJob &job);

    const TraktorServices services_;
    const Looked looked_;
    std::atomic<bool> cancelled_{false};
    ShutdownGate gate_;  // held while the collection is swapped

    uint64_t tidalGeneration_ = 0;  // of the library
    std::unordered_map<std::string, TidalMatch> tidal_;
};

// --- Files --------------------------------------------------------------------------

FileState Collection::fileState(const std::string &path, uint64_t &sizeKB) {
    const Result<FileInfo> info = services_.files->stat(path);
    if (info) {
        sizeKB = info.value().size / 1024;
        return info.value().type == FileInfo::Type::File ? FileState::Exists : FileState::Missing;
    }
    // A name that isn't there counts as missing on a disk that has gone, too.
    // Windows: ERROR_FILE_NOT_FOUND is 2 as ENOENT is, ERROR_PATH_NOT_FOUND 3.
    const Error &error = info.error();
    const bool noSuchName = error.kind == ErrorKind::Unreachable && (error.code == ENOENT || error.code == ENOTDIR || error.code == 3);
    return error.kind == ErrorKind::NotFound || noSuchName ? FileState::Missing : FileState::Unknown;
}

// Some file systems tell the two Unicode spellings of a name apart.
FileState Collection::fileStateAnySpelling(const std::string &path, uint64_t &sizeKB) {
    const FileState state = fileState(path, sizeKB);
    if (state != FileState::Missing) return state;
    for (const text::Form form : {text::Form::Composed, text::Form::Decomposed}) {
        const std::string other = text::normalize(path, form);
        if (other.empty() || other == path) continue;
        const FileState found = fileState(other, sizeKB);
        if (found != FileState::Missing) return found;
    }
    return FileState::Missing;
}

std::set<std::string> Collection::foldersIn(const std::string &folder) {
    std::set<std::string> out;
    (void)services_.files->visit(folder, [&](const std::string &name, FileInfo::Type type) {
        if (type == FileInfo::Type::Folder && !name.starts_with('.')) out.insert(name);
        return true;
    });
    return out;
}

std::string Collection::pathOf(const Settings &settings) {
    if (!settings.collection.empty()) return settings.collection;
    const StringList found = findCollections(*services_.files, services_.documents, services_.style);
    return found.empty() ? std::string() : found.front();
}

// err: a sentence.
std::unique_ptr<NmlDocument> Collection::parse(const std::string &path, std::string &stamp, std::string &err) {
    if (path.empty()) {
        err = "No Traktor collection was found.";
        return nullptr;
    }
    stamp = services_.disk->stamp(path);
    if (stamp.empty()) {
        err = "Traktor's collection is not there.";
        return nullptr;
    }
    std::string why;
    const std::shared_ptr<const NmlBytes> bytes = NmlBytes::read(*services_.files, path, why);
    std::unique_ptr<NmlDocument> doc = bytes ? NmlDocument::parse(bytes, why, &cancelled_) : nullptr;
    if (!doc) {
        err = "Traktor's collection can't be read: " + why + ".";
        return nullptr;
    }
    if (services_.disk->stamp(path) != stamp) {
        err = "Traktor's collection is just being saved.";
        return nullptr;
    }
    return doc;
}

std::unique_ptr<NmlDocument> Collection::read(const std::string &path, std::string &stamp, std::string &err) {
    std::unique_ptr<NmlDocument> doc;
    try {
        doc = parse(path, stamp, err);
    } catch (const std::exception &e) {
        err = std::string("Traktor's collection can't be read: ") + e.what() + ".";
    }
    Look look{.path = path, .problem = doc ? std::string() : err};
    if (doc) {
        look.entries = doc->entryCount();
        for (const NmlNode &node : doc->nodes()) look.playlists += !node.folder;
    }
    looked_(std::move(look));
    return doc;
}

// Traktor has quit and may still be writing.
void Collection::waitUntilSaved(const Settings &settings) {
    const std::string path = pathOf(settings);
    std::string last;
    int same = 0;
    for (int i = 0; i < 120 && !path.empty() && !cancelled_.load(); i++) {
        const std::string stamp = services_.disk->stamp(path);
        same = stamp == last ? same + 1 : 0;
        last = stamp;
        if (same >= 4 && fileLooksComplete(*services_.files, path)) break;
        services_.host->pause(Millis(500));
    }
}

FileState Collection::traktorFile(const TraktorPathMap::Target &target, const Disks &disks, uint64_t &sizeKB) {
    std::string root;
    if (!target.volumeUUID.empty()) {
        const auto found = disks.paths.find(target.volumeUUID);
        if (found == disks.paths.end()) return FileState::NotConnected;
        root = found->second;
    } else if (target.loc.volume != disks.boot) {
        for (const auto &[uuid, name] : disks.names) {
            if (name == target.loc.volume) root = disks.paths.at(uuid);
        }
        if (root.empty()) return FileState::NotConnected;
    }
    if (root == "/") root.clear();
    return fileStateAnySpelling(root + "/" + target.relPath, sizeKB);
}

// --- Folder rules -----------------------------------------------------------------------

std::vector<FolderAlias> Collection::aliasesOf(const Settings &settings) {
    const std::string target = settings.shareFolder.empty() ? "" : services_.host->linkTarget(settings.shareFolder);
    if (target.empty() || target == settings.shareFolder) return {};
    return {{target, settings.shareFolder}};
}

std::vector<FolderRule> Collection::suggestedRules(const NmlDocument &doc, const Settings &settings, const Disks &disks,
                                                   const std::vector<FolderAlias> &aliases, const LinkReadJob &job) {
    RuleHints hints;
    hints.bootVolume = disks.boot;
    hints.shareFolder = settings.shareFolder;
    hints.ssdUUID = settings.ssdUuid;
    hints.ssdName = settings.ssdName;
    hints.ssdSubfolder = settings.ssdSubfolder;
    if (!settings.shareFolder.empty()) {
        const TraktorPathMap map({}, aliases);
        Locations locations(*services_.hub);
        const auto addFolders = [&](const HubTracks &tracks) {
            for (size_t i = 0; i < tracks.count(); i++) {
                if ((i & 4095) == 0 && cancelled_.load()) return;
                const std::string path = locations.path(tracks.place(i).location);
                if (path.empty()) continue;
                const std::set<std::string> found = topFoldersBelow(settings.shareFolder, {map.hubPath(path)});
                hints.shareTopFolders.insert(found.begin(), found.end());
            }
        };
        addFolders(*job.library);
        for (const LinkReadRequest &request : job.requests) if (request.tracks) addFolders(*request.tracks);
    }
    const auto ssd = disks.paths.find(settings.ssdUuid);
    if (!settings.ssdUuid.empty() && ssd != disks.paths.end()) {
        hints.ssdConnected = true;
        hints.ssdName = disks.names.at(settings.ssdUuid);
        hints.ssdTopFolders = foldersIn(ssd->second);
        hints.ssdSubfolderFolders = foldersIn(ssd->second + "/" + settings.ssdSubfolder);
    }
    return defaultRules(doc, hints);
}

// --- Reading --------------------------------------------------------------------------------

LinkReadResultPtr Collection::readJob(LinkReadJob &job, const Settings &settings) {
    const auto result = std::make_shared<LinkReadResult>();
    const auto failAll = [&](const std::string &problem) {
        for (const LinkReadRequest &request : job.requests) {
            LinkRead &read = result->links[request.link.linkId];
            if (read.state == LinkRead::State::Unchanged) continue;
            read.state = LinkRead::State::Failed;
            read.problem = problem;
        }
        return result;
    };

    const std::string path = pathOf(settings);
    if (!job.force && !path.empty()) {
        bool toRead = false;
        const std::string stamp = services_.disk->stamp(path);
        for (const LinkReadRequest &request : job.requests) {
            const bool same = !stamp.empty() && request.link.remoteStamp == stamp && nothingPending(request.link, request.hub);
            if (same) result->links[request.link.linkId].state = LinkRead::State::Unchanged;
            else toRead = true;
        }
        if (!toRead) return result;
    }

    // 200 MB or more: not to be freed on the main thread.
    const std::shared_ptr<TraktorSession> session(new TraktorSession, [executor = services_.executor](TraktorSession *last) {
        executor->post(Priority::Utility, [owned = std::shared_ptr<TraktorSession>(last)]() mutable { owned.reset(); });
    });
    std::string err;
    session->path = path;
    session->doc = read(path, session->stamp, err);
    if (!session->doc) return failAll(err);
    const NmlDocument &doc = *session->doc;

    const Disks disks(*services_.host);
    const std::vector<FolderAlias> aliases = aliasesOf(settings);
    std::vector<FolderRule> rules;
    if (settings.rules.empty()) {
        rules = suggestedRules(doc, settings, disks, aliases, job);
    } else if (!rulesFromJSON(settings.rules, rules)) {
        return failAll("The saved Traktor folders can't be read.");
    }
    session->map = std::make_unique<TraktorPathMap>(withPresentNames(rules, disks.names), aliases);
    const TraktorSync sync(doc, *session->map);

    Locations locations(*services_.hub);
    TracksByNative tracks;
    TidalRows tidalRows;
    std::vector<TraktorLink *> links;
    for (LinkReadRequest &request : job.requests) {
        LinkRecord &record = request.link;
        if (result->links[record.linkId].state == LinkRead::State::Unchanged) continue;
        TraktorLink &link = session->links[record.linkId];
        link.uuid = record.remoteId;
        link.create = record.state == "createPending" || creationWasLost(record);
        sync.readPlaylist(link);
        if (writeWasLost(record, link.keys)) revertWrite(record);
        link.baseHub = record.baseHub;
        link.baseRemote = record.baseRemote;
        for (size_t i = 0; i < request.hub.size(); i++) {
            const std::string &native = request.hub[i];
            const HubLocation location = parseHubNative(native);
            HubTrack track;
            track.native = native;
            track.path = locations.path(location, native);
            switch (location.kind) {
                case HubLocation::Kind::File: break;
                case HubLocation::Kind::Volume: track.problem = "Its disk is not connected"; break;
                case HubLocation::Kind::Tidal: track.problem = "No local file for this TIDAL track"; break;
                case HubLocation::Kind::Other: track.problem = "Not a file"; break;
            }
            link.hub.push_back(std::move(track));
            tracks.emplace(native, TrackAt{request.tracks.get(), i});
        }
        sync.assignLinkIds(link);
        links.push_back(&link);
    }

    // A TIDAL track stands for the local file. Looked up only for those that
    // have none yet or that Traktor does not have yet.
    std::unordered_set<std::string> searched;  // natives
    for (TraktorLink *link : links) {
        const std::set<std::string> there(link->remoteIds.begin(), link->remoteIds.end());
        for (size_t i = 0; i < link->hub.size(); i++) {
            if (there.count(link->hubIds[i])) continue;
            const HubLocation location = parseHubNative(link->hub[i].native);
            if (location.kind == HubLocation::Kind::Tidal) tidalRows[location.tidalId].push_back(&link->hub[i]);
        }
    }
    if (!tidalRows.empty()) {
        bool matched = false;
        matchTidal(tidalRows, tracks, job);
        for (const auto &[tidalId, rows] : tidalRows) {
            const TidalMatch &match = tidal_[tidalId];
            if (match.location.empty()) continue;
            const std::string local = locations.path(match.location);
            if (local.empty()) continue;
            matched = true;
            for (HubTrack *track : rows) {
                track->path = local;
                if (match.searched) searched.insert(track->native);
            }
        }
        if (matched) for (TraktorLink *link : links) sync.assignLinkIds(*link);
    }

    TraktorPlaces places;
    places.volumeNameByUUID = disks.names;
    const Date today = services_.calendar->local(services_.clock->wall()).date;
    places.importDate = std::to_string(today.year) + '/' + std::to_string(today.month) + '/' + std::to_string(today.day);
    places.traktorFile = [&](const TraktorPathMap::Target &target, uint64_t &sizeKB) {
        return cancelled_.load() ? FileState::Unknown : traktorFile(target, disks, sizeKB);
    };
    places.hubFile = [&](const std::string &posix) {
        uint64_t sizeKB = 0;
        return cancelled_.load() ? FileState::Unknown : fileStateAnySpelling(posix, sizeKB);
    };
    places.hubTags = [&](const std::string &native) {
        TrackTags tags;
        const auto track = tracks.find(native);
        const std::optional<TrackInfo> info = track == tracks.end() ? std::nullopt : track->second.tracks->info(track->second.row);
        if (!info) return tags;
        tags.artist = text::join(info->artists, ", ");
        tags.title = text::join(info->titles, " ");
        tags.album = text::join(info->albums, " ");
        return tags;
    };
    places.libraryLocations = [&](const std::set<std::string> &ids) {
        std::map<std::string, std::string> found;
        for (size_t i = 0; i < job.library->count() && found.size() < ids.size(); i++) {
            if ((i & 4095) == 0 && cancelled_.load()) break;
            const TrackPlace place = job.library->place(i);
            if (place.subsong != 0) continue;
            const std::string local = locations.path(place.location);
            if (local.empty()) continue;
            const std::string id = sync.idOfPath(local);
            if (ids.count(id)) found.emplace(id, place.location);
        }
        return found;
    };
    sync.placeTracks(links, places);

    for (const LinkReadRequest &request : job.requests) {
        const auto found = session->links.find(request.link.linkId);
        if (found == session->links.end()) continue;
        const TraktorLink &link = found->second;
        LinkRead &read = result->links[request.link.linkId];
        read.stamp = session->stamp;
        read.name = link.name;
        read.folderPath = link.folderPath;
        switch (link.state) {
            case TraktorLink::State::Ok: read.state = LinkRead::State::Read; break;
            case TraktorLink::State::New: read.state = LinkRead::State::New; break;
            case TraktorLink::State::Gone: read.state = LinkRead::State::Gone; continue;
            case TraktorLink::State::NotUsable:
                read.state = LinkRead::State::Failed;
                read.problem = "Traktor's playlist can't be used: " + link.problem + ".";
                continue;
        }
        read.remoteNatives = link.keys;
        read.hubIds = link.hubIds;
        read.remoteIds = link.remoteIds;
        read.notInRemote = link.notInRemote;
        read.notInHub = link.notInHub;
        read.hubLocations = link.hubLocations;
        read.labels = link.labels;
        // A match the user agreed to is in the base.
        std::map<std::string, std::string> agreed;
        for (const LinkBaseItem &item : link.baseHub) agreed[item.native] = item.id;
        for (size_t i = 0; i < link.hub.size(); i++) {
            if (!searched.count(link.hub[i].native)) continue;
            const auto known = agreed.find(link.hub[i].native);
            if (known == agreed.end() || known->second != link.hubIds[i]) read.unconfirmed.insert(link.hubIds[i]);
        }
    }
    if (cancelled_.load()) return failAll("foobar2000 is quitting.");
    result->session = session;
    return result;
}

// Fills tidal_ with the local files of these TIDAL tracks.
void Collection::matchTidal(const TidalRows &rows, const TracksByNative &tracks, const LinkReadJob &job) {
    if (tidalGeneration_ != job.libraryGeneration) {
        tidal_.clear();
        tidalGeneration_ = job.libraryGeneration;
    }
    StringList toFind;
    for (const auto &row : rows) {
        if (!tidal_.count(row.first)) toFind.push_back(row.first);
    }
    if (toFind.empty()) return;

    LocalTrackIndex index;
    for (size_t i = 0; i < job.library->count(); i++) {
        if ((i & 1023) == 0 && cancelled_.load()) return;
        TrackPlace place = job.library->place(i);
        if (place.subsong != 0) continue;
        TrackFacts facts;
        facts.location = std::move(place.location);
        const HubLocation::Kind kind = parseHubNative(facts.location).kind;
        if (kind != HubLocation::Kind::File && kind != HubLocation::Kind::Volume) continue;
        if (factsOf(*job.library, i, facts)) index.add(facts);
    }
    for (const std::string &tidalId : toFind) {
        TrackFacts facts;
        const auto track = tracks.find(rows.at(tidalId).front()->native);
        if (track != tracks.end()) (void)factsOf(*track->second.tracks, track->second.row, facts);
        facts.tidalId = tidalId;
        TidalMatch match;
        const TrackMatchKind kind = index.find(facts, match.location);
        if (kind == TrackMatchKind::None) match.location.clear();
        match.searched = kind == TrackMatchKind::Search;
        tidal_[tidalId] = match;
    }
}

// --- Writing ------------------------------------------------------------------------------------

void Collection::write(const std::vector<LinkWrite> &writes, TraktorSession &session, const std::function<bool()> &beforeWrite, LinkWriteResult &result) {
    struct Planned {
        const LinkWrite *write;
        std::string uuid;
        StringList keys;
    };
    std::vector<Planned> planned;
    NmlEdit edit;
    std::shared_ptr<const NmlBytes> after;
    const auto failAll = [&](const std::string &problem) {
        for (const Planned &p : planned) result.links[p.write->linkId].problem = problem;
    };

    {
        const TraktorSync sync(*session.doc, *session.map);
        std::vector<TraktorWrite> all;
        for (const LinkWrite &write : writes) {
            LinkWritten &written = result.links[write.linkId];
            const auto link = session.links.find(write.linkId);
            if (link == session.links.end()) {
                written.problem = "Traktor's playlist was not read.";
                continue;
            }
            TraktorWrite one{&link->second, write.ids, write.folderPath, write.name};
            written.problem = sync.writeProblem(one);
            written.name = link->second.name;
            written.folderPath = link->second.folderPath;
            if (!written.problem.empty()) continue;
            all.push_back(std::move(one));
            planned.push_back({&write, link->second.uuid, link->second.keys});
        }
        if (planned.empty()) return;

        edit = sync.buildEdit(all);
        for (Planned &p : planned) {
            const auto keys = edit.playlistKeys.find(p.uuid);
            if (keys != edit.playlistKeys.end()) p.keys = keys->second;
        }
        if (edit.playlistKeys.empty() && edit.newNodes.empty()) {
            // They hold it already.
            for (const Planned &p : planned) result.links[p.write->linkId].remote = linkItems(p.write->ids, p.keys);
            result.stamp = session.stamp;
            return;
        }

        std::string changed, err;
        if (!applyEdit(*session.doc, edit, changed, err)) return failAll("Traktor's collection was not changed: " + err + ".");
        after = NmlBytes::fromString(std::move(changed));
        if (!verifyEdit(*session.doc, edit, after, [this](std::string_view xml) { return services_.host->acceptsXml(xml); }, err)) {
            return failAll("Traktor's collection was not changed, the check found a mistake: " + err + ".");
        }
    }
    session.doc.reset();

    if (cancelled_.load()) return failAll("foobar2000 is quitting.");
    if (!beforeWrite()) return failAll("Traktor's collection was not changed: the links could not be saved.");

    SwapRequest request;
    request.path = session.path;
    request.expectedStamp = session.stamp;
    request.backupDir = services_.backups;
    request.bytes = after;
    request.style = services_.style;
    request.traktorRunning = [this] { return cancelled_.load() || services_.host->traktorOpenedAt().has_value(); };
    request.now = [this] { return static_cast<int64_t>(unixSeconds(services_.clock->wall())); };
    request.freeBytes = [&]() -> uint64_t {
        const Result<std::uint64_t> bytes = services_.files->freeSpace(session.path);
        return bytes ? bytes.value() : 0;
    };
    std::string stamp, err;
    {
        const ShutdownGate::Entry entry = gate_.enter();
        if (!entry) return failAll("foobar2000 is quitting.");
        if (!swapCollection(*services_.files, *services_.disk, request, stamp, err)) return failAll("Traktor's collection was not changed: " + err + ".");
    }
    after.reset();
    request.bytes.reset();

    // What the playlists hold now.
    std::string readStamp;
    const std::unique_ptr<NmlDocument> doc = read(session.path, readStamp, err);
    if (!doc || readStamp != stamp) return failAll("Traktor's collection was changed, but can't be read back now.");
    const TraktorSync sync(*doc, *session.map);
    for (const Planned &p : planned) {
        LinkWritten &written = result.links[p.write->linkId];
        TraktorLink link;
        link.uuid = p.uuid;
        sync.readPlaylist(link);
        if (link.state != TraktorLink::State::Ok) {
            written.problem = "Traktor's playlist can't be read back.";
            continue;
        }
        // The planned ids, as far as the tracks are the planned ones.
        link.baseRemote = linkItems(p.write->ids, p.keys);
        sync.assignLinkIds(link);
        written.remote = linkItems(link.remoteIds, link.keys);
        written.name = link.name;
        written.folderPath = link.folderPath;
    }
    result.stamp = stamp;
    services_.log->line("Traktor's collection was changed: " + std::to_string(planned.size()) + " playlist(s), " +
                        std::to_string(edit.newEntries.size()) + " new track(s)");
}

// --- The remote -------------------------------------------------------------------------------------

class TraktorRemote final : public LinkRemote, public std::enable_shared_from_this<TraktorRemote> {
public:
    explicit TraktorRemote(TraktorServices services) : services_(std::move(services)), watch_(services_.host, services_.executor) {
        lane_ = services_.executor->makeLane("com.foobar2000.plorg.traktor", Priority::Utility);
    }

    std::string kind() const override { return "traktor"; }
    std::string displayName() const override { return "Traktor"; }
    bool allowsDuplicates() const override { return true; }

    void start(Events events) override {
        if (started_ || stopped_) return;
        started_ = true;
        events_ = std::move(events);
        collection_ = std::make_shared<Collection>(services_, [weak = weak_from_this(), executor = services_.executor](Look look) {
            executor->postMain([weak, look = std::move(look)] {
                const auto self = weak.lock();
                if (self && !self->stopped_) self->lookedAt(look);
            });
        });
        watch_.start([this](bool running, int64_t openedAt) { traktorChanged(running, openedAt); });
        services_.host->startWatching([this] { watch_.applicationChanged(); }, [this] { events_.canPlaceMore(); });
    }

    void stop() override {
        if (stopped_) return;
        stopped_ = true;
        if (!started_) return;
        collection_->cancel();
        watch_.stop();
        services_.host->stopWatching();
        collection_->waitForSwap();
    }

    void settingsChanged() override { looked_ = false; }

    WhyNot whyNotWritable() override {
        if (!mayWrite()) return "Changes for Traktor wait: changing its collection is off in the preferences.";
        if (watch_.running()) return "Changes for Traktor wait until it is closed.";
        if (saving_) return "Changes for Traktor wait until it is done saving.";
        return std::nullopt;
    }

    std::string statusText() override {
        std::string out;
        if (look_ && !look_->problem.empty()) {
            out = look_->problem + ' ';
        } else if (look_ && looked_) {
            out = std::string(path::fileName(path::parent(look_->path, services_.style), services_.style)) + ": " + services_.host->number(look_->entries) + " tracks, " +
                  services_.host->number(look_->playlists) + " playlists. ";
        }
        out += watch_.running() ? "Traktor is running." : "Traktor is closed.";
        if (!mayWrite()) out += " plorg doesn't change the collection.";
        return out;
    }

    void refreshStatus(std::function<void()> done) override {
        watch_.check();
        if (looked_) return done();
        work<std::monostate>([](Collection &collection, const Settings &settings) {
            std::string err;
            (void)collection.read(settings, err);
            return std::monostate{};
        }, [done = std::move(done)](const std::monostate &) { done(); });
    }

    void loadTree(std::function<void(std::shared_ptr<const RemoteNode>, const WhyNot &)> done) override {
        struct Tree {
            std::shared_ptr<const RemoteNode> root;
            WhyNot problem;
        };
        work<Tree>([](Collection &collection, const Settings &settings) -> Tree {
            std::string err;
            const std::unique_ptr<NmlDocument> doc = collection.read(settings, err);
            if (!doc) return {nullptr, err};
            return {std::make_shared<const RemoteNode>(treeNode(*doc, 0, {})), std::nullopt};
        }, [done = std::move(done)](const Tree &tree) { done(tree.root, tree.problem); });
    }

    std::string newRemoteId() override { return newPlaylistUUID(); }

    WhyNot whyNotName(const std::string &name) override {
        const std::string problem = traktorNameProblem(name);
        return problem.empty() ? std::nullopt : WhyNot(problem);
    }

    void suggestRules(LinkReadJobPtr job, std::function<void(const std::vector<FolderRule> &, const WhyNot &)> done) override {
        struct Suggested {
            std::vector<FolderRule> rules;
            WhyNot problem;
        };
        work<Suggested>([job = std::move(job)](Collection &collection, const Settings &settings) -> Suggested {
            std::string err;
            const std::unique_ptr<NmlDocument> doc = collection.read(settings, err);
            if (!doc) return {{}, err};
            return {collection.rulesFor(*doc, settings, *job), std::nullopt};
        }, [done = std::move(done)](const Suggested &s) { done(s.rules, s.problem); });
    }

    void read(LinkReadJobPtr job, std::function<void(LinkReadResultPtr)> done) override {
        watch_.check();
        work<LinkReadResultPtr>([job = std::move(job)](Collection &collection, const Settings &settings) {
            try {
                return collection.readJob(*job, settings);
            } catch (const std::exception &e) {
                const auto result = std::make_shared<LinkReadResult>();
                for (const LinkReadRequest &request : job->requests) {
                    result->links[request.link.linkId].problem = std::string("Traktor's playlists can't be read: ") + e.what() + ".";
                }
                return result;
            }
        }, std::move(done));
    }

    void write(std::vector<LinkWrite> writes, std::shared_ptr<LinkSession> session, std::function<bool()> beforeWrite,
               std::function<void(LinkWriteResultPtr)> done) override {
        work<LinkWriteResultPtr>([writes = std::move(writes), session = std::dynamic_pointer_cast<TraktorSession>(std::move(session)),
                                  beforeWrite = std::move(beforeWrite), why = whyNotWritable()](Collection &collection, const Settings &) {
            const auto result = std::make_shared<LinkWriteResult>();
            const auto failAll = [&](const std::string &problem) {
                for (const LinkWrite &write : writes) result->links[write.linkId].problem = problem;
            };
            if (why || !session || !session->doc) {
                failAll(why.value_or("The collection was not read."));
                return result;
            }
            try {
                collection.write(writes, *session, beforeWrite, *result);
            } catch (const std::exception &e) {
                failAll(std::string("Writing failed: ") + e.what() + ".");
            }
            session->doc.reset();
            return result;
        }, std::move(done));
    }

private:
    // body on the lane with the settings of now, then done on the main thread
    // unless the remote was stopped.
    template <class T>
    void work(std::function<T(Collection &, const Settings &)> body, std::function<void(T)> done) {
        lane_->post([self = shared_from_this(), collection = collection_, settings = settingsNow(services_),
                     body = std::move(body), done = std::move(done)]() mutable {
            T result = body(*collection, settings);
            const std::shared_ptr<Executor> executor = self->services_.executor;
            executor->postMain([self = std::move(self), done = std::move(done), result = std::move(result)]() mutable {
                if (!self->stopped_) done(std::move(result));
            });
        });
    }

    bool mayWrite() const { return services_.settings->getBool(settings::kTraktorWrite, settings::kDefaultTraktorWrite); }

    void traktorChanged(bool running, int64_t openedAt) {
        if (stopped_) return;
        if (running) return events_.changed();
        saving_ = true;
        events_.changed();
        work<std::monostate>([](Collection &collection, const Settings &settings) {
            collection.waitUntilSaved(settings);
            return std::monostate{};
        }, [this, openedAt](const std::monostate &) {
            saving_ = false;
            events_.changed();
            events_.closed(openedAt);
        });
    }

    void lookedAt(const Look &look) {
        looked_ = true;
        look_ = look;
        events_.changed();
    }

    const TraktorServices services_;
    TraktorWatch watch_;
    std::shared_ptr<Lane> lane_;
    std::shared_ptr<Collection> collection_;
    Events events_;
    bool started_ = false, stopped_ = false;
    bool saving_ = false;        // Traktor quit and may still be writing its collection
    bool looked_ = false;        // since the settings last changed
    std::optional<Look> look_;   // the last one
};

} // namespace

std::shared_ptr<LinkRemote> makeTraktorRemote(TraktorServices services) {
    return std::make_shared<TraktorRemote>(std::move(services));
}

JL_COMPONENT_END
