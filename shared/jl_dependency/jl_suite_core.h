#pragma once

//
// jl_suite_core.h - the decisions behind the suite popover (JLSuitePopover):
// which components the suite's release list offers, and what each one's row
// says given what is installed.
//
// Plain C++17, no Foundation or SDK: unit tested standalone.
//

#include <algorithm>
#include <cctype>
#include <string>
#include <vector>

#include "jl_dependency_core.h"

#pragma GCC visibility push(hidden)

namespace jl_dep {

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

} // namespace jl_dep

#pragma GCC visibility pop
