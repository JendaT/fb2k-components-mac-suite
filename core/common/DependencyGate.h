#pragma once

//
// DependencyGate.h - the decisions behind installing a missing suite
// component from a dependent's preferences (JLDependencyGate,
// JLComponentInstaller): which GitHub release to take, its checksum, whether
// its archive may be unpacked, where downloads may come from, what the gate
// shows, and the note that carries the install across a restart. And those
// behind the suite popover (JLSuitePopover): which components the suite's
// release list offers, and what each one's row says given what is installed.
//
// The archive rules are for the Mac's packages (mac/<bundle>, zipinfo).
//
// Inline up to GitHub's answers: every component compiles this through
// shared/jl_dependency, also those that have no core library to link yet.
//

#include "common/Base.h"

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <sstream>

JL_COMPONENT_BEGIN(dependency)

// ---------------------------------------------------------------------------
// Versions: "1.2.3" (a leading "v" allowed)
// ---------------------------------------------------------------------------

struct Version {
    int major = 0, minor = 0, patch = 0;
    bool valid = false;
};

inline Version parseVersion(const std::string &text) {
    Version v;
    size_t i = 0;
    if (i < text.size() && (text[i] == 'v' || text[i] == 'V')) i++;
    int *parts[3] = { &v.major, &v.minor, &v.patch };
    for (int p = 0; p < 3; p++) {
        if (p > 0) {
            if (i >= text.size() || text[i] != '.') return Version{};
            i++;
        }
        const size_t start = i;
        int value = 0;
        while (i < text.size() && std::isdigit(static_cast<unsigned char>(text[i])) && i - start < 6) {
            value = value * 10 + (text[i] - '0');
            i++;
        }
        if (i == start) return Version{};
        *parts[p] = value;
    }
    if (i != text.size()) return Version{};
    v.valid = true;
    return v;
}

// <0, 0, >0 like strcmp; an invalid version sorts before every valid one
inline int compare(const Version &a, const Version &b) {
    if (a.valid != b.valid) return a.valid ? 1 : -1;
    if (a.major != b.major) return a.major < b.major ? -1 : 1;
    if (a.minor != b.minor) return a.minor < b.minor ? -1 : 1;
    if (a.patch != b.patch) return a.patch < b.patch ? -1 : 1;
    return 0;
}

inline std::string toString(const Version &v) {
    return std::to_string(v.major) + "." + std::to_string(v.minor) + "." + std::to_string(v.patch);
}

// ---------------------------------------------------------------------------
// Releases (GitHub's /releases list, one monorepo for the whole suite)
// ---------------------------------------------------------------------------

struct Asset {
    std::string name;
    uint64_t size = 0;
    std::string url;                // browser_download_url
    std::string digest;             // "sha256:<64 hex>", from GitHub; empty when it gave none
};

struct Release {
    std::string tag;
    std::string title;              // "BPM Analyzer v0.1.0"
    std::string notes;              // Markdown
    bool draft = false;
    bool prerelease = false;
    std::vector<Asset> assets;
};

inline constexpr const char *kChecksumAsset = "SHA256SUMS";

struct Pick {
    bool found = false;
    Version version;
    std::string tag;
    Asset package;
    Asset sums;
};

// Where GitHub serves a release asset of `repo` ("owner/name"): exactly this
// URL, so a release cannot point its downloads anywhere else
inline std::string releaseAssetURL(const std::string &repo, const std::string &tag, const std::string &asset) {
    return "https://github.com/" + repo + "/releases/download/" + tag + "/" + asset;
}

// The newest published release of one component in `repo`: tags exactly
// `tagPrefix` + "X.Y.Z", no drafts or prereleases, with both the package
// asset and SHA256SUMS served from the release's own download URLs. Never
// "the latest release" of the repository: that is whichever component was
// released last.
inline Pick pickRelease(const std::vector<Release> &releases, const std::string &repo, const std::string &tagPrefix,
                        const std::string &assetName) {
    Pick best;
    for (const Release &r : releases) {
        if (r.draft || r.prerelease || r.tag.compare(0, tagPrefix.size(), tagPrefix) != 0) continue;
        const Version v = parseVersion(r.tag.substr(tagPrefix.size()));
        if (!v.valid || r.tag.size() > tagPrefix.size() + 20) continue;
        const Asset *package = nullptr, *sums = nullptr;
        for (const Asset &a : r.assets) {
            if (a.name == assetName && a.url == releaseAssetURL(repo, r.tag, a.name)) package = &a;
            if (a.name == kChecksumAsset && a.url == releaseAssetURL(repo, r.tag, a.name)) sums = &a;
        }
        if (!package || !sums) continue;
        if (best.found && compare(v, best.version) <= 0) continue;
        best.found = true;
        best.version = v;
        best.tag = r.tag;
        best.package = *package;
        best.sums = *sums;
    }
    return best;
}

// The component's tags from GitHub's matching-refs list ("refs/tags/<tag>"),
// newest version first, at most `count`: the releases to look at, however
// many other components were released since
inline std::vector<std::string> newestTags(const std::vector<std::string> &refs, const std::string &tagPrefix,
                                           size_t count) {
    std::vector<std::pair<Version, std::string>> tags;
    const std::string head = "refs/tags/" + tagPrefix;
    for (const std::string &ref : refs) {
        if (ref.compare(0, head.size(), head) != 0 || ref.size() > head.size() + 20) continue;
        const Version v = parseVersion(ref.substr(head.size()));
        if (v.valid) tags.emplace_back(v, ref.substr(10));
    }
    std::sort(tags.begin(), tags.end(), [](const auto &a, const auto &b) { return compare(a.first, b.first) > 0; });
    std::vector<std::string> out;
    for (size_t i = 0; i < tags.size() && i < count; i++) out.push_back(tags[i].second);
    return out;
}

// ---------------------------------------------------------------------------
// Checksums: SHA256SUMS in shasum's format, "<64 hex>  <name>" (or " *<name>")
// ---------------------------------------------------------------------------

// The lowercase hex SHA-256 listed for `assetName`, or "" when it is not
// listed exactly once
inline std::string findSha256(const std::string &sums, const std::string &assetName) {
    std::istringstream in(sums);
    std::string line, found;
    int matches = 0;
    while (std::getline(in, line)) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        if (line.size() < 66) continue;
        std::string hex = line.substr(0, 64);
        bool isHex = true;
        for (char &c : hex) {
            c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
            isHex &= std::isxdigit(static_cast<unsigned char>(c)) != 0;
        }
        if (!isHex || line[64] != ' ') continue;
        size_t at = 65;
        if (at < line.size() && (line[at] == ' ' || line[at] == '*')) at++;
        if (line.substr(at) != assetName) continue;
        found = hex;
        matches++;
    }
    return matches == 1 ? found : std::string();
}

// ---------------------------------------------------------------------------
// Where requests may go: HTTPS only, GitHub's API, its release download
// URLs and the hosts those redirect to. Not the rest of
// githubusercontent.com (raw., gist. serve anyone's files).
// ---------------------------------------------------------------------------

inline bool allowedDownloadHost(const std::string &scheme, const std::string &host) {
    if (scheme != "https") return false;
    std::string h = host;
    std::transform(h.begin(), h.end(), h.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return h == "github.com" || h == "api.github.com" || h == "objects.githubusercontent.com" ||
           h == "release-assets.githubusercontent.com";
}

// Downloads larger than this are refused (the BPM package is ~9 MB)
inline constexpr uint64_t kMaxDownloadBytes = 50ull * 1024 * 1024;

// ---------------------------------------------------------------------------
// The archive: only one component bundle under mac/, nothing else
// ---------------------------------------------------------------------------

struct ArchiveCheck {
    bool ok = false;
    std::string reason;             // why not, for the console
    size_t files = 0;
};

// From /usr/bin/zipinfo's default listing: every entry a plain file or a
// directory (no symlinks, nothing from another OS's attribute format),
// named mac/ or inside mac/<bundle>/, relative, without "..", backslashes
// or control characters. The bundle's executable must be there.
inline ArchiveCheck checkArchiveListing(const std::string &listing, const std::string &bundle,
                                        const std::string &executable) {
    ArchiveCheck out;
    const std::string root = "mac/", prefix = "mac/" + bundle + "/";
    const std::string exe = prefix + "Contents/MacOS/" + executable;
    bool haveExe = false;
    std::istringstream in(listing);
    std::string line;
    size_t entries = 0;
    auto fail = [&](const std::string &why) {
        out.ok = false;
        out.reason = why;
        return out;
    };
    while (std::getline(in, line)) {
        if (!line.empty() && line.back() == '\r') line.pop_back();
        if (line.compare(0, 8, "Archive:") == 0 || line.compare(0, 14, "Zip file size:") == 0) continue;
        // The trailer: "<n> files, <bytes> bytes uncompressed, ..." ("1 file, ")
        if (!line.empty() && std::isdigit(static_cast<unsigned char>(line[0])) &&
            (line.find(" files, ") != std::string::npos || line.find(" file, ") != std::string::npos)) {
            continue;
        }
        if (line.empty()) continue;
        // "drwxr-xr-x  3.0 unx  0 bx stor 26-Nov-03 23:39 mac/": the type and
        // permissions, then 7 fields, then the name (which may hold spaces)
        if (line.size() < 11 || line[10] != ' ') return fail("unexpected listing line: " + line);
        const char type = line[0];
        if (type != '-' && type != 'd') return fail("not a plain file or folder: " + line);
        for (int i = 1; i < 10; i++) {
            const char c = line[i];
            if (c != 'r' && c != 'w' && c != 'x' && c != '-' && c != 's' && c != 'S' && c != 't' && c != 'T') {
                return fail("unexpected permissions: " + line);
            }
        }
        // Fields after the permissions: version, OS, size, text/binary,
        // method, date, time; the name follows the time after one space
        size_t pos = 10;
        std::string fields[7];
        for (int field = 0; field < 7; field++) {
            while (pos < line.size() && line[pos] == ' ') pos++;
            const size_t start = pos;
            while (pos < line.size() && line[pos] != ' ') pos++;
            fields[field] = line.substr(start, pos - start);
        }
        if (pos >= line.size() || fields[6].empty()) return fail("unexpected listing line: " + line);
        if (fields[1] != "unx") return fail("entry not from a Unix zip (" + fields[1] + "): " + line);
        const std::string name = line.substr(pos + 1);
        if (name.empty() || name[0] == '/' || name.find('\\') != std::string::npos) return fail("bad entry name: " + name);
        for (unsigned char c : name) {
            if (c < 0x20 || c == 0x7f) return fail("control character in an entry name");
        }
        // No ".." component anywhere
        std::istringstream parts(name);
        std::string part;
        while (std::getline(parts, part, '/')) {
            if (part == "..") return fail("entry leaves the folder: " + name);
        }
        const bool isDir = type == 'd';
        if (isDir && name.back() != '/') return fail("folder without a trailing slash: " + name);
        if (!isDir && name.back() == '/') return fail("file with a trailing slash: " + name);
        if (name == root ? !isDir : name.compare(0, prefix.size(), prefix) != 0) {
            return fail("entry outside " + prefix + ": " + name);
        }
        if (!isDir && name == exe) haveExe = (line[3] == 'x');
        entries++;
        if (!isDir) out.files++;
    }
    if (entries == 0) return fail("empty archive");
    if (!haveExe) return fail("no executable at " + exe);
    out.ok = true;
    return out;
}

// ---------------------------------------------------------------------------
// The gate's state
// ---------------------------------------------------------------------------

enum class GateState {
    Available,          // the dependency's service resolves: nothing to show
    Missing,            // not installed
    TooOld,             // installed, older than the dependent needs
    RestartPending,     // a new enough bundle is on disk but not loaded yet
    Working,            // looking up, downloading, verifying, installing
    Failed,             // the last attempt failed (message kept)
    BusyElsewhere,      // another dependent holds the install lock
};

// `onDisk`: the version of the bundle in user-components (invalid when
// there is none)
inline GateState gateState(bool serviceResolves, const Version &onDisk, const Version &minVersion, bool working,
                           bool failed, bool lockedByOther) {
    if (working) return GateState::Working;
    if (serviceResolves) return GateState::Available;
    if (lockedByOther) return GateState::BusyElsewhere;
    if (failed) return GateState::Failed;
    if (!onDisk.valid) return GateState::Missing;
    if (compare(onDisk, minVersion) < 0) return GateState::TooOld;
    return GateState::RestartPending;
}

// ---------------------------------------------------------------------------
// What the gate says and offers. Subject-free: it sits under the settings
// that need the component.
// ---------------------------------------------------------------------------

struct GateNames {
    std::string displayName;        // "BPM Analyzer"
    std::string minVersion;         // the oldest version the dependent works with
    std::string onDisk;             // the installed version's text; empty when there is none
    std::string holder;             // BusyElsewhere: who installs
};

// Empty for the states whose text isn't fixed: Available (the note after an
// install, or nothing), Working (the step) and Failed (what went wrong)
inline std::string gateMessage(GateState state, const GateNames &n) {
    switch (state) {
        case GateState::Missing:
            return "Needs " + n.displayName + ", a free component from the same suite.";
        case GateState::TooOld:
            return n.displayName + " " + n.onDisk + " is installed; this needs " + n.minVersion + " or later.";
        case GateState::RestartPending:
            return n.displayName + " " + n.onDisk + " is installed. Restart foobar2000 to load it.";
        case GateState::BusyElsewhere:
            return n.displayName + " is being installed from " + n.holder + "...";
        case GateState::Available:
        case GateState::Working:
        case GateState::Failed:
            break;
    }
    return "";
}

enum class GateAction { None, Install, Restart, Cancel, OpenReleasesPage };

struct GateButton {
    GateAction action = GateAction::None;   // None: the button isn't shown
    std::string title;
};

struct GateButtons {
    GateButton primary, secondary;
    bool progress = false;          // a progress bar beside them
};

inline GateButtons gateButtons(GateState state, const std::string &displayName) {
    GateButtons b;
    switch (state) {
        case GateState::Missing:
            b.primary = {GateAction::Install, "Install " + displayName + "..."};
            break;
        case GateState::TooOld:
            b.primary = {GateAction::Install, "Update " + displayName + "..."};
            break;
        case GateState::RestartPending:
            b.primary = {GateAction::Restart, "Restart foobar2000"};
            break;
        case GateState::Failed:
            b.primary = {GateAction::Install, "Try Again"};
            b.secondary = {GateAction::OpenReleasesPage, "Open Releases Page"};
            break;
        case GateState::Working:
            b.secondary = {GateAction::Cancel, "Cancel"};
            b.progress = true;
            break;
        case GateState::BusyElsewhere:
        case GateState::Available:
            break;
    }
    return b;
}

// ---------------------------------------------------------------------------
// The resume note, kept in the configuration across the restart
// ---------------------------------------------------------------------------

struct ResumeNote {
    std::string component;          // "foo_jl_bpm"
    std::string pageGuid;           // the dependent's preferences page, "{...}"
    std::string dependent;          // who installed it ("Waveform Seekbar"): only it resumes
    std::string version;            // what was installed
    int64_t timestamp = 0;          // unix seconds when it was written
};

// A note older than this is dropped unread (the user restarted much later)
inline constexpr int64_t kResumeMaxAgeSeconds = 10 * 60;

inline std::string encodeResume(const ResumeNote &n) {
    return "v1|" + n.component + "|" + n.pageGuid + "|" + n.dependent + "|" + n.version + "|" +
           std::to_string(n.timestamp);
}

inline bool decodeResume(const std::string &text, ResumeNote &out) {
    std::vector<std::string> f;
    std::istringstream in(text);
    std::string part;
    while (std::getline(in, part, '|')) f.push_back(part);
    if (f.size() != 6 || f[0] != "v1" || f[1].empty()) return false;
    char *end = nullptr;
    const long long t = std::strtoll(f[5].c_str(), &end, 10);
    if (!end || *end != '\0' || f[5].empty()) return false;
    out.component = f[1];
    out.pageGuid = f[2];
    out.dependent = f[3];
    out.version = f[4];
    out.timestamp = t;
    return true;
}

// Whether a note read at `now` is still to be acted on
inline bool resumeIsFresh(const ResumeNote &n, int64_t now) {
    return n.timestamp <= now + 60 && now - n.timestamp <= kResumeMaxAgeSeconds;
}

// What the dependent does at launch with the note's text. Only the dependent
// that installed the component resumes: its page, its feature.
enum class Resume {
    Leave,              // none, unreadable, or another's: it stays where it is
    Drop,               // this one's, but too old: deleted, nothing else
    Act,                // this one's: deleted, then the page and the feature
};

inline Resume resumeFor(const std::string &text, const std::string &component, const std::string &dependent, int64_t now,
                        ResumeNote &out) {
    if (text.empty() || !decodeResume(text, out) || out.component != component || out.dependent != dependent) {
        return Resume::Leave;
    }
    return resumeIsFresh(out, now) ? Resume::Act : Resume::Drop;
}

// ---------------------------------------------------------------------------
// The catalogue: GitHub's release list, so a component released later shows
// up in every component already installed
// ---------------------------------------------------------------------------

struct SuiteItem {
    std::string component;          // "foo_jl_bpm": folder, bundle and executable name
    std::string displayName;
    std::string summary;            // one line; empty for a component this build does not know
    Version version;
    std::string tag;
    Asset package;
    std::string sha256;             // 64 lowercase hex
};

struct KnownComponent {
    const char *component;
    const char *displayName;
    const char *summary;
    const char *guide;              // its guide in docs/, also when it is still to be written
    const char *page;               // its page on the suite's website; "" when it has none
};

// Names, descriptions and guides only: whether a component is offered is up to the
// release list. A component missing here shows its release's title.
inline const std::vector<KnownComponent> &knownComponents() {
    static const std::vector<KnownComponent> known = {
        { "foo_jl_album_art", "Album Art", "Artwork panel with every cover type",
          "albumart.md", "albumart" },
        { "foo_jl_biography", "Biography", "Artist biography panel",
          "biography.md", "biography" },
        { "foo_jl_bpm", "BPM Analyzer", "Tempo and beat grid analysis, BPM tagging",
          "bpm.md", "bpm" },
        { "foo_jl_cloud_streamer", "Cloud Streamer", "Plays Mixcloud and SoundCloud links",
          "cloud_streamer.md", "" },
        { "foo_jl_effects_dsp", "Effects DSP", "Echo, reverb and other DSP effects",
          "effects_dsp.md", "effects_dsp" },
        { "foo_jl_intake", "Intake", "Files new music into the library",
          "intake.md", "" },
        { "foo_jl_levelmeter", "Level Meter", "Peak, RMS, loudness and VU meters",
          "levelmeter.md", "levelmeter" },
        { "foo_jl_playback_controls", "Playback Controls", "Transport, volume and track info",
          "playback_controls.md", "playback-controls" },
        { "foo_jl_plorg", "Playlist Organizer", "Playlists in a tree of folders",
          "plorg.md", "plorg" },
        { "foo_jl_queue_manager", "Queue Manager", "The playback queue as a panel",
          "queuemanager.md", "queuemanager" },
        { "foo_jl_remote", "LAN Remote", "Controls foobar2000 from a phone",
          "remote.md", "" },
        { "foo_jl_scrobble", "Last.fm Scrobbler", "Scrobbles to Last.fm, ListenBrainz and others",
          "scrobbler.md", "scrobble" },
        { "foo_jl_shell", "JL Shell", "Alternative main window (experimental)",
          "shell.md", "shell" },
        { "foo_jl_simplaylist", "SimPlaylist", "Playlist view with album grouping",
          "simplaylist.md", "simplaylist" },
        { "foo_jl_spectrogram", "Spectrogram", "Scrolling spectrogram",
          "spectrogram.md", "spectrogram" },
        { "foo_jl_spectrum", "Spectrum Analyzer", "Real-time spectrum",
          "spectrum.md", "spectrum" },
        { "foo_jl_tidal", "Tidal Integration", "Plays TIDAL tracks",
          "tidal.md", "tidal" },
        { "foo_jl_vectorscope", "Vectorscope", "Stereo image and correlation",
          "vectorscope.md", "vectorscope" },
        { "foo_jl_wave_seekbar", "Waveform Seekbar", "Seek in the track's waveform",
          "waveform.md", "waveform" },
    };
    return known;
}

// "foo_jl_bpm.fb2k-component" -> "foo_jl_bpm"; "" for any other asset. The
// name becomes a folder, so only [a-z0-9_] after foo_jl_.
inline std::string componentFromAsset(const std::string &asset) {
    const std::string head = "foo_jl_", tail = ".fb2k-component";
    if (asset.size() <= head.size() + tail.size() || asset.size() > 80) return "";
    if (asset.compare(0, head.size(), head) != 0) return "";
    if (asset.compare(asset.size() - tail.size(), tail.size(), tail) != 0) return "";
    const std::string id = asset.substr(0, asset.size() - tail.size());
    for (size_t i = head.size(); i < id.size(); i++) {
        const char c = id[i];
        if (!((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_')) return "";
    }
    return id;
}

// GitHub's asset digest, exactly "sha256:" and 64 hex characters, as
// lowercase hex; "" for anything else
inline std::string sha256FromDigest(const std::string &digest) {
    const std::string head = "sha256:";
    if (digest.size() != head.size() + 64 || digest.compare(0, head.size(), head) != 0) return "";
    std::string hex = digest.substr(head.size());
    for (char &c : hex) {
        if (!std::isxdigit(static_cast<unsigned char>(c))) return "";
        c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    }
    return hex;
}

// "bpm-v0.1.0" -> 0.1.0. Any prefix: Biography's and Waveform Seekbar's
// changed, and the asset names the component. The tag goes into the
// download URL, hence the plain characters.
inline Version versionFromTag(const std::string &tag) {
    if (tag.size() > 80) return Version{};
    for (char c : tag) {
        if (!std::isalnum(static_cast<unsigned char>(c)) && c != '-' && c != '_' && c != '.') return Version{};
    }
    const size_t at = tag.rfind("-v");
    return at == std::string::npos || at == 0 ? Version{} : parseVersion(tag.substr(at + 2));
}

// The newest published release of every component in the list, by display
// name. Skipped: drafts, prereleases, packages without a digest, and assets
// served from anywhere but the release's own download URL.
inline std::vector<SuiteItem> suiteItems(const std::vector<Release> &releases, const std::string &repo) {
    std::vector<SuiteItem> items;
    for (const Release &r : releases) {
        if (r.draft || r.prerelease) continue;
        const Version v = versionFromTag(r.tag);
        if (!v.valid) continue;
        for (const Asset &a : r.assets) {
            const std::string id = componentFromAsset(a.name);
            const std::string sha = sha256FromDigest(a.digest);
            if (id.empty() || sha.empty() || a.url != releaseAssetURL(repo, r.tag, a.name)) continue;
            auto it = std::find_if(items.begin(), items.end(), [&](const SuiteItem &i) { return i.component == id; });
            if (it != items.end() && compare(v, it->version) <= 0) continue;
            if (it == items.end()) it = items.insert(items.end(), SuiteItem{});
            it->component = id;
            it->version = v;
            it->tag = r.tag;
            it->package = a;
            it->sha256 = sha;
            // "Level Meter v0.1.1" -> "Level Meter"
            it->displayName = r.title.substr(0, r.title.rfind(" v"));
            it->summary.clear();
            for (const KnownComponent &k : knownComponents()) {
                if (id != k.component) continue;
                it->displayName = k.displayName;
                it->summary = k.summary;
            }
            if (it->displayName.empty()) it->displayName = id;
        }
    }
    auto lower = [](std::string s) {
        for (char &c : s) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
        return s;
    };
    std::sort(items.begin(), items.end(), [&](const SuiteItem &a, const SuiteItem &b) {
        return lower(a.displayName) < lower(b.displayName);
    });
    return items;
}

inline const KnownComponent *knownComponent(const std::string &id) {
    for (const KnownComponent &k : knownComponents()) {
        if (id == k.component) return &k;
    }
    return nullptr;
}

// The guide's file in docs/; by the component's own name when this build
// does not know it
inline std::string guideFile(const std::string &id) {
    if (const KnownComponent *k = knownComponent(id)) return k->guide;
    const std::string head = "foo_jl_";
    return componentFromAsset(id + ".fb2k-component").empty() ? "" : id.substr(head.size()) + ".md";
}

struct SuiteNotes {
    Version version;
    std::string markdown;
};

// What a component's releases say, newest first: those after `installed`,
// or the newest alone when nothing is installed or nothing is newer
inline std::vector<SuiteNotes> suiteNotes(const std::vector<Release> &releases, const std::string &component,
                                          const Version &installed) {
    std::vector<SuiteNotes> all;
    for (const Release &r : releases) {
        if (r.draft || r.prerelease) continue;
        const Version v = versionFromTag(r.tag);
        if (!v.valid) continue;
        for (const Asset &a : r.assets) {
            if (componentFromAsset(a.name) != component) continue;
            all.push_back({ v, r.notes });
            break;
        }
    }
    std::stable_sort(all.begin(), all.end(), [](const SuiteNotes &a, const SuiteNotes &b) {
        return compare(a.version, b.version) > 0;
    });
    size_t count = 0;
    while (installed.valid && count < all.size() && compare(all[count].version, installed) > 0) count++;
    all.resize(std::min(all.size(), std::max<size_t>(count, 1)));
    return all;
}

// ---------------------------------------------------------------------------
// A row's state
// ---------------------------------------------------------------------------

enum class SuiteState {
    Missing,            // not installed: offered
    UpdateAvailable,    // the release is newer than the bundle on disk: offered
    Installed,          // loaded, nothing newer
    RestartPending,     // put in place since foobar2000 started
    NotLoaded,          // was in place when foobar2000 started, yet it did not load it
    Elsewhere,          // loaded from somewhere other than user-components/<id>/: hands off
    Conflict,           // a second, flat copy in user-components: installing would load two
};

struct SuiteFacts {
    bool loaded = false;                // foobar2000 has the component
    bool onDisk = false;                // user-components/<id>/<id>.component exists
    Version diskVersion;                // its version; invalid when unreadable
    bool changedSinceLaunch = false;    // that folder changed since foobar2000 started
    bool flatCopy = false;              // user-components/<id>.component exists
};

inline SuiteState suiteState(const SuiteFacts &f, const Version &released) {
    if (f.flatCopy) return SuiteState::Conflict;
    if (!f.onDisk) return f.loaded ? SuiteState::Elsewhere : SuiteState::Missing;
    // Never a downgrade, and an unreadable version is not taken for an old one
    if (f.diskVersion.valid && compare(released, f.diskVersion) > 0) return SuiteState::UpdateAvailable;
    if (f.changedSinceLaunch) return SuiteState::RestartPending;
    return f.loaded ? SuiteState::Installed : SuiteState::NotLoaded;
}

// What a restart is for. Something other than the popover may have put the
// components in place, so it says which.
inline std::string suiteRestartNote(const std::vector<std::string> &names) {
    if (names.empty()) return "";
    if (names.size() == 1) return "Restart to load the new " + names[0];
    return "Restart to load " + std::to_string(names.size()) + " new components";
}
inline std::string suiteRestartReason(const std::vector<std::string> &names) {
    std::string all;
    for (const std::string &n : names) all += (all.empty() ? "" : ", ") + n;
    return all.empty() ? "" : "Installed since foobar2000 started: " + all;
}

inline bool suiteOffers(SuiteState s) {
    return s == SuiteState::Missing || s == SuiteState::UpdateAvailable;
}

// "foo_jl_bpm-<UUID>.component", a bundle an update set aside -> "foo_jl_bpm";
// "" for anything else
inline std::string componentFromSetAside(const std::string &name) {
    const std::string tail = ".component";
    const size_t uuid = 36;
    if (name.size() <= uuid + 1 + tail.size()) return "";
    if (name.compare(name.size() - tail.size(), tail.size(), tail) != 0) return "";
    const size_t dash = name.size() - tail.size() - uuid - 1;
    if (name[dash] != '-') return "";
    const std::string id = name.substr(0, dash);
    return componentFromAsset(id + ".fb2k-component");
}

// ---------------------------------------------------------------------------
// GitHub's answers. Not inline: they need the core's Json and Url. The Mac's
// installer reads them with Foundation.
// ---------------------------------------------------------------------------

// The release list, or one release. Entries of another shape are skipped;
// `draft` and `prerelease` count as true unless they are plainly false.
std::vector<Release> releasesFromJson(std::string_view json);
// The names in a matching-refs list
std::vector<std::string> refNamesFromJson(std::string_view json);
// The page of `repo` that lists the releases with this tag prefix
std::string releasesPageUrl(const std::string &repo, const std::string &tagPrefix);
// "8.6 MB"
std::string packageMegabytes(uint64_t bytes);

JL_COMPONENT_END
