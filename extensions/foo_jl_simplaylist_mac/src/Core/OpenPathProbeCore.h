//
//  OpenPathProbeCore.h
//  foo_simplaylist_mac
//
//  The SDK-free parts of the open-path probe, split out so unit tests can run
//  them: the event ring, the interlock's decision, the settled tests, the reference
//  shots' config overlay and art rects, the estimated trial's hold and pixel checks, the list-operations trial's settle,
//  hashes and console lines, the panels trial's settle and pixel counts, the styles trial's settle and anchor, the smoke
//  drag sample's counts and a track's link to a share, and the printf that builds a line's fields (formatted). Only
//  Integration/OpenPathProbe.mm includes this, and only in a probe build.
//

#pragma once

#include "simplaylist/PrefsControls.h"
#include "simplaylist/PrefsRules.h"
#include "CoreNames.h"
#include "ShellTrialCard.h"
#include "VolumeLocality.h"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <functional>
#include <map>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <thread>
#include <utility>
#include <vector>

namespace spl_probe {

// One event. seq is written last: it holds the ring index + 1 once the rest of
// the entry is complete, so until a slot is reused a flush never reads a
// half-written entry. See Ring for after that.
struct Entry {
    uint64_t t;
    std::atomic<uint32_t> seq;
    uint32_t thread;
    int32_t a;
    int32_t b;
    int32_t c;
    uint16_t ev;
    uint16_t reserved;
};
static_assert(sizeof(Entry) == 32, "one entry is 32 bytes");

// A copy handed out by Ring::drain.
struct Record {
    uint64_t t;
    uint32_t thread;
    uint16_t ev;
    int32_t a;
    int32_t b;
    int32_t c;
};

// Many writers, one reader. write() takes no lock and allocates nothing. All
// memory is touched in allocate(), so write() doesn't take a page fault either.
// A writer never waits for the reader: past the capacity it overwrites the oldest
// entries, and drain() counts them in dropped().
//
// Reusing a slot isn't synchronized. A writer there leaves the old seq in place until
// it's done, so a reader can accept an entry half overwritten, and a stalled writer can
// overlap the next one in its slot, sometimes with nothing dropped. All of that takes a
// slot written twice, so until wrapped() no entry can be torn, and after it the flush
// says so and the report flags the launch. The largest launch on record wrote under
// 3,000 lines into 65,536 slots, so write() keeps the cost it has.
class Ring {
public:
    Ring() = default;
    ~Ring() { delete[] m_entries; }
    Ring(const Ring &) = delete;
    Ring &operator=(const Ring &) = delete;

    // capacity must be a power of two.
    void allocate(uint64_t capacity) {
        m_entries = new Entry[capacity]();
        m_capacity = capacity;
        m_mask = capacity - 1;
    }

    void write(uint16_t ev, uint64_t t, uint32_t thread, int32_t a, int32_t b, int32_t c) noexcept {
        const uint64_t index = m_head.fetch_add(1, std::memory_order_relaxed);
        Entry &entry = m_entries[index & m_mask];
        entry.t = t;
        entry.thread = thread;
        entry.a = a;
        entry.b = b;
        entry.c = c;
        entry.ev = ev;
        entry.seq.store(static_cast<uint32_t>(index + 1), std::memory_order_release);
    }

    // Hands every complete entry to fn, oldest first. Stops at an entry still being
    // written; the next drain picks it up. Returns how many it handed out.
    template <typename Fn>
    uint64_t drain(Fn &&fn) {
        const uint64_t end = m_head.load(std::memory_order_acquire);
        uint64_t handed = 0;
        while (m_read < end) {
            if (end - m_read > m_capacity) {
                const uint64_t oldest = end - m_capacity;
                m_dropped += oldest - m_read;
                m_read = oldest;
            }
            const Entry &entry = m_entries[m_read & m_mask];
            const uint32_t expected = static_cast<uint32_t>(m_read + 1);
            const uint32_t before = entry.seq.load(std::memory_order_acquire);
            if (before != expected) {
                // Newer: overwritten already. Older: its writer isn't done yet.
                if (static_cast<int32_t>(before - expected) > 0) {
                    m_dropped++;
                    m_read++;
                    continue;
                }
                break;
            }
            const Record record{entry.t, entry.thread, entry.ev, entry.a, entry.b, entry.c};
            std::atomic_thread_fence(std::memory_order_acquire);
            if (entry.seq.load(std::memory_order_relaxed) != expected) {
                m_dropped++;
                m_read++;
                continue;
            }
            fn(record);
            m_read++;
            handed++;
        }
        return handed;
    }

    uint64_t dropped() const { return m_dropped; }

    // Whether any slot has been written twice.
    bool wrapped() const { return m_head.load(std::memory_order_acquire) > m_capacity; }

private:
    Entry *m_entries = nullptr;
    uint64_t m_capacity = 0;
    uint64_t m_mask = 0;
    std::atomic<uint64_t> m_head{0};
    uint64_t m_read = 0;
    uint64_t m_dropped = 0;
};

// printf into a string as long as the text takes: vsnprintf measures it, then writes it whole. A line's fields are built
// with this, and none is ever cut short. Until Y10's fix it wrote into 64 bytes, and every field past 63 characters was
// cut: a styles step's Grid art window lost most of grid_wanted_bytes' digits, and its width and open fields their anchor.
// Empty for a format that vsnprintf refuses.
inline std::string formatted(const char *format, ...) __attribute__((format(printf, 1, 2)));
inline std::string formatted(const char *format, ...) {
    va_list args;
    va_start(args, format);
    va_list measure;
    va_copy(measure, args);
    const int length = vsnprintf(nullptr, 0, format, measure);
    va_end(measure);
    std::string text;
    if (length > 0) {
        text.resize((size_t)length);
        vsnprintf(text.data(), (size_t)length + 1, format, args);  // the + 1 is the NUL every std::string keeps
    }
    va_end(args);
    return text;
}

// A GUID as the host's index.txt and the driver's plans write it: 8-4-4-4-12 hex digits.
inline bool isGuidText(const std::string &text) {
    if (text.size() != 36) return false;
    for (size_t i = 0; i < text.size(); i++) {
        const char c = text[i];
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (c != '-') return false;
        } else if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) {
            return false;
        }
    }
    return true;
}

inline bool pathIsUnder(const std::string &path, const std::string &root) {
    if (path.empty() || root.empty()) return false;
    if (path == root) return true;
    return path.size() > root.size() &&
           path.compare(0, root.size(), root) == 0 &&
           path[root.size()] == '/';
}

// The native path of what core_api::get_profile_path() returned. Empty for
// anything but an absolute file:// path, which the interlock treats as a refusal.
inline std::string nativeProfilePath(const std::string &profilePath) {
    static const std::string kScheme = "file://";
    if (profilePath.compare(0, kScheme.size(), kScheme) != 0) return "";
    std::string native = profilePath.substr(kScheme.size());
    if (native.empty() || native[0] != '/') return "";
    return native;
}

// The decision: nullptr to go ahead, otherwise why not. All four paths are absolute
// and canonical, with symlinks resolved. An empty one couldn't be resolved, which
// refuses. dailyProfile is where the profile of the real user's home would be.
inline const char *interlockRefusal(const std::string &sandbox, const std::string &profile,
                                    const std::string &home, const std::string &dailyProfile) {
    if (sandbox.empty() || sandbox[0] != '/' || sandbox == "/") {
        return "the plan's sandbox path is missing or unusable";
    }
    if (dailyProfile.empty()) return "the real user's home directory is unknown";
    if (pathIsUnder(dailyProfile, sandbox) || pathIsUnder(sandbox, dailyProfile)) {
        return "the plan's sandbox path overlaps the daily profile";
    }
    if (!pathIsUnder(profile, sandbox)) return "the profile path is outside the sandbox";
    if (!pathIsUnder(home, sandbox)) return "the home directory is outside the sandbox";
    return nullptr;
}

// What a timing trial waits for, read from the state the probe keeps (D21). Counts are since
// the trial began. A timeout never settles a trial: it ends it, marked timed out.
struct TrialProgress {
    uint64_t rebuilds = 0;         // rebuilds begun
    uint64_t completions = 0;      // groups_complete signals
    bool detectionOpen = false;    // the latest rebuild hasn't signalled completion yet
    uint64_t artPending = 0;       // keys in view with no answer yet, whoever asked
    bool artRedrawPending = false; // an answer has come that the panel hasn't drawn yet
    uint64_t draws = 0;            // draws of the panel since the latest rebuild began
    uint64_t sinceLastDrawNs = 0;
    // A job of the panel's is still out. From S20 a flush can start one with no rebuild: an edit's span off
    // main, or a window's correction started again, so detectionOpen alone no longer says.
    bool panelWorkOut = false;
    // A cold trial's own.
    bool firstRebuildFinished = false;  // the panel's first rebuild has ended
    bool hostSwitched = false;          // the host has switched away from what it rebuilt on
    uint64_t totalDraws = 0;            // draws of the panel since the process started
};

// How long the panel has to stay undrawn. An answer doesn't reset this, as its draw is still to come: the
// quiet can be long over by then, so the redraw it asks for is waited for on its own (artRedrawPending).
constexpr uint64_t kSettledQuietNs = 300000000ULL;

inline bool isSettled(const TrialProgress &p) {
    return p.rebuilds > 0 && p.completions > 0 && !p.detectionOpen && !p.panelWorkOut && p.artPending == 0 &&
           !p.artRedrawPending && p.draws > 0 && p.sinceLastDrawNs >= kSettledQuietNs;
}

// A flick trial has no rebuild or completion to wait for: it has scrolled, so it's over when what's in
// view now has its answers and the panel has drawn them. Overscan isn't waited for.
inline bool isFlickSettled(uint64_t artPending, bool artRedrawPending, uint64_t sinceLastDrawNs) {
    return artPending == 0 && !artRedrawPending && sinceLastDrawNs >= kSettledQuietNs;
}

// --- The return trial (docs/OPEN_PATH_PROBE.md, "Art after a return"). ---

// How far it goes, in screens. R is far enough that nothing near where it starts has asked for R's covers:
// a plan reaches a screen each way. S is more than two screens on from R, so that S's plan doesn't want them.
constexpr double kReturnScreensToR = 6;
constexpr double kReturnScreensToS = 4;

struct ReturnPlaces {
    double r = 0;
    double s = 0;
    bool fits = false;
};

// Down the list if that fits, otherwise up it. On whole points, so that the way back lands exactly.
inline ReturnPlaces returnPlaces(double startY, double screen, double contentHeight) {
    ReturnPlaces places;
    if (!(screen > 0)) return places;
    const double last = contentHeight - screen;
    const double down = std::round(startY + kReturnScreensToR * screen);
    const double up = std::round(startY - kReturnScreensToR * screen);
    if (down + kReturnScreensToS * screen <= last) {
        places = ReturnPlaces{down, down + kReturnScreensToS * screen, true};
    } else if (up - kReturnScreensToS * screen >= 0) {
        places = ReturnPlaces{up, up - kReturnScreensToS * screen, true};
    }
    return places;
}

// Away from R: S has been drawn, which is what withdraws R's plan, and all that's out has come back, which R's
// started loads are part of. Then what's in view at S has been drawn too, so nothing is on its way at the turn.
inline bool isReturnAwayDone(uint64_t drawsSinceLeaving, uint64_t loadsOut, uint64_t artPending, bool artRedrawPending,
                             uint64_t sinceLastDrawNs) {
    return drawsSinceLeaving > 0 && loadsOut == 0 && isFlickSettled(artPending, artRedrawPending, sinceLastDrawNs);
}

// How long a return gets to bring a draw. Far longer than a display pass, as no draw is what this trial is about.
constexpr uint64_t kReturnQuietNs = 1000000000ULL;

// Back at R. The last draw may be long ago, and none may ever come, so the quiet runs from the scroll as well.
inline bool isReturnSettled(uint64_t sinceBackNs, uint64_t artPending, bool artRedrawPending, uint64_t sinceLastDrawNs) {
    return sinceBackNs >= kReturnQuietNs && isFlickSettled(artPending, artRedrawPending, sinceLastDrawNs);
}

// What memory has for a cover.
enum class ReturnArt {
    Nothing,  // no answer: it was withdrawn, or nothing has asked
    Cover,    // an image, at this size or another
    NoArt,    // known to have none, or a place no plan asks about
};

// What an art rect in view comes to at the end. A draw of the placeholder and a draw of "no art" look the
// same, so a cover with none is exempt whatever was drawn last, as in Visible art.
enum class ReturnRect {
    Cover,       // last painted with a cover
    NoArt,       // exempt
    Stale,       // there's a cover to show, and the layer has something else
    Unanswered,  // nothing's there to show, and nothing has asked
};

// painted: a draw put an answer over all of what's in view of it. paintedCover: that answer was a cover.
inline ReturnRect returnRectVerdict(bool painted, bool paintedCover, ReturnArt art) {
    if (painted && paintedCover) return ReturnRect::Cover;
    if (art == ReturnArt::Cover) return ReturnRect::Stale;
    if (painted || art == ReturnArt::NoArt) return ReturnRect::NoArt;
    return ReturnRect::Unanswered;
}

// What a panel's covers show on screen, for Visible art (draw_r4). A draw paints only what it's asked to,
// and a scroll or a cover's arrival asks for less than the view, so what a cover's rect shows is what the
// draws so far add up to. Along the view's y, which a scroll doesn't move: a part counts once a draw has
// gone all the way across what's in view of it.
struct ArtRectShown {
    double top = 0;      // the part drawn with its answer, a cover or word that there's none. Empty: none of it
    double bottom = 0;
    bool image = false;  // the latest answer drawn in it is a cover
};

// A rect's edges and a draw's are each on whole device pixels of the view, and need not be the same ones.
// Nothing under a point is worth calling a gap.
constexpr double kArtShownSlop = 1.0;

// A draw put an answer over this part of the rect. A part that isn't next to what's there starts again,
// which only ever waits for more.
inline void artRectAnswered(ArtRectShown &shown, double top, double bottom, bool image) {
    if (!(bottom > top)) return;
    const bool joins = shown.bottom > shown.top && top <= shown.bottom + kArtShownSlop && bottom >= shown.top - kArtShownSlop;
    shown.top = joins ? std::min(shown.top, top) : top;
    shown.bottom = joins ? std::max(shown.bottom, bottom) : bottom;
    shown.image = image;
}

// A draw put the placeholder over this part. Across the middle, the longer side stays.
inline void artRectLoading(ArtRectShown &shown, double top, double bottom) {
    if (!(bottom > top) || !(shown.bottom > shown.top) || bottom <= shown.top || top >= shown.bottom) return;
    const double above = top - shown.top;
    const double below = shown.bottom - bottom;
    if (above <= 0 && below <= 0) {
        shown = ArtRectShown{};
    } else if (above >= below) {
        shown.bottom = top;
    } else {
        shown.top = bottom;
    }
}

// Whether what's in view of the rect, from top to bottom, shows its answer.
inline bool artRectIsShown(const ArtRectShown &shown, double top, double bottom) {
    return shown.bottom > shown.top && shown.top <= top + kArtShownSlop && shown.bottom >= bottom - kArtShownSlop;
}

// What a smoke launch's drag sample set out to read, and what it read.
struct DragSampleCounts {
    size_t read = 0;              // tracks it got to before its deadline
    size_t planned = 0;           // tracks on its list, the first of each volume first
    size_t limit = 0;             // the longest that list gets
    size_t volumes = 0;           // the volumes seen, on the way through the playlists, a link to a share counting as one
    size_t longPlaylists = 0;     // playlists with more items than that way looks at
    size_t itemsPerPlaylist = 0;  // which is this many
};

// How many volumes had their first track read. A stale mount name belongs to a volume, so that's what a sample
// can say about one: the others' tracks weren't compared. Nor was a track read with no answer from the resolver,
// and smoke-check takes that from the sample's text against resolver line.
inline size_t dragSampleVolumesRead(const DragSampleCounts &counts) {
    return std::min(counts.read, std::min(counts.volumes, counts.limit));
}

// What the sample left out, in words, or nothing if it left nothing out.
inline std::string dragSampleCut(const DragSampleCounts &counts) {
    std::string words;
    const auto add = [&words](const std::string &part) { words += (words.empty() ? "" : "; ") + part; };
    if (counts.read < counts.planned) {
        add("stopped at its deadline, " + std::to_string(counts.planned - counts.read) + " tracks not read");
    }
    if (counts.volumes > counts.limit) {
        add(std::to_string(counts.volumes - counts.limit) + " volumes past its " + std::to_string(counts.limit) + " tracks");
    }
    if (counts.longPlaylists > 0) {
        add(std::to_string(counts.longPlaylists) + " playlists looked at only to item " + std::to_string(counts.itemsPerPlaylist));
    }
    return words;
}

// One folder on a track's path as lstat has it, not following it, and a symlink's text as readlink has it: what
// shareLinkOnPath asks of each folder from the root down.
struct PathFolder {
    enum class Kind { folder, link, other };
    Kind kind = Kind::other;
    std::string target;  // a link's text
};

// A track's way to a share through a symlink: the link's own path and what it names, without slashes at its end.
struct ShareLink {
    std::string link;
    std::string target;
};

// The first symlink among the folders on a track's POSIX path, where what it names is off the local volumes by its
// text (simplaylist::isOnLocalVolume): a link to a share's mount, mounted or gone, which is how the sandbox base's and the
// daily profile's file:// music paths reach the share (D293). Nothing for a path with no symlink among its folders, or
// whose first one names a local place, or a place by a relative path. A folder that isn't on a local volume by its text,
// before any symlink, ends the walk with nothing, so look is asked only about folders on a local volume and never about
// anything past a link: a share that has stopped answering can't hold this up, and it can run on main. The file itself
// isn't looked at.
template <class Look>
std::optional<ShareLink> shareLinkOnPath(std::string_view path, const std::vector<simplaylist::MountedVolume> &volumes,
                                         Look &&look) {
    if (path.empty() || path[0] != '/') return std::nullopt;
    for (size_t slash = path.find('/', 1); slash != std::string_view::npos; slash = path.find('/', slash + 1)) {
        const std::string folder(path.substr(0, slash));
        if (!simplaylist::isOnLocalVolume(folder, volumes)) return std::nullopt;
        const PathFolder seen = look(folder);
        if (seen.kind == PathFolder::Kind::folder) continue;
        if (seen.kind != PathFolder::Kind::link) return std::nullopt;
        std::string target = seen.target;
        while (target.size() > 1 && target.back() == '/') target.pop_back();
        if (target.empty() || target[0] != '/' || simplaylist::isOnLocalVolume(target, volumes)) return std::nullopt;
        return ShareLink{folder, target};
    }
    return std::nullopt;
}

// Whether a plan ending on this kind of trial waits for every art load to come back before it quits, and
// then stops its rechecks and waits for the running one.
// These kinds wait for art, but only for keys in view, so overscan can still be out when they end.
// The others have never waited for art, and that stays: a smoke launch quitting with loads running is
// how the crash at quit was found, and smoke-check and quit-check are what read crash reports.
inline bool planEndWaitsForLoads(const std::string &lastTrialKind) {
    return lastTrialKind == "cold" || lastTrialKind == "switch" || lastTrialKind == "flick" || lastTrialKind == "return" ||
           lastTrialKind == "shots" || lastTrialKind == "shadow" || lastTrialKind == "estimated" || lastTrialKind == "edits" ||
           lastTrialKind == "builder" || lastTrialKind == "knob" || lastTrialKind == "listops" || lastTrialKind == "panels" ||
           lastTrialKind == "styles" || lastTrialKind == "router" || lastTrialKind == "roles" || lastTrialKind == "browser" ||
           lastTrialKind == "browsing_hidden" || lastTrialKind == "shell_trial" || lastTrialKind == "status" ||
           lastTrialKind == "decorated" || lastTrialKind == "fields";
}

// --- The edits trial (docs/OPEN_PATH_PROBE.md, "Edits on a large list"). ---

// What a step waits for after its edit: the flush that took it, nothing it set off still out (a rebuild if
// it opened the list again, a job, a lookup of changed tracks), a draw since the edit that has stood for the
// usual quiet, and nothing in view waiting for art. State and the flush as the signal, as settled is. The
// step's own timeout goes on regardless, and says so.
struct EditStepProgress {
    uint64_t flushes = 0;          // item or metadb marks since the edit
    bool detectionOpen = false;    // a rebuild that began hasn't signalled
    bool panelWorkOut = false;     // a job or a lookup of the panel's is out
    uint64_t draws = 0;            // since the edit
    uint64_t sinceLastDrawNs = 0;
    uint64_t artPending = 0;
    bool artRedrawPending = false;
};

inline bool isEditStepSettled(const EditStepProgress &p) {
    return p.flushes > 0 && !p.detectionOpen && !p.panelWorkOut && p.draws > 0 && p.sinceLastDrawNs >= kSettledQuietNs &&
           p.artPending == 0 && !p.artRedrawPending;
}

// After the full replace's put back (X1): the focus set again and the view sent back to where the replace found it, then
// nothing of the panel's still out, a draw since the scroll if it moved the view, and the usual quiet. A scroll to where
// the view already is draws nothing, so then there's no draw to wait for, and the quiet is since the last draw of all.
struct PutBackProgress {
    bool detectionOpen = false;
    bool panelWorkOut = false;
    bool drawWanted = false;       // the scroll moved the view
    uint64_t draws = 0;            // since the scroll
    uint64_t sinceLastDrawNs = 0;  // since the last draw of all
    uint64_t artPending = 0;
    bool artRedrawPending = false;
};

inline bool isPutBackSettled(const PutBackProgress &p) {
    return !p.detectionOpen && !p.panelWorkOut && (!p.drawWanted || p.draws > 0) && p.sinceLastDrawNs >= kSettledQuietNs &&
           p.artPending == 0 && !p.artRedrawPending;
}

// An in-flight trial's hops to main, one per query. The first to find its query still out quits in it. One that finds
// it back leaves its number: a try where no hop finds one out, as main was busy for all of the read, quits in the last
// of them at the trial's timeout, and its events then read as no overlap, that query's query_returned before
// quit_requested. 0 is no hop at all, so nothing to quit in.
struct InflightHops {
    int32_t lastBack = 0;

    bool stillOut(int32_t query, int32_t lastQueryBack) {
        if (lastQueryBack < query) return true;
        lastBack = query;
        return false;
    }
};

// --- The estimated trial (docs/OPEN_PATH_PROBE.md, "Estimated groups, held"). ---

// Keeps a detection worker from its first query while the trial is armed, so a window stays committed and no correction
// lands. A probe build's alone: normal builds have no hold. stop reads the shutdown gate's flag as well as the job's
// cancel, so a held worker lets a quit go, at most a poll later. A worker that comes when it isn't armed doesn't wait.
class DetectionHold {
public:
    enum class End { NotHeld, Released, Stopped };

    void arm() { m_armed.store(true, std::memory_order_release); }
    void release() { m_armed.store(false, std::memory_order_release); }
    bool isArmed() const { return m_armed.load(std::memory_order_acquire); }
    bool workerIsHeld() const { return m_held.load(std::memory_order_acquire); }

    template <typename Stop>
    End wait(const Stop &stop, std::chrono::milliseconds poll = std::chrono::milliseconds(2)) {
        if (!m_armed.load(std::memory_order_acquire)) return End::NotHeld;
        m_held.store(true, std::memory_order_release);
        End end = End::Released;
        while (m_armed.load(std::memory_order_acquire)) {
            if (stop()) {
                end = End::Stopped;
                break;
            }
            std::this_thread::sleep_for(poll);
        }
        m_held.store(false, std::memory_order_release);
        return end;
    }

private:
    std::atomic<bool> m_armed{false};
    std::atomic<bool> m_held{false};
};

// What a step of the trial waits for, after it has moved the list or changed a setting: a draw since then that has stood
// for a moment, with no art still to come in view and the provider's answers in. A timeout goes on regardless, and says
// so, as a cover late to a real group's rect isn't what these checks are about.
struct EstimatedStepProgress {
    uint64_t draws = 0;             // since the step
    uint64_t sinceLastDrawNs = 0;
    uint64_t artPending = 0;        // keys in view with no answer yet, and one more for a stale plan
    bool artRedrawPending = false;  // an answer that hasn't reached its draw
    bool decorationsPending = false;
};

constexpr uint64_t kEstimatedQuietNs = 150ull * 1000 * 1000;
// Two positions of a track on screen are the same one within this: only arithmetic in doubles can part them.
constexpr double kAnchorHeldPt = 0.01;

inline bool isEstimatedStepSettled(const EstimatedStepProgress &p) {
    return p.draws > 0 && p.sinceLastDrawNs >= kEstimatedQuietNs && p.artPending == 0 && !p.artRedrawPending &&
           !p.decorationsPending;
}

// The file a launch with sample_load_view in its plan gets, next to its plan.
constexpr const char *kSampleFile = "sample-load-view.txt";

// What that launch runs, as loadView starts: this process by its pid, for 2 s at 1 ms, keeping the symbols
// in case it quits first. Never by name and never with -wait, as that's how it would find the daily instance.
inline std::vector<std::string> sampleCommand(int pid, const std::string &outDir) {
    return {"sample", std::to_string(pid), "2", "1", "-mayDie", "-file", outDir + "/" + kSampleFile};
}

// A cold trial can end two ways. The host's own switch away is the explicit signal for one: what
// the first rebuild had left to do never reaches the panel, so detection and art aren't waited
// for. It takes a draw as well, which the next one gives if the switch came before any: the probe
// only reaches the panel from its first draw. Otherwise the whole of isSettled, not just the
// completion signal, because a fast row has its signal before the host has got round to switching,
// and quiet is what lets the switch show up (D46).
inline bool isColdSettled(const TrialProgress &p) {
    if (!p.firstRebuildFinished) return false;
    if (p.hostSwitched) return p.totalDraws > 0;
    return isSettled(p);
}

// --- The reference shots (docs/OPEN_PATH_PROBE.md, "Reference shots"). ---

// What a step of a shot waits for after it has changed the playlist or the settings. Counts are
// since that change, and the panel's real ones are detached by then, so all of these are the shot
// panel's. Nothing draws by itself in a window that's never shown, so unlike isSettled this has no
// draw in it: art comes after, because only a render asks for art.
struct ShotLayoutProgress {
    uint64_t rebuilds = 0;         // rebuilds begun
    uint64_t completions = 0;      // groups_complete signals
    bool detectionOpen = false;    // the latest rebuild hasn't signalled completion yet
    uint64_t settingsApplied = 0;  // settings_applied signals
};

// A settings change that needs no detection begins no rebuild, and when the panel says it has
// applied it, that's all there is. One that does begin one has the rebuild's completion to wait for.
inline bool isShotLayoutSettled(const ShotLayoutProgress &p) {
    if (p.rebuilds == 0) return p.settingsApplied > 0;
    return p.completions > 0 && !p.detectionOpen;
}

// Whether a shot's art is in, read after a render. A group with art still loading draws the
// placeholder and counts as loading. One whose load has ended with no image counts as neither:
// that is an answer, and the shot's no_image says how many, for a capture or a comparison to judge.
struct ShotArtProgress {
    uint64_t renders = 0;   // renders since the layout settled
    uint64_t loading = 0;   // in the latest render, groups waiting for art
    uint64_t pending = 0;   // keys in view with no answer yet, and one more each for a stale plan and a size still holding
};

inline bool isShotArtSettled(const ShotArtProgress &p) {
    return p.renders > 0 && p.loading == 0 && p.pending == 0;
}

// An art rect in a shot's pixels, for PixelDiff's --mask: origin at the top left, grown to whole
// pixels so that an edge's antialiasing stays inside, and cut to the image. The input is in points,
// in a root view of height rootHeight with its origin at the bottom left. Empty if nothing is left.
struct PixelRect {
    int x = 0;
    int y = 0;
    int w = 0;
    int h = 0;
};

inline PixelRect shotPixelRect(double x, double y, double w, double h, double rootHeight, double scale,
                               int imageWidth, int imageHeight) {
    PixelRect out;
    if (!(w > 0) || !(h > 0) || !(scale > 0)) return out;
    const double top = (rootHeight - (y + h)) * scale;
    const int left = std::max(0, (int)std::floor(x * scale));
    const int upper = std::max(0, (int)std::floor(top));
    const int right = std::min(imageWidth, (int)std::ceil((x + w) * scale));
    const int lower = std::min(imageHeight, (int)std::ceil(top + h * scale));
    if (right <= left || lower <= upper) return out;
    out.x = left;
    out.y = upper;
    out.w = right - left;
    out.h = lower - upper;
    return out;
}

// A rect in points as the pixels wholly inside it, in an image of a flipped view's rect from (originX, originY), which has
// its first row at the top. Inward, so the edge of what's next to it is left out, and cut to the image. Empty if nothing
// is left.
inline PixelRect viewPixelsInside(double x, double y, double w, double h, double originX, double originY, double scale,
                                  int imageWidth, int imageHeight) {
    PixelRect out;
    if (!(w > 0) || !(h > 0) || !(scale > 0)) return out;
    const int left = std::max(0, (int)std::ceil((x - originX) * scale));
    const int upper = std::max(0, (int)std::ceil((y - originY) * scale));
    const int right = std::min(imageWidth, (int)std::floor((x + w - originX) * scale));
    const int lower = std::min(imageHeight, (int)std::floor((y + h - originY) * scale));
    if (right <= left || lower <= upper) return out;
    out.x = left;
    out.y = upper;
    out.w = right - left;
    out.h = lower - upper;
    return out;
}

// Whether every pixel of a rect of an image is the same, which is what a blank band is: nothing but the view's background
// has been drawn there. So is an empty rect: a caller that needs pixels looks at that first.
inline bool pixelsAreOneColour(const unsigned char *data, size_t rowBytes, size_t pixelBytes, const PixelRect &rect) {
    if (rect.w <= 0 || rect.h <= 0) return true;
    const unsigned char *first = data + (size_t)rect.y * rowBytes + (size_t)rect.x * pixelBytes;
    for (int y = 0; y < rect.h; y++) {
        const unsigned char *row = first + (size_t)y * rowBytes;
        for (int x = 0; x < rect.w; x++) {
            if (memcmp(row + (size_t)x * pixelBytes, first, pixelBytes) != 0) return false;
        }
    }
    return true;
}

// --- The panels trial (docs/OPEN_PATH_PROBE.md, "Panels"). ---

// What a step of it waits for, in this order: every panel has applied the step's settings (a settings step: one
// settings_applied each), then every visible panel has an answer in memory for each cover in view and none waiting to be
// drawn, then kPanelsQuietNs with no draw anywhere, counted from when those two came to hold. kPanelsStepCapNs ends a
// step that doesn't settle, and the step says so.
constexpr uint64_t kPanelsQuietNs = 1000000000ULL;
constexpr uint64_t kPanelsStepCapNs = 30ULL * 1000000000ULL;

struct PanelsStepProgress {
    bool settingsStep = false;
    uint64_t settingsApplied = 0;   // settings_applied marks since the step began
    uint64_t panels = 0;            // the panels the settings went to: a mark each
    uint64_t unanswered = 0;        // covers in view of the visible panels with no answer in memory
    bool artRedrawPending = false;  // an answer has come that a visible panel hasn't drawn yet
    // W2's bound steps ("Bound panels"), which edit, select and queue: a host note still waiting for its flush, and a
    // panel's work out (a job, an edit's span, a lookup). The four steps before them leave both false.
    bool changesPending = false;
    bool workPending = false;
};

inline bool isPanelsStepReady(const PanelsStepProgress &p) {
    return (!p.settingsStep || p.settingsApplied >= p.panels) && p.unanswered == 0 && !p.artRedrawPending &&
           !p.changesPending && !p.workPending;
}

// readyForNs: how long isPanelsStepReady has held, with no break.
inline bool isPanelsStepSettled(bool ready, uint64_t readyForNs, uint64_t sinceLastDrawNs) {
    return ready && readyForNs >= kPanelsQuietNs && sinceLastDrawNs >= kPanelsQuietNs;
}

// The panels trial's role steps (W14, K4, "Role panels"): a step that pinned the mode and called browsingChanged waits for
// the router's event for it, then for every role panel to show what that mode gives: in mode 1 its role's playlist, with
// our lock on the Browser; in mode 0 none, and no lock of ours. Only then do the panel quiet's rules start
// (isPanelsStepReady and isPanelsStepSettled, as for any step). A layout with no role panel is never ready.
struct RoleStepProgress {
    bool eventCame = false;   // the router's "browsing changed" since the step began
    bool wantOn = false;      // the mode the step pinned is 1
    uint64_t rolePanels = 0;  // panels with jl_bind=role:...
    uint64_t showing = 0;     // of those, the ones with a playlist on screen
    bool lockOn = false;      // our lock is on a playlist
};

inline bool isRoleStepReady(const RoleStepProgress &p) {
    if (!p.eventCame || p.rolePanels == 0) return false;
    if (p.wantOn) return p.showing == p.rolePanels && p.lockOn;
    return p.showing == 0 && !p.lockOn;
}

// What a panel's jl_bind text looks like, with no GUID in it, for the panels trial's bind_form (W2): "-" with none,
// "braces" for guid:{8-4-4-4-12} as the bound layouts write it, "bare" for guid:8-4-4-4-12, which is that with the braces
// taken off on the way, "guid" for any other guid: text, "role" for role:..., "active", and "other". guid:, role: and
// active compare in any ASCII case, as PanelHostParams.h's parse takes them. This answers whether the host keeps the
// braces of a layout line's value: the panel's own bind= says only guid or unknown.
inline bool startsWithAsciiCaseless(const std::string &text, const char *prefix) {
    const size_t size = strlen(prefix);
    if (text.size() < size) return false;
    for (size_t i = 0; i < size; i++) {
        const char a = (text[i] >= 'A' && text[i] <= 'Z') ? (char)(text[i] - 'A' + 'a') : text[i];
        if (a != prefix[i]) return false;
    }
    return true;
}

// The GUID inside a guid: bind, with its braces or bare, or empty for anything else.
inline std::string bindGuidText(const std::string &text) {
    if (!startsWithAsciiCaseless(text, "guid:")) return "";
    const std::string rest = text.substr(5);
    if (rest.size() == 38 && rest.front() == '{' && rest.back() == '}' && isGuidText(rest.substr(1, 36))) {
        return rest.substr(1, 36);
    }
    if (isGuidText(rest)) return rest;
    return "";
}

inline const char *bindForm(const std::string &text) {
    if (text.empty()) return "-";
    if (startsWithAsciiCaseless(text, "guid:")) {
        const std::string rest = text.substr(5);
        if (bindGuidText(text).empty()) return "guid";
        return rest.front() == '{' ? "braces" : "bare";
    }
    if (startsWithAsciiCaseless(text, "role:")) return "role";
    if (text.size() == 6 && startsWithAsciiCaseless(text, "active")) return "active";
    return "other";
}

// text_ok's columns (W2): each column that's a title format with something in its pattern. Not the queue column, whose
// text isn't a title format, nor the Playing column, whose empty pattern formats to "" for every track and so can't tell
// one playlist from another. by column: (is the queue column, its pattern).
inline std::vector<size_t> textOkColumns(const std::vector<std::pair<bool, std::string>> &columns) {
    std::vector<size_t> out;
    for (size_t i = 0; i < columns.size(); i++) {
        const std::string &pattern = columns[i].second;
        if (!columns[i].first && pattern.find_first_not_of(" \t") != std::string::npos) out.push_back(i);
    }
    return out;
}

// One cell text_ok compares: what the panel's data source gives, and what the column's pattern formats to on the panel's
// own playlist at that index. missing: the index is past the own playlist's end, or the data source gave no value there.
struct TextOkCell {
    bool missing = false;
    std::string shown;
    std::string wanted;
};

// text_ok over the cells of the rows in view: "0" on a cell missing or not the same, "-" with no cell or none with any
// text (nothing that could tell the panel's own playlist from another), otherwise "1".
inline const char *textOkOf(const std::vector<TextOkCell> &cells) {
    bool anyText = false;
    for (const TextOkCell &cell : cells) {
        if (cell.missing || cell.shown != cell.wanted) return "0";
        if (!cell.shown.empty()) anyText = true;
    }
    return anyText ? "1" : "-";
}

// s_differs (K7) over the indices in view: by index, S's location hash and the panel's own playlist's, nullopt where that
// list has none. Only an index both have is compared: "1" if S has another track at one at least, "0" if none differs, "-"
// with none compared, so a view that reaches past S's end can't make it 1 by itself.
inline const char *scratchDiffersOf(const std::vector<std::pair<std::optional<uint64_t>, std::optional<uint64_t>>> &atIndices) {
    size_t compared = 0;
    for (const auto &[inScratch, inOwn] : atIndices) {
        if (!inScratch || !inOwn) continue;
        if (*inScratch != *inOwn) return "1";
        compared++;
    }
    return compared > 0 ? "0" : "-";
}

// Its pixels. Every image here is 8-bit RGBA, 4 bytes a pixel with alpha last, and its first row at the top.

// The share of a rect's pixels whose alpha is 0, in percent. 0 for an empty rect.
inline double alphaZeroPercent(const unsigned char *data, size_t rowBytes, const PixelRect &rect) {
    if (rect.w <= 0 || rect.h <= 0) return 0;
    size_t clear = 0;
    for (int y = 0; y < rect.h; y++) {
        const unsigned char *row = data + (size_t)(rect.y + y) * rowBytes + (size_t)rect.x * 4;
        for (int x = 0; x < rect.w; x++) {
            if (row[(size_t)x * 4 + 3] == 0) clear++;
        }
    }
    return 100.0 * (double)clear / ((double)rect.w * (double)rect.h);
}

// A pixel's 4 bytes, in memory order, as one value.
inline uint32_t pixelValue(const unsigned char *pixel) {
    uint32_t value;
    memcpy(&value, pixel, sizeof(value));
    return value;
}

// The most common pixel in a rect, as pixelValue gives it. The first one found wins a tie, row by row. false for an empty
// rect. By runs, as a background is a long one.
inline bool mostCommonPixel(const unsigned char *data, size_t rowBytes, const PixelRect &rect, uint32_t *out) {
    if (rect.w <= 0 || rect.h <= 0) return false;
    std::map<uint32_t, size_t> counts;
    std::vector<uint32_t> order;  // first seen first, for the tie
    for (int y = 0; y < rect.h; y++) {
        const unsigned char *row = data + (size_t)(rect.y + y) * rowBytes + (size_t)rect.x * 4;
        int x = 0;
        while (x < rect.w) {
            const uint32_t value = pixelValue(row + (size_t)x * 4);
            int end = x + 1;
            while (end < rect.w && pixelValue(row + (size_t)end * 4) == value) end++;
            auto found = counts.find(value);
            if (found == counts.end()) {
                counts.emplace(value, (size_t)(end - x));
                order.push_back(value);
            } else {
                found->second += (size_t)(end - x);
            }
            x = end;
        }
    }
    uint32_t best = order.front();
    size_t bestCount = 0;
    for (uint32_t value : order) {
        if (counts[value] > bestCount) {
            best = value;
            bestCount = counts[value];
        }
    }
    *out = best;
    return true;
}

struct Rgb {
    int r = 0;
    int g = 0;
    int b = 0;
};

// The median of each of R, G and B, over another image's pixels where this one, in rect, holds value. This one's (x, y)
// is the other's (x + dx, y + dy), and a pixel that falls outside the other is left out. Of an even count, the lower of
// the middle two. false if no pixel is left.
inline bool medianRgbWhere(const unsigned char *mask, size_t maskRowBytes, const PixelRect &rect, uint32_t value,
                           const unsigned char *image, size_t imageRowBytes, int imageWidth, int imageHeight, int dx, int dy,
                           Rgb *out) {
    if (rect.w <= 0 || rect.h <= 0) return false;
    size_t histogram[3][256] = {};
    size_t count = 0;
    for (int y = 0; y < rect.h; y++) {
        const int iy = rect.y + y + dy;
        if (iy < 0 || iy >= imageHeight) continue;
        const unsigned char *maskRow = mask + (size_t)(rect.y + y) * maskRowBytes + (size_t)rect.x * 4;
        const unsigned char *imageRow = image + (size_t)iy * imageRowBytes;
        for (int x = 0; x < rect.w; x++) {
            const int ix = rect.x + x + dx;
            if (ix < 0 || ix >= imageWidth || pixelValue(maskRow + (size_t)x * 4) != value) continue;
            const unsigned char *pixel = imageRow + (size_t)ix * 4;
            for (int channel = 0; channel < 3; channel++) histogram[channel][pixel[channel]]++;
            count++;
        }
    }
    if (count == 0) return false;
    const size_t middle = (count + 1) / 2;
    int medians[3] = {};
    for (int channel = 0; channel < 3; channel++) {
        size_t seen = 0;
        for (int level = 0; level < 256; level++) {
            seen += histogram[channel][level];
            if (seen >= middle) {
                medians[channel] = level;
                break;
            }
        }
    }
    *out = Rgb{medians[0], medians[1], medians[2]};
    return true;
}

// --- The styles trial (docs/OPEN_PATH_PROBE.md, "Trial kind styles"). ---

// What a step waits for after it has posted its settings: the panel's settings_applied, a draw since the post if the step
// changed anything, nothing the step set off still out (a rebuild's detection, a job of the panel's), every cover in view
// answered and drawn at the size the step asks for (no size still holding, no stale plan), then the usual quiet. A step
// whose settings were already the panel's (classes 0) draws nothing, so then there's no draw to wait for, and the quiet is
// since the post or the last draw, whichever is later. A step that set off detection still settles once that's done, so
// its record shows what it cost. The step's own timeout goes on regardless, and says so.
//
// A width step (Y10) posts no settings: it changes the panel's width, and Grid handles that inside the view, so there's no
// settings_applied to wait for. It wants a draw if the clip's width changed, and the rest as a settings step does. An open
// step (Y11) is the same: a tile's click opens a Grid group inside the view, and it wants a draw if the view took it. So is
// each part of a preview step (Y14): the live preview applies its choice to the panel with no config write and no
// SettingsChanged, so it marks style_preview, not settings_applied, and wants a draw if that said a class.
struct StylesStepProgress {
    bool widthStep = false;         // a width step: no settings_applied to wait for
    bool openStep = false;          // an open step: none either
    bool previewStep = false;       // a preview step's part: none either
    uint64_t settingsApplied = 0;   // settings_applied marks since the post
    bool drawWanted = false;        // they said a class, or the width changed: something changed
    uint64_t draws = 0;             // draws of the panel since the post
    uint64_t sinceLastDrawNs = 0;   // since the last draw since the post, or since the post with none
    bool detectionOpen = false;     // a rebuild hasn't signalled completion
    bool panelWorkOut = false;      // a job of the panel's is out
    uint64_t artPending = 0;        // keys in view with no answer yet
    bool artRedrawPending = false;  // an answer that hasn't reached its draw
    bool artSizeHolding = false;    // a new size hasn't asked yet (ArtSizeHold)
    bool artPlanStale = false;      // a key is owed a load at the size it draws at
};

inline bool isStylesStepSettled(const StylesStepProgress &p) {
    return (p.widthStep || p.openStep || p.previewStep || p.settingsApplied > 0) && (!p.drawWanted || p.draws > 0) &&
           !p.detectionOpen &&
           !p.panelWorkOut && p.artPending == 0 && !p.artRedrawPending && !p.artSizeHolding && !p.artPlanStale &&
           p.sinceLastDrawNs >= kSettledQuietNs;
}

// anchor_back: the first step's top track and offset are where the last step left the view, the same track within
// kAnchorHeldPt. A step with no anchor to read (-1) is never back.
inline bool stylesAnchorBack(long firstIndex, double firstOffset, long lastIndex, double lastOffset) {
    if (firstIndex < 0 || lastIndex < 0 || firstIndex != lastIndex) return false;
    const double apart = firstOffset - lastOffset;
    return apart < kAnchorHeldPt && apart > -kAnchorHeldPt;
}

// round_trip_equal: the first step's render against the last step's, pixel by pixel, outside the scroll view's scrollers.
// AppKit draws an overlay scroller's knob as its fade stands when the render is taken, which no step decides: at the P6-A
// tip a round trip whose list content was the same byte for byte differed in a 16x48 px patch at the knob (D187). The
// scrollers' rects of both renders are left out, in render pixels from the top left, and what differs inside them is
// counted apart, for the record. The knob was the renders' only sign of the document's height and scroll extent, which the
// steps' lines record instead (doc_h, clip_h) for probe_report.py to compare. Renders of another size differ everywhere. Images are 8-bit RGBA, 4 bytes a pixel, first
// row at the top, each row's width the image's and its bytes per row at least that; bytes past the width aren't compared.
struct RenderDiff {
    bool sameSize = false;
    uint64_t outside = 0;  // pixels that differ outside every left-out rect
    uint64_t inside = 0;   // pixels that differ inside one
};

inline bool insideAny(const std::vector<PixelRect> &rects, int x, int y) {
    for (const PixelRect &rect : rects) {
        if (x >= rect.x && x < rect.x + rect.w && y >= rect.y && y < rect.y + rect.h) return true;
    }
    return false;
}

inline RenderDiff diffRendersOutside(const unsigned char *a, size_t aRowBytes, const unsigned char *b, size_t bRowBytes,
                                     int width, int height, const std::vector<PixelRect> &leftOut) {
    RenderDiff diff;
    if (!a || !b || width <= 0 || height <= 0) return diff;
    diff.sameSize = true;
    const size_t rowLength = (size_t)width * 4;
    for (int y = 0; y < height; y++) {
        const unsigned char *rowA = a + (size_t)y * aRowBytes;
        const unsigned char *rowB = b + (size_t)y * bRowBytes;
        if (memcmp(rowA, rowB, rowLength) == 0) continue;
        for (int x = 0; x < width; x++) {
            if (memcmp(rowA + (size_t)x * 4, rowB + (size_t)x * 4, 4) == 0) continue;
            if (insideAny(leftOut, x, y)) {
                diff.inside++;
            } else {
                diff.outside++;
            }
        }
    }
    return diff;
}

inline bool rendersMatchOutside(const RenderDiff &diff) {
    return diff.sameSize && diff.outside == 0;
}

// A left-out rect on a step's line: x,y,w,h in render pixels, or - for none.
inline std::string pixelRectText(const PixelRect &rect) {
    if (rect.w <= 0 || rect.h <= 0) return "-";
    return std::to_string(rect.x) + "," + std::to_string(rect.y) + "," + std::to_string(rect.w) + "," + std::to_string(rect.h);
}

// --- The list-operations trial (docs/OPEN_PATH_PROBE.md, "List operations", BT3). ---

// When a step has settled: looks on the main queue, each posted after the one before it, that find no note of the item
// or metadb callbacks waiting for its flush and nothing of the panel's out (a job, a lookup), kListopsQuietLooks of them
// in a row. A hop posted by a hop the step set off runs before the next look, so three in a row drain a chain of three:
// a click's selection push, the host's callback's fan-out, and what its handler sets off. State, as D21 asks, with no
// time in it: the trial's poll only spaces the looks while something is out.
inline constexpr unsigned kListopsQuietLooks = 3;

struct ListopsSettle {
    unsigned quietInARow = 0;

    // One look. True once settled.
    bool look(bool changesPending, bool panelWorkOut) {
        if (changesPending || panelWorkOut) {
            quietInARow = 0;
            return false;
        }
        quietInARow++;
        return quietInARow >= kListopsQuietLooks;
    }
};

// The record's hashes: FNV-1a, 64 bits, so two labels compare field for field with no path in the file.
inline constexpr uint64_t kFnvOffset = 0xcbf29ce484222325ULL;
inline constexpr uint64_t kFnvPrime = 0x100000001b3ULL;

inline uint64_t fnv1a(const void *data, size_t size, uint64_t hash = kFnvOffset) {
    const unsigned char *bytes = static_cast<const unsigned char *>(data);
    for (size_t i = 0; i < size; i++) {
        hash ^= bytes[i];
        hash *= kFnvPrime;
    }
    return hash;
}

// A number's 8 bytes, least significant first, whatever the machine's order.
inline uint64_t fnv1aWord(uint64_t word, uint64_t hash) {
    unsigned char bytes[8];
    for (int i = 0; i < 8; i++) bytes[i] = (unsigned char)(word >> (8 * i));
    return fnv1a(bytes, sizeof(bytes), hash);
}

// The profile census's key for a playlist (W1): its GUID as the host prints it, upper case with no braces
// (pfc::print_guid), hashed. probe_sandbox.sh census hashes index.txt's GUIDs the same way, so a "# census_pl" line and a
// census file's line name the same playlist without its GUID.
inline uint64_t censusGuidHash(const char *guidText) {
    return fnv1a(guidText, guidText ? strlen(guidText) : 0);
}

// A track's location, its path and subsong: the same for identical tracks, as their handles are.
inline uint64_t locationHash(const char *path, uint32_t subsong) {
    return fnv1aWord(subsong, fnv1a(path, path ? strlen(path) : 0));
}

// A list's tracks in order, by their location hashes.
inline uint64_t orderHash(const std::vector<uint64_t> &locations) {
    uint64_t hash = kFnvOffset;
    for (uint64_t location : locations) hash = fnv1aWord(location, hash);
    return hash;
}

// A run of selected indices, [begin, end).
struct SelectionRun {
    uint64_t begin = 0;
    uint64_t end = 0;
};

// The runs of a selection given one flag per index, in order.
inline std::vector<SelectionRun> runsOf(const std::vector<bool> &selected) {
    std::vector<SelectionRun> runs;
    for (size_t i = 0; i < selected.size(); i++) {
        if (!selected[i]) continue;
        if (!runs.empty() && runs.back().end == i) {
            runs.back().end = i + 1;
        } else {
            runs.push_back({i, i + 1});
        }
    }
    return runs;
}

// A selection by its runs. No selection is no runs, so it hashes as nothing.
inline uint64_t runsHash(const std::vector<SelectionRun> &runs) {
    uint64_t hash = kFnvOffset;
    for (const SelectionRun &run : runs) hash = fnv1aWord(run.end, fnv1aWord(run.begin, hash));
    return hash;
}

// A console line as the trial keeps it: SimPlaylist's own, "[SimPlaylist] " at its start, which the probe's lines aren't,
// with no path. Control characters go to spaces, and a word with a slash or a backslash in it, a path or a URL, to
// <path>. Words are joined by one space, and it stops at kListopsConsoleChars. Empty for any other line, and for one of
// kListopsAsideLines. length may be SIZE_MAX, as console::print passes it, for up to the first NUL.
inline constexpr size_t kListopsConsoleChars = 240;

// SimPlaylist's lines that no list operation causes and no scope can hold apart (BT3f): the guards of a lookup of changed
// tracks' two hops on main (GroupDetectionService.mm), which answer the host's metadb notes. Each hop first runs the
// flush of what the callbacks noted, which can be the step's own edit, so an SPL_CONSOLE_ASIDE() around one would hide
// that flush's lines too. What follows "[SimPlaylist] ", up to its colon.
inline constexpr const char *kListopsAsideLines[] = {"Changed tracks found failed:", "Changed tracks failed failed:"};

inline std::string listopsConsoleLine(const char *message, size_t length) {
    static const char kPrefix[] = "[SimPlaylist] ";
    if (!message) return "";
    size_t size = 0;
    while (size < length && message[size] != '\0') size++;
    if (size < sizeof(kPrefix) - 1 || memcmp(message, kPrefix, sizeof(kPrefix) - 1) != 0) return "";
    for (const char *aside : kListopsAsideLines) {
        const size_t asideSize = strlen(aside);
        if (size >= sizeof(kPrefix) - 1 + asideSize && memcmp(message + sizeof(kPrefix) - 1, aside, asideSize) == 0) return "";
    }
    std::string out;
    size_t i = 0;
    while (i < size) {
        while (i < size && (unsigned char)message[i] <= ' ') i++;
        const size_t start = i;
        bool path = false;
        while (i < size && (unsigned char)message[i] > ' ') {
            if (message[i] == '/' || message[i] == '\\') path = true;
            i++;
        }
        if (i == start) break;
        if (!out.empty()) out += ' ';
        if (path) {
            out += "<path>";
        } else {
            out.append(message + start, i - start);
        }
    }
    if (out.size() > kListopsConsoleChars) out.resize(kListopsConsoleChars);
    return out;
}

// The shots' settings, and every config write while they run, held in memory. While it's on, reads
// look here first and writes stop here, so nothing reaches config.sqlite and a key can be taken back
// out. Any thread: detection and its saves don't all run on main.
//
// An empty string is a value here, because writing one is how the component deletes a key: a read
// that finds it has to answer "no value", not what's below it in the real store.
//
// A pinned key (D183, the plan's pin_settings) answers its pinned value for the whole run, whether the
// overlay is on or not, unless the overlay is on and holds the key itself. The sandbox clones the daily
// profile, so this is what keeps a style tried there out of every trial and classic shot. Writes are as
// before: off, they go on to the real store, which a pinned key's reads don't see.
class ConfigOverlay {
public:
    void setOn(bool on) { m_on.store(on, std::memory_order_relaxed); }
    bool isOn() const { return m_on.load(std::memory_order_relaxed); }

    void pinInt(const std::string &key, int64_t value) {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_pinned[key] = value;
    }

    // The same for a string key (P9-5's group_preset): its reads answer the pinned value for the whole run, whether the
    // overlay is on or not, unless it's on and holds the key itself. An int pin never answers a string read, nor this an
    // int read.
    void pinString(const std::string &key, const std::string &value) {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_pinnedStrings[key] = value;
    }

    // The key's reads go back to the overlay or the real store, as for a key never pinned (a plan's null, Z5).
    void unpinInt(const std::string &key) {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_pinned.erase(key);
    }

    bool readInt(const std::string &key, int64_t *out) const {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (isOn()) {
            const auto found = m_ints.find(key);
            if (found != m_ints.end()) {
                *out = found->second;
                return true;
            }
        }
        const auto pinned = m_pinned.find(key);
        if (pinned == m_pinned.end()) return false;
        *out = pinned->second;
        return true;
    }

    bool readString(const std::string &key, std::string *out) const {
        std::lock_guard<std::mutex> lock(m_mutex);
        if (isOn()) {
            const auto found = m_strings.find(key);
            if (found != m_strings.end()) {
                *out = found->second;
                return true;
            }
        }
        const auto pinned = m_pinnedStrings.find(key);
        if (pinned == m_pinnedStrings.end()) return false;
        *out = pinned->second;
        return true;
    }

    // These two return false when it's off, and the write goes on to the real store.
    bool writeInt(const std::string &key, int64_t value) {
        if (!isOn()) return false;
        std::lock_guard<std::mutex> lock(m_mutex);
        m_ints[key] = value;
        return true;
    }

    bool writeString(const std::string &key, const std::string &value) {
        if (!isOn()) return false;
        std::lock_guard<std::mutex> lock(m_mutex);
        m_strings[key] = value;
        return true;
    }

    // Reads of this key go back to the real store, or to its pin.
    void remove(const std::string &key) {
        std::lock_guard<std::mutex> lock(m_mutex);
        m_ints.erase(key);
        m_strings.erase(key);
    }

private:
    std::atomic<bool> m_on{false};
    mutable std::mutex m_mutex;
    std::map<std::string, int64_t> m_ints;
    std::map<std::string, std::string> m_strings;
    std::map<std::string, int64_t> m_pinned;
    std::map<std::string, std::string> m_pinnedStrings;
};

// The run-wide pins (D183, pinStyleSettings in Integration/OpenPathProbe.mm): one row per key a plan's pin_settings may
// name, with the probe's default, and the plan's values over them.
struct SettingPin {
    std::string key;
    int64_t value = 0;
    bool pinned = true;  // false: the plan unpinned it, so the key reads the real store (Z5, p8-design P8-11)
};

// A pin_settings value, as the plan's JSON gives it.
enum class PinGiven {
    WholeNumber,  // pins that value
    Null,         // unpins (Z5): the key reads the real store, as the welcome runs need for welcome_seen
    Other,        // refused: a fraction, a string, a list, anything else
};

// One pin_settings entry over the table. nullptr when taken; otherwise the reason it was refused, "unknown_key" or
// "not_a_whole_number", with the table as it was, so the key keeps its default.
inline const char *applyPinSetting(std::vector<SettingPin> &pins, const std::string &key, PinGiven given, int64_t value) {
    SettingPin *pin = nullptr;
    for (SettingPin &candidate : pins) {
        if (candidate.key == key) pin = &candidate;
    }
    if (!pin) return "unknown_key";
    switch (given) {
        case PinGiven::WholeNumber:
            pin->value = value;
            pin->pinned = true;
            return nullptr;
        case PinGiven::Null:
            pin->pinned = false;
            return nullptr;
        case PinGiven::Other:
            break;
    }
    return "not_a_whole_number";
}

// The "# pin_settings" fields after from=, in the table's order: " key=value" for a pinned key, " key=real" for one the
// plan unpinned.
inline std::string pinSettingsFields(const std::vector<SettingPin> &pins) {
    std::string fields;
    for (const SettingPin &pin : pins) {
        fields += " " + pin.key + "=" + (pin.pinned ? std::to_string(pin.value) : std::string("real"));
    }
    return fields;
}

// --- The welcome trial (Z6, p8-design section 6 with L4 and L5; p9-design P9-2: the look only) ---

// What the trial does with one of the sheet's controls, by the plan's "style" or "size": leave it as the sheet
// preselected it (keep, or the field left out), or set a value other than the one the run copy's real store held at the
// trial's start (other). L4: a plan reads the copy's real values and chooses ones that differ, so a write it expects is a
// change whatever the clone held. Bad: anything else, which the trial refuses.
enum class WelcomePick {
    Keep,
    Other,
    Bad,
};

// nullptr is a field left out.
inline WelcomePick welcomePick(const char *text) {
    if (!text || std::strcmp(text, "keep") == 0) return WelcomePick::Keep;
    if (std::strcmp(text, "other") == 0) return WelcomePick::Other;
    return WelcomePick::Bad;
}

// What the run copy's real store held at the trial's start, past the probe's pins, each as the loader reads it: a missing
// key is its default. The Browsing switch isn't among them: the sheet has no control for it (P9-2); the trial logs it
// (real_mode) only for the verdict, which wants it unchanged.
struct WelcomeRealValues {
    int64_t style = 0;     // display_style
    int64_t rowSize = 1;   // display_size
    int64_t tileSize = 1;  // grid_tile_size
};

// What the trial sets the controls to: the style, and the item of the size pop-up that style shows (the tile size in Grid,
// the row size otherwise).
struct WelcomeTrialChoice {
    long style = 0;
    long size = 1;

    bool operator==(const WelcomeTrialChoice &) const = default;
};

// The choice from the picks, the real values and what the sheet preselected. Other: Rows unless the real style is Rows, else
// List; Large unless the real size of the key the chosen style shows is Large, else Compact. A real value the controls
// can't hold reads as the control would show it: a style outside 0-2 as List, a row size outside 0-2 as Normal, a tile size
// clamped to 0-2. Other never picks Grid, so an Other size is a tile size only with the style kept in Grid.
inline WelcomeTrialChoice welcomeTrialChoice(WelcomePick style, WelcomePick size, const WelcomeRealValues &real,
                                             long preStyle, long preRowSize, long preTileSize) {
    const long realStyle = real.style >= 0 && real.style <= 2 ? (long)real.style : 0;
    const long realRow = real.rowSize >= 0 && real.rowSize <= 2 ? (long)real.rowSize : 1;
    const long realTile = (long)std::clamp<int64_t>(real.tileSize, 0, 2);
    WelcomeTrialChoice choice;
    choice.style = style == WelcomePick::Other ? (realStyle == 1 ? 0 : 1) : preStyle;
    const bool tiles = choice.style == 2;
    if (size == WelcomePick::Other) {
        choice.size = (tiles ? realTile : realRow) == 2 ? 0 : 2;
    } else {
        choice.size = tiles ? preTileSize : preRowSize;
    }
    return choice;
}

// A config key the component wrote, as "# welcome_writes" names it (L5): SimPlaylist's fixed names (no dot, or a fixed
// name's .pre_ids or .corrupt row) and the four jl.browsing keys as they are; a key that holds a playlist's GUID or name
// only by its family, as the census names them: anchors (scroll_anchor.g.<GUID>), v1anchors (scroll_anchor.<name>), v1cache
// (group_cache.<name>), jl_other (another jl.browsing key) and other (anything else). SimPlaylist's own keys come without
// foo_simplaylist_mac., the suite's under their full names, as the overlay's write hooks get them.
inline std::string welcomeWriteName(const std::string &key) {
    static const char *const kJlKeys[] = {"jl.browsing.enabled", "jl.browsing.owner.browser", "jl.browsing.owner.nowplaying",
                                          "jl.browsing.owner.copies"};
    auto plain = [](const std::string &text) {
        return !text.empty() && std::all_of(text.begin(), text.end(), [](char c) {
            return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
        });
    };
    if (key.compare(0, 12, "jl.browsing.") == 0) {
        for (const char *known : kJlKeys) {
            if (key == known) return key;
        }
        return "jl_other";
    }
    if (key.compare(0, 16, "scroll_anchor.g.") == 0) return "anchors";
    if (key.compare(0, 14, "scroll_anchor.") == 0) return "v1anchors";
    if (key.compare(0, 12, "group_cache.") == 0) return "v1cache";
    if (plain(key)) return key;
    const size_t dot = key.find('.');
    if (dot != std::string::npos && plain(key.substr(0, dot))) {
        const std::string rest = key.substr(dot + 1);
        if (rest == "pre_ids" || rest == "corrupt") return key;
    }
    return "other";
}

// --- The prefs trial (p9-design P9-4, docs/OPEN_PATH_PROBE.md "Preferences"). ---

// Whether the trial's drive leaves a Preferences control alone: a row whose handler acts beyond its key (Immediate:
// sort_library_selection sorts the library selection playlist at once).
inline bool prefsDriveSkips(const simplaylist::PrefsControl &row) {
    return row.notify == simplaylist::PrefsControl::Notify::Immediate;
}

// The keys a control's drive must write, joined by commas: its row's key; Album Art's size also group_column_width when
// the art column's fit changed it (saveAlbumArtSize writes that key only then, N14).
inline std::string prefsDriveExpectedKeys(const simplaylist::PrefsControl &row, bool groupColumnWidthChanged) {
    std::string keys = row.key;
    if (std::string(row.key) == "album_art_size" && groupColumnWidthChanged) keys += ",group_column_width";
    return keys;
}

// Whether the keys a drive recorded (joined by commas, "-" for none) are exactly the expected ones, each once, in any
// order.
inline bool prefsDriveKeysMatch(const std::string &expected, const std::string &recorded) {
    auto split = [](const std::string &text) {
        std::vector<std::string> keys;
        if (text.empty() || text == "-") return keys;
        size_t start = 0;
        while (start <= text.size()) {
            const size_t comma = text.find(',', start);
            keys.push_back(text.substr(start, comma == std::string::npos ? std::string::npos : comma - start));
            if (comma == std::string::npos) break;
            start = comma + 1;
        }
        std::sort(keys.begin(), keys.end());
        return keys;
    };
    const std::vector<std::string> want = split(expected);
    return !want.empty() && want == split(recorded);
}

// Return to a heading with adjustable height to exercise both spacing controls.
inline int64_t prefsRuleBackStyle(int64_t held, int64_t count) {
    if (held >= 0 && held < count && simplaylist::groupHeaderSpacingEnabled(held)) return held;
    for (int64_t item = 0; item < count; item++) {
        if (simplaylist::groupHeaderSpacingEnabled(item)) return item;
    }
    return -1;
}

// When the launch has settled, so the trial's count can begin (D309, P9-PQ): the launch's own writes are over. A panel's
// first open ends in a job (the continuation, or validation) whose answer holds the viewport to its anchor and saves it
// (cont_save: scroll_anchor.g.<GUID>), and a host note waiting for its flush can switch, which saves the outgoing anchor
// (out_save). So: no panel has work out (PlaylistViewportSession::workPending, every panel), no note waits for its flush,
// and the panel from the first draw has settled as waitForPanelQuiet waits (isSettled from the process's start: its rebuild
// and completion, its art in and drawn, and kSettledQuietNs with no draw). Nothing is left out of the count afterwards: a
// write the pages cause still counts.
struct PrefsLaunchSettle {
    bool panelSettled = false;    // isSettled on the panel from the first draw
    bool workPending = false;     // any panel's job, edit span or lookup out
    bool changesPending = false;  // a host note waiting for its flush
};

inline bool isPrefsLaunchSettled(const PrefsLaunchSettle &s) {
    return s.panelSettled && !s.workPending && !s.changesPending;
}

// --- Try JL Shell in the prefs trial (p9-design P9-10's Sandbox part, docs/OPEN_PATH_PROBE.md "Preferences"). ---

// The words the trial's prefs_shell lines give a notice and a button (Core/ShellTrialCard.h); a mode is ShellTrial.h's
// shellTrialModeName. probe_report.py holds these words, and probe_report_check.py holds it to this file.
inline const char *prefsShellNoticeName(simplaylist::ShellCardNotice notice) {
    switch (notice) {
        case simplaylist::ShellCardNotice::None: return "none";
        case simplaylist::ShellCardNotice::SwitchedRestartFailed: return "switched_restart_failed";
        case simplaylist::ShellCardNotice::RestoredRestartFailed: return "restored_restart_failed";
        case simplaylist::ShellCardNotice::RecordNotRemoved: return "record_not_removed";
    }
    return "none";
}

inline const char *prefsShellButtonName(simplaylist::ShellCardButton button) {
    switch (button) {
        case simplaylist::ShellCardButton::Switch: return "switch";
        case simplaylist::ShellCardButton::Back: return "back";
        case simplaylist::ShellCardButton::ShowSaved: return "show_saved";
        case simplaylist::ShellCardButton::ShowFolder: return "show_folder";
        case simplaylist::ShellCardButton::Restart: return "restart";
    }
    return "restart";
}

// Buttons by their words, in order, joined by commas; "-" for none.
inline std::string prefsShellButtonsText(const std::vector<simplaylist::ShellCardButton> &buttons) {
    if (buttons.empty()) return "-";
    std::string text;
    for (simplaylist::ShellCardButton button : buttons) {
        if (!text.empty()) text += ",";
        text += prefsShellButtonName(button);
    }
    return text;
}

// One way the trial lays the card out, through the Preferences controller's probe override: the mode, whether jl_shell
// resolves and the version it reports ("" for none), this page's last action's note, and whether the install gate shows
// (jl_dependency's gate as its manager says, with whatever state the copy gives it). When jl_shell doesn't resolve the
// gate shows, as jl_dependency's service is then unavailable; with an older shell loaded the gate offers the update while
// the row still offers Switch, as the card does today with 0.1.3 and a minimum of 0.2.0. existed is the record's (false:
// no UI-Layout.txt before the switch, so the way back by hand deletes it) and layoutPresent whether UI-Layout.txt is there
// (false in InShellEdited: removed since the switch, N7), both as the files would give them (P9-L).
struct PrefsShellCase {
    const char *name;  // in the lines and the renders' file names: lower case and underscores
    simplaylist::ShellTrialMode mode;
    bool resolves;
    const char *version;
    simplaylist::ShellCardNotice notice;
    bool gate;
    bool existed = true;
    bool layoutPresent = true;
};

inline constexpr PrefsShellCase kPrefsShellCases[] = {
    {"ready", simplaylist::ShellTrialMode::Ready, true, "0.2.0", simplaylist::ShellCardNotice::None, false},
    {"ready_old_shell", simplaylist::ShellTrialMode::Ready, true, "0.1.3", simplaylist::ShellCardNotice::None, true},
    {"ready_no_shell", simplaylist::ShellTrialMode::Ready, false, "", simplaylist::ShellCardNotice::None, true},
    {"own_layout", simplaylist::ShellTrialMode::OwnLayout, true, "0.2.0", simplaylist::ShellCardNotice::None, false},
    {"already_shell", simplaylist::ShellTrialMode::AlreadyShell, true, "0.2.0", simplaylist::ShellCardNotice::None, false},
    {"in_shell", simplaylist::ShellTrialMode::InShell, true, "0.2.0", simplaylist::ShellCardNotice::None, false},
    {"in_shell_not_loaded", simplaylist::ShellTrialMode::InShell, false, "", simplaylist::ShellCardNotice::None, true},
    {"in_shell_edited", simplaylist::ShellTrialMode::InShellEdited, true, "0.2.0", simplaylist::ShellCardNotice::None, false},
    // P9-L: the way back by hand when there was no UI-Layout.txt before the switch, and InShellEdited with it removed.
    {"in_shell_no_file", simplaylist::ShellTrialMode::InShell, true, "0.2.0", simplaylist::ShellCardNotice::None, false,
     false, true},
    {"in_shell_edited_missing", simplaylist::ShellTrialMode::InShellEdited, true, "0.2.0",
     simplaylist::ShellCardNotice::None, false, true, false},
    {"layout_changed", simplaylist::ShellTrialMode::LayoutChanged, true, "0.2.0", simplaylist::ShellCardNotice::None, false},
    {"layout_changed_no_shell", simplaylist::ShellTrialMode::LayoutChanged, false, "", simplaylist::ShellCardNotice::None,
     true},
    {"backup_damaged", simplaylist::ShellTrialMode::BackupDamaged, true, "0.2.0", simplaylist::ShellCardNotice::None, false},
    {"error", simplaylist::ShellTrialMode::Error, true, "0.2.0", simplaylist::ShellCardNotice::None, false},
    // After this page's own restore or switch: the restore that couldn't remove state.txt (N17), and main_restart() false
    // after either (N14). A restore leaves the layout the saved copy with the record there, which reads as OwnLayout.
    {"record_not_removed", simplaylist::ShellTrialMode::OwnLayout, true, "0.2.0",
     simplaylist::ShellCardNotice::RecordNotRemoved, false},
    {"switched_restart_failed", simplaylist::ShellTrialMode::InShell, true, "0.2.0",
     simplaylist::ShellCardNotice::SwitchedRestartFailed, false},
    {"restored_restart_failed", simplaylist::ShellTrialMode::OwnLayout, true, "0.2.0",
     simplaylist::ShellCardNotice::RestoredRestartFailed, false},
};
inline constexpr size_t kPrefsShellCaseCount = sizeof(kPrefsShellCases) / sizeof(kPrefsShellCases[0]);

// The texts a case fills in where the files would: ShellTrialFiles' own wording for a layout too large to read and for a
// state.txt that couldn't be removed.
inline constexpr const char *kPrefsShellLayoutReason = "UI-Layout.txt is larger than 64 KiB";
inline constexpr const char *kPrefsShellNoticeReason = "state.txt: remove failed: Operation not permitted";

// Whether a mode comes from a trial record (state.txt), which gives the card its time and the (?) its way back (P9-L2),
// except in LayoutChanged, whose (?) goes by a switch from now (P9-L3).
inline bool prefsShellModeHasRecord(simplaylist::ShellTrialMode mode) {
    using simplaylist::ShellTrialMode;
    return mode == ShellTrialMode::InShell || mode == ShellTrialMode::InShellEdited || mode == ShellTrialMode::LayoutChanged ||
           mode == ShellTrialMode::OwnLayout || mode == ShellTrialMode::BackupDamaged;
}

// A case's inputs. profile and switchedAt are what the app shows (the probe works them out at run time, as the controller
// does, so they reach only the renders, never a line).
inline simplaylist::ShellCardInputs prefsShellCaseInputs(const PrefsShellCase &shellCase, const std::string &profile,
                                                         const std::string &switchedAt) {
    simplaylist::ShellCardInputs inputs;
    inputs.mode = shellCase.mode;
    inputs.shellResolves = shellCase.resolves;
    inputs.shellVersion = shellCase.version;
    inputs.hasRecord = prefsShellModeHasRecord(shellCase.mode);
    inputs.switchedAt = inputs.hasRecord ? switchedAt : std::string();
    inputs.savedExisted = shellCase.existed;
    inputs.layoutPresent = shellCase.layoutPresent;
    inputs.layoutReason = shellCase.mode == simplaylist::ShellTrialMode::Error ? kPrefsShellLayoutReason : "";
    inputs.profile = profile;
    inputs.notice = shellCase.notice;
    inputs.noticeReason =
        shellCase.notice == simplaylist::ShellCardNotice::RecordNotRemoved ? kPrefsShellNoticeReason : "";
    return inputs;
}

// --- jl_dependency's footprint in the prefs trial (P9-10b; values and entries since P9-L). ---

// One value of jl_dependency's config domain (jl.dependency.*): its full name and what the probe read for it, each typed
// read in one string, so it changes when the value does whatever its type.
struct PrefsDepValue {
    std::string name;
    std::string value;
};

// One entry under jl_dependency's .jl-install folder: its path below the folder, its kind ('d' a folder, 'f' a file, 'l' a
// symbolic link, 'o' anything else) and its size (lstat's, 0 for a folder).
struct PrefsDepEntry {
    std::string path;
    char kind = 'o';
    uint64_t size = 0;
};

// The prefs_dep line's hashes: FNV-1a 64 as 16 hex digits over the names in order with each one's value, or each entry's
// path, kind and size. A value or a size that changes while the count stays changes it, and the order the store or the
// folder lists them in doesn't. Nothing of a name, a value or a path reaches the line but this.
inline std::string prefsDepValuesHash(std::vector<PrefsDepValue> values) {
    std::sort(values.begin(), values.end(),
              [](const PrefsDepValue &a, const PrefsDepValue &b) { return a.name < b.name; });
    uint64_t hash = fnv1aWord(values.size(), kFnvOffset);
    for (const PrefsDepValue &value : values) {
        hash = fnv1a(value.name.data(), value.name.size(), fnv1aWord(value.name.size(), hash));
        hash = fnv1a(value.value.data(), value.value.size(), fnv1aWord(value.value.size(), hash));
    }
    return formatted("%016llx", (unsigned long long)hash);
}

inline std::string prefsDepEntriesHash(std::vector<PrefsDepEntry> entries) {
    std::sort(entries.begin(), entries.end(),
              [](const PrefsDepEntry &a, const PrefsDepEntry &b) { return a.path < b.path; });
    uint64_t hash = fnv1aWord(entries.size(), kFnvOffset);
    for (const PrefsDepEntry &entry : entries) {
        hash = fnv1a(entry.path.data(), entry.path.size(), fnv1aWord(entry.path.size(), hash));
        hash = fnv1aWord(entry.size, fnv1aWord((uint64_t)(unsigned char)entry.kind, hash));
    }
    return formatted("%016llx", (unsigned long long)hash);
}

// --- The group_pattern trial (p9-design P9-5, N6, docs/OPEN_PATH_PROBE.md "Group pattern"). ---

// The trial's own preset, installed through the overlay whatever the clone's active one is (N6): this header, no subgroups,
// and with the option on this group pattern (PR #26's).
inline constexpr const char *kGroupTrialHeader = "[%album artist% - ][%album%]";
inline constexpr const char *kGroupTrialPattern = "['['%date%']' ][%album%]";
// The fixture, loaded in this order (N6): split.cue (6 tracks), next.cue (3), tagged.cue (6).
inline constexpr size_t kGroupFixtureItems = 15;
inline constexpr size_t kGroupFixtureSplitTracks = 6;
inline constexpr size_t kGroupFixtureNextTracks = 3;
// The gate rests on split's and next's tracks only, [0, 9): tagged.cue is logged.
inline constexpr size_t kGroupFixtureGateEnd = kGroupFixtureSplitTracks + kGroupFixtureNextTracks;

// The invariant's specs (step 6): A is the default preset's header H; B names its groups H | %title% and groups by H, so
// B's starts must be A's on any list, and with B's option off it has at least as many groups.
inline constexpr const char *kInvariantHeader = "[$if2(%album artist%,%artist%) - ]['['%date%']' ][%album%]";
inline constexpr const char *kInvariantSubgroup = "[Disc %discnumber%]";
inline std::string invariantHeaderB() { return std::string(kInvariantHeader) + " | %title%"; }
// At most this many of B's groups have their header held to their first track's.
inline constexpr size_t kInvariantSampledGroups = 200;

// The plan's group_preset values: the invariant's B, pinned for the whole launch (P9-5 step 7), or none.
enum class GroupPresetPlan { None, Invariant, Unknown };
inline GroupPresetPlan groupPresetPlan(const std::string &value) {
    if (value.empty()) return GroupPresetPlan::None;
    if (value == "invariant") return GroupPresetPlan::Invariant;
    return GroupPresetPlan::Unknown;
}

// Starts as the trial logs them: "0,2,4,6", "-" for none.
inline std::string joinStarts(const std::vector<size_t> &starts) {
    std::string text;
    for (size_t start : starts) text += (text.empty() ? "" : ",") + std::to_string(start);
    return text.empty() ? "-" : text;
}

// The starts below end.
inline std::vector<size_t> startsBelow(const std::vector<size_t> &starts, size_t end) {
    std::vector<size_t> below;
    for (size_t start : starts) {
        if (start < end) below.push_back(start);
    }
    return below;
}

// N6's gate on the fixture's split and next tracks: off, split is three groups (0, 2, 4) and next starts its own at 6; on,
// split is one group (0) and next still starts at 6. Whatever tagged.cue makes past them is logged only.
inline bool groupFixtureGatePasses(const std::vector<size_t> &starts, bool on) {
    const std::vector<size_t> want = on ? std::vector<size_t>{0, 6} : std::vector<size_t>{0, 2, 4, 6};
    return startsBelow(starts, kGroupFixtureGateEnd) == want;
}

// Whether the fixture loaded as the trial needs it: 15 items whose split tracks read three artists. Otherwise the trial is
// unsupported (N6) and the gate rests on the invariant alone.
inline bool groupFixtureSupported(size_t items, size_t splitArtists) {
    return items == kGroupFixtureItems && splitArtists == 3;
}

// FNV-1a 64 of a text, which the trial logs in place of any formatted header, so no tag text reaches the events file.
inline uint64_t textHash(const std::string &text) {
    uint64_t hash = 0xcbf29ce484222325ULL;
    for (unsigned char c : text) {
        hash ^= c;
        hash *= 0x100000001b3ULL;
    }
    return hash;
}

// Which of a layout's groups the invariant samples: all of them up to most, otherwise most spread evenly from the first to
// the last, each once.
inline std::vector<size_t> sampledGroups(size_t groups, size_t most = kInvariantSampledGroups) {
    std::vector<size_t> sampled;
    if (groups == 0 || most == 0) return sampled;
    if (groups <= most) {
        for (size_t g = 0; g < groups; g++) sampled.push_back(g);
        return sampled;
    }
    if (most == 1) return {0};
    for (size_t i = 0; i < most; i++) {
        const size_t g = (size_t)((unsigned long long)i * (groups - 1) / (most - 1));
        if (sampled.empty() || sampled.back() != g) sampled.push_back(g);
    }
    return sampled;
}

// --- The sort trial (docs/OPEN_PATH_PROBE.md, "Header sort"; p9-design P9-7, N3, N13, N14). ---

// How many looks in a row a sort step's wait needs, each finding the panel's sort back, no note waiting for its flush,
// nothing of the panel's out and the panel settled as a trial settles (isSettled): as listops' settle, with the sort's job
// and the panel's quiet added.
inline constexpr unsigned kSortQuietLooks = 3;

struct SortSettle {
    unsigned quietInARow = 0;

    // One look. True once settled.
    bool look(bool sortRunning, bool changesPending, bool panelWorkOut, bool panelSettled) {
        if (sortRunning || changesPending || panelWorkOut || !panelSettled) {
            quietInARow = 0;
            return false;
        }
        quietInARow++;
        return quietInARow >= kSortQuietLooks;
    }
};

// The longest the main thread went without running the trial's 1 ms timer while a sort's order was out: the longest gap
// between two of its ticks, which is the longest block on main less a tick at most.
struct MainGapTicks {
    uint64_t lastNs = 0;
    uint64_t mostNs = 0;

    void tick(uint64_t nowNs) {
        if (lastNs != 0 && nowNs > lastNs && nowNs - lastNs > mostNs) mostNs = nowNs - lastNs;
        lastNs = nowNs;
    }
};

// A sort step's menu as the trial reads it before it acts: each item "A", "D" or "U", "+" enabled or "-" not, "*" checked,
// space-separated, as Tests/ColumnSortTests.cpp writes them; "none" for no item.
struct SortMenuItemSeen {
    char kind = 'A';
    bool enabled = false;
    bool checked = false;
};

inline std::string sortMenuText(const std::vector<SortMenuItemSeen> &items) {
    if (items.empty()) return "none";
    std::string out;
    for (const SortMenuItemSeen &item : items) {
        if (!out.empty()) out += "_";
        out += item.kind;
        out += item.enabled ? "+" : "-";
        if (item.checked) out += "*";
    }
    return out;
}

// --- The shell trial (docs/OPEN_PATH_PROBE.md, "Shell trial"; p9-design P9-9, N7). ---

// Whether a plan's shell_trial action and fault go together: switch takes after_saved, after_state or after_layout; back
// takes corrupt_saved, back_after_edited_copy, back_after_restore or skip_restore; mode takes none. An empty fault is none.
// Anything else is refused before a file is read.
inline bool shellTrialPlanFits(const std::string &action, const std::string &fault) {
    if (action == "mode") return fault.empty();
    if (action == "switch") {
        return fault.empty() || fault == "after_saved" || fault == "after_state" || fault == "after_layout";
    }
    if (action == "back") {
        return fault.empty() || fault == "corrupt_saved" || fault == "back_after_edited_copy" ||
               fault == "back_after_restore" || fault == "skip_restore";
    }
    return false;
}

// The faults that stop at a step of ShellTrialFiles and exit there, as a crash would (_exit(70)); the others go on to the
// trial's end.
inline bool shellTrialFaultExits(const std::string &fault) {
    return fault == "after_saved" || fault == "after_state" || fault == "after_layout" || fault == "back_after_edited_copy" ||
           fault == "back_after_restore";
}

// --- The fields trial (P9S-F, docs/OPEN_PATH_PROBE.md "Fields refresh"). ---

// The field the trial's provider answers, and the group header it installs through the config overlay: with no group
// pattern a group starts where this text changes, so a value that changes for some of an album's tracks splits it, and
// every changed track's group starts at a changed track whose header ends in " " and its value.
inline constexpr const char *kFieldsFieldName = "spl_probe_field";
inline constexpr const char *kFieldsHeader = "[%album artist% - ][%album%][ %spl_probe_field%]";

// Which rows a round changes: contiguous, k rows from the top row in view; scattered, k rows spread evenly over the list;
// all, every row.
enum class FieldsLayout { Contiguous, Scattered, All };

inline std::optional<FieldsLayout> fieldsLayoutNamed(const std::string &name) {
    if (name == "contiguous") return FieldsLayout::Contiguous;
    if (name == "scattered") return FieldsLayout::Scattered;
    if (name == "all") return FieldsLayout::All;
    return std::nullopt;
}

inline const char *fieldsLayoutName(FieldsLayout layout) {
    switch (layout) {
        case FieldsLayout::Contiguous: return "contiguous";
        case FieldsLayout::Scattered: return "scattered";
        case FieldsLayout::All: return "all";
    }
    return "all";
}

// A round's rows in a list of count, ascending, each once. Contiguous: k from top, or the last k when top is too near the
// end. Scattered: row i at i * count / k, each moved on by offset modulo count / k (the gap between two at least), so
// rounds with other offsets change other rows. All, or k of count or more: every row. None for an empty list or k 0.
inline std::vector<size_t> fieldsRoundRows(size_t count, size_t k, FieldsLayout layout, size_t top, size_t offset) {
    std::vector<size_t> rows;
    if (count == 0 || (k == 0 && layout != FieldsLayout::All)) return rows;
    if (layout == FieldsLayout::All || k >= count) {
        rows.reserve(count);
        for (size_t row = 0; row < count; row++) rows.push_back(row);
        return rows;
    }
    rows.reserve(k);
    if (layout == FieldsLayout::Contiguous) {
        const size_t first = std::min(top, count - k);
        for (size_t i = 0; i < k; i++) rows.push_back(first + i);
        return rows;
    }
    const size_t step = count / k;  // at least 1, as k < count
    const size_t shift = offset % step;
    for (size_t i = 0; i < k; i++) {
        rows.push_back(std::min(count - 1, (size_t)((unsigned long long)i * count / k) + shift));
    }
    return rows;
}

// The rows of a round whose headers it watches: all of them up to most, otherwise most spread evenly from the first to the
// last (sampledGroups' rule).
inline constexpr size_t kFieldsWatchedRows = 16;

inline std::vector<size_t> fieldsWatchedRows(const std::vector<size_t> &rows, size_t most = kFieldsWatchedRows) {
    std::vector<size_t> watched;
    for (size_t i : sampledGroups(rows.size(), most)) watched.push_back(rows[i]);
    return watched;
}

// A value as the provider gives it for a round: "fr" and the round's number for the timed rounds, "fs" for the storm's,
// "fc" for C10's, two digits at least. Never a tag: the probe's own text.
inline std::string fieldsToken(const char *prefix, unsigned number) {
    return formatted("%s%02u", prefix, number);
}

// Whether a group's header shows token as kFieldsHeader puts it: at its end, after a space.
inline bool fieldsHeaderShows(const std::string &header, const std::string &token) {
    if (token.empty() || header.size() < token.size() + 1) return false;
    return header.compare(header.size() - token.size() - 1, token.size() + 1, " " + token) == 0;
}

// How long a set of spans covers, overlapping and nested ones once. Each a begin and an end, the end at or after it.
inline uint64_t fieldsCoveredNs(std::vector<std::pair<uint64_t, uint64_t>> spans) {
    std::sort(spans.begin(), spans.end());
    uint64_t covered = 0;
    uint64_t reached = 0;
    for (const auto &span : spans) {
        const uint64_t start = std::max(span.first, reached);
        if (span.second > start) {
            covered += span.second - start;
            reached = span.second;
        }
    }
    return covered;
}

// The main thread's pieces of SimPlaylist's work a round's watch takes from the marks: its callback (metadb_cb), the flush
// (cb_flush), a lookup's answer (find_hop), a job's landing (job_land), an open (rebuild), an inline span (span_sync,
// inside a lookup's answer or a flush). Each piece's sum and count, and how long they cover together, each instant once.
enum FieldsPiece : size_t {
    fields_callback = 0,
    fields_flush,
    fields_find_hop,
    fields_land,
    fields_rebuild,
    fields_inline,
    kFieldsPieces
};

struct FieldsMainTally {
    uint64_t open[kFieldsPieces] = {};  // the begin of one with no end yet, 0 for none
    uint64_t sums[kFieldsPieces] = {};
    unsigned counts[kFieldsPieces] = {};
    std::vector<std::pair<uint64_t, uint64_t>> spans;

    void begin(FieldsPiece piece, uint64_t t) { open[piece] = t; }

    // An end with no begin, or before it, is left out; so is a begin no end comes for.
    void end(FieldsPiece piece, uint64_t t) {
        const uint64_t began = open[piece];
        open[piece] = 0;
        if (began == 0 || t < began) return;
        sums[piece] += t - began;
        counts[piece]++;
        spans.emplace_back(began, t);
    }

    uint64_t coveredNs() const { return fieldsCoveredNs(spans); }
};

// What a round read again, from what its watch saw: an inline span, a span off main (bg), a window read on main, a
// validation, or an open with none of those (a clean hit). "+" between several, "none" for nothing.
struct FieldsRereads {
    unsigned inlineSpans = 0;
    unsigned bgSpans = 0;
    unsigned windows = 0;
    unsigned validations = 0;
    unsigned opens = 0;
};

inline std::string fieldsRereadText(const FieldsRereads &seen) {
    std::string text;
    auto add = [&text](bool on, const char *name) {
        if (!on) return;
        if (!text.empty()) text += "+";
        text += name;
    };
    add(seen.inlineSpans > 0, "inline");
    add(seen.bgSpans > 0, "bg");
    add(seen.windows > 0, "window");
    add(seen.validations > 0, "validation");
    add(seen.opens > 0 && seen.windows == 0, "open");
    return text.empty() ? "none" : text;
}

// cache_e's b and groups_complete's a as C10's line names them (OpenPathTimers.h: GroupCacheStore::Freshness,
// CompletionPath), "-" for none seen.
inline const char *fieldsFreshnessName(int32_t freshness) {
    switch (freshness) {
        case 0: return "none";
        case 1: return "clean";
        case 2: return "file";
        case 3: return "marked";
        case 4: return "epoch";
        default: return "-";
    }
}

inline const char *fieldsCompletionName(int32_t completion) {
    switch (completion) {
        case 1: return "window";
        case 2: return "async";
        case 3: return "validate";
        case 4: return "sync_full";
        case 5: return "ungrouped";
        case 6: return "empty";
        case 7: return "clean";
        default: return "-";
    }
}

// --- The search trial (U1-0, docs/design/2026-11-17-unified-search.md sections 5.2 and 6): what it types, and how its
// lines name a query. Only a query's length and its pick's number reach the events file: never its text, nor any hash of
// it, as a hash of a growing prefix gives the text back a character at a time. ---

// K tracks picked by a fixed seed, each one's text taken from one field, and typed as its first kSearchMaxPrefix characters,
// one more every kSearchKeyMs. Pick i's field is kSearchFields[i % kSearchFieldCount].
inline constexpr uint32_t kSearchSeed = 0x5eed1210u;
inline constexpr size_t kSearchPicks = 12;
inline constexpr size_t kSearchMaxPrefix = 12;
inline constexpr int64_t kSearchKeyMs = 80;
inline constexpr const char *kSearchFields[] = {"[%artist%]", "[%album%]", "[%title%]"};
inline constexpr size_t kSearchFieldCount = sizeof(kSearchFields) / sizeof(kSearchFields[0]);
// Plan B's chunk: test_multi_ex over this many tracks at a time, the abort looked at between them.
inline constexpr size_t kSearchPlanBChunk = 4096;
// A sliced build's: add_tracks over this many tracks a run-loop turn on main (union_sliced), or a step off main (the
// search_offmain trial).
inline constexpr size_t kSearchSliceChunk = 4096;
// How many slices n tracks take, the last one short. None for none.
inline constexpr size_t searchSliceCount(size_t n, size_t chunk) { return chunk == 0 ? 0 : (n + chunk - 1) / chunk; }
// The fixed queries, with no user text.
inline constexpr const char *kSearchSyntaxQueries[] = {"%codec% IS FLAC", "%length_seconds% GREATER 300"};
inline constexpr size_t kSearchSyntaxCount = sizeof(kSearchSyntaxQueries) / sizeof(kSearchSyntaxQueries[0]);
// The abort storm: this many searches per corpus, each aborted 1 to 5 ms after it was queued, in turn.
inline constexpr size_t kSearchAbortSamples = 10;
inline constexpr int64_t searchAbortDelayMs(size_t sample) { return 1 + (int64_t)(sample % 5); }

// The bare-word check's other form (the design's open question 2): the word in artist, album and title.
inline std::string searchFieldsQuery(const std::string &word) {
    return "\"%artist% %album% %title%\" HAS " + word;
}

// xorshift32: the next state. Never 0 from a state that isn't.
inline uint32_t searchNextRandom(uint32_t state) {
    state ^= state << 13;
    state ^= state >> 17;
    state ^= state << 5;
    return state;
}

// Up to k distinct indexes below count, in the order the seed gives them; every index in order when count is k or less.
inline std::vector<size_t> searchPicks(size_t count, size_t k, uint32_t seed) {
    std::vector<size_t> picks;
    if (count == 0 || k == 0) return picks;
    if (count <= k) {
        for (size_t i = 0; i < count; i++) picks.push_back(i);
        return picks;
    }
    std::vector<bool> taken(count, false);
    uint32_t state = seed != 0 ? seed : 1;
    while (picks.size() < k) {
        state = searchNextRandom(state);
        const size_t index = (size_t)(state % (uint64_t)count);
        if (taken[index]) continue;
        taken[index] = true;
        picks.push_back(index);
    }
    return picks;
}

// A UTF-8 text's length in code points: the bytes that aren't continuation bytes.
inline size_t searchTextLength(const std::string &text) {
    size_t length = 0;
    for (unsigned char c : text) {
        if ((c & 0xC0) != 0x80) length++;
    }
    return length;
}

inline bool searchIsAsciiSpace(unsigned char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' || c == '\v';
}

// What the trial types for a text: the text trimmed of ASCII white space at both ends, and its prefixes of 1 to max code
// points, a prefix ending wherever a code point does. None for a text that is empty once trimmed.
inline std::vector<std::string> searchPrefixes(const std::string &text, size_t max) {
    std::vector<std::string> prefixes;
    size_t begin = 0;
    size_t end = text.size();
    while (begin < end && searchIsAsciiSpace((unsigned char)text[begin])) begin++;
    while (end > begin && searchIsAsciiSpace((unsigned char)text[end - 1])) end--;
    const std::string trimmed = text.substr(begin, end - begin);
    for (size_t i = 1; i <= trimmed.size() && prefixes.size() < max; i++) {
        if (i == trimmed.size() || ((unsigned char)trimmed[i] & 0xC0) != 0x80) prefixes.push_back(trimmed.substr(0, i));
    }
    return prefixes;
}

// The first word of a text, for the bare-word check: the first run of bytes that are neither ASCII white space nor ASCII
// punctuation, cut to max code points. Bytes from 0x80 up are word bytes, so a word in any script stays whole, and the word
// never holds a quote, a parenthesis or a percent sign.
inline std::string searchFirstWord(const std::string &text, size_t max) {
    const auto isWordByte = [](unsigned char c) { return c >= 0x80 || std::isalnum(c); };
    size_t begin = 0;
    while (begin < text.size() && !isWordByte((unsigned char)text[begin])) begin++;
    size_t end = begin;
    size_t points = 0;
    while (end < text.size() && isWordByte((unsigned char)text[end])) {
        if (((unsigned char)text[end] & 0xC0) != 0x80) {
            if (points == max) break;
            points++;
        }
        end++;
    }
    return text.substr(begin, end - begin);
}

// The query syntax's words (case aside), which a pick's first word mustn't be: typed alone, "All" or "Not" would be read as
// syntax, not as text, and the bare-word check would say nothing about bare words.
inline constexpr const char *kSearchQueryKeywords[] = {
    "AND", "OR", "NOT", "HAS", "IS", "EQUAL", "GREATER", "LESS", "MISSING", "PRESENT", "ALL", "SORT", "BY", "ASCENDING",
    "DESCENDING", "DURING", "LAST", "BEFORE", "AFTER", "SINCE", "SECONDS", "MINUTES", "HOURS", "DAYS", "WEEKS", "LIMIT"};

inline bool searchIsQueryKeyword(const std::string &word) {
    for (const char *keyword : kSearchQueryKeywords) {
        const size_t length = std::char_traits<char>::length(keyword);
        if (word.size() != length) continue;
        bool same = true;
        for (size_t i = 0; i < length && same; i++) {
            same = std::toupper((unsigned char)word[i]) == (unsigned char)keyword[i];
        }
        if (same) return true;
    }
    return false;
}

// Whether a field's text can be a pick: something to type once trimmed, and a first word that isn't a query keyword.
inline bool searchPickUsable(const std::string &text) {
    return !searchPrefixes(text, 1).empty() && !searchIsQueryKeyword(searchFirstWord(text, (size_t)-1));
}

// The order of the two typing passes: the app-cold launch types the narrowing pass first, the OS-cold one the full pass,
// so a gain that is only the second pass's warmth shows as a disagreement between the launches.
inline bool searchNarrowFirst(const std::string &cold) {
    return cold == "app";
}

// The median of a few timings: the middle one, or the mean of the middle two. 0 for none.
inline double searchMedian(std::vector<double> values) {
    if (values.empty()) return 0;
    std::sort(values.begin(), values.end());
    const size_t middle = values.size() / 2;
    return values.size() % 2 ? values[middle] : (values[middle - 1] + values[middle]) / 2;
}

// Nearest rank, as probe_report.py's search_percentile: the smallest value with at least share of the values at or below
// it. 0 for none.
inline double searchNearestRank(std::vector<double> values, double share) {
    if (values.empty()) return 0;
    std::sort(values.begin(), values.end());
    const double rank = std::ceil(share * (double)values.size());
    const size_t at = rank < 1 ? 1 : (size_t)rank;
    return values[std::min(at, values.size()) - 1];
}

// Whether the trial's narrowing pass searches only the last hits: next is prev with more typed after it. The report holds
// each narrowed search against the full pass's, as an operator word typed in can make the rule wrong; U1-2's
// LocalQuery::narrows decides it for real.
inline bool searchNarrows(const std::string &prev, const std::string &next) {
    return !prev.empty() && next.size() > prev.size() && next.compare(0, prev.size(), prev) == 0;
}

// The quoting check: a value in double quotes, each double quote inside it doubled, escaped with a backslash (a backslash
// too), or left as it is; or, for the controls only, no quotes at all. U1-2's LocalQuery::albumQuery takes the rule the
// check passes, and its artistQuery the same one.
enum class SearchQuoteRule { Doubled, Backslash, Bare, Unquoted };
inline constexpr SearchQuoteRule kSearchQuoteRules[] = {SearchQuoteRule::Doubled, SearchQuoteRule::Backslash,
                                                        SearchQuoteRule::Bare};

inline const char *searchQuoteRuleName(SearchQuoteRule rule) {
    switch (rule) {
        case SearchQuoteRule::Doubled: return "doubled";
        case SearchQuoteRule::Backslash: return "backslash";
        case SearchQuoteRule::Bare: return "bare";
        case SearchQuoteRule::Unquoted: return "unquoted";
    }
    return "bare";
}

inline std::string searchQuoteValue(SearchQuoteRule rule, const std::string &value) {
    if (rule == SearchQuoteRule::Unquoted) return value;
    std::string out = "\"";
    for (char c : value) {
        if (c == '"' && rule == SearchQuoteRule::Doubled) {
            out += "\"\"";
        } else if ((c == '"' || c == '\\') && rule == SearchQuoteRule::Backslash) {
            out += '\\';
            out += c;
        } else {
            out += c;
        }
    }
    out += '"';
    return out;
}

// An album's query as LocalQuery::albumQuery would build it: its album artist and its album, each IS its quoted value.
inline std::string searchAlbumQuery(SearchQuoteRule rule, const std::string &albumArtist, const std::string &album) {
    return "%album artist% IS " + searchQuoteValue(rule, albumArtist) + " AND %album% IS " + searchQuoteValue(rule, album);
}

// The probe's own values, which no real track holds: the quoting check's album (an AND and a double quote in each part), a
// decoy a query cut at a quote or an AND would match, and a plain album, one word, for the controls (unquoted, then quoted);
// and the tag-edit check's title before and after its edit.
inline constexpr const char *kSearchQuoteAlbumArtist = "zqsplprobe AND \"quoted\"";
inline constexpr const char *kSearchQuoteAlbum = "zqsplprobe \"album\" AND more";
inline constexpr const char *kSearchQuoteDecoy = "zqsplprobe";
inline constexpr const char *kSearchQuotePlain = "zqsplprobeplain";
inline constexpr const char *kSearchTagBefore = "zqsplprobetagone";
inline constexpr const char *kSearchTagAfter = "zqsplprobetagtwo";

// --- Trial kind "search_flow" (U2-1): the jl_search element driven through its field. ---

// The search_flow trial's typing: this many of the search trial's picks, a character every kFlowKeyMs.
inline constexpr size_t kFlowPicks = 8;
inline constexpr int64_t kFlowKeyMs = 80;
// The Shows' hits: the nearest to each target the candidates give. The 10k pair alternates for the p95, warm after the
// first kFlowWarmShows; then one Show at the 50k candidate and one at the largest.
inline constexpr size_t kFlowTarget = 10000;
inline constexpr size_t kFlowTargetLarge = 50000;
inline constexpr size_t kFlowPairShows = 12;
inline constexpr size_t kFlowWarmShows = 2;
// The candidates for the Shows: each pick's first characters, up to this many.
inline constexpr size_t kFlowCandidatePrefix = 3;

// The track count a settled strip line shows for a source: "<name> — 1,204 tracks" (the ↵ mark after it or not) gives
// 1204, "<name> — no matches" gives 0; any other text (searching, a state, a kind other than tracks first) gives none.
inline std::optional<size_t> flowStripCount(const std::string &line, const std::string &name) {
    const std::string head = name + " \xe2\x80\x94 ";  // the em dash
    if (line.compare(0, head.size(), head) != 0) return std::nullopt;
    std::string rest = line.substr(head.size());
    const std::string mark = " \xe2\x86\xb5";  // the Return mark
    if (rest.size() >= mark.size() && rest.compare(rest.size() - mark.size(), mark.size(), mark) == 0) {
        rest.erase(rest.size() - mark.size());
    }
    if (rest == "no matches") return 0;
    size_t value = 0;
    size_t digits = 0;
    size_t at = 0;
    for (; at < rest.size(); at++) {
        const char c = rest[at];
        if (c >= '0' && c <= '9') {
            value = value * 10 + (size_t)(c - '0');
            digits++;
        } else if (c != ',' || digits == 0) {
            break;
        }
    }
    if (digits == 0) return std::nullopt;
    const std::string tail = rest.substr(at);
    if (tail != " tracks" && tail != " track" && tail.compare(0, 8, " tracks,") != 0 && tail.compare(0, 7, " track,") != 0) {
        return std::nullopt;
    }
    return value;
}

// A settled strip line's counts by kind (U3-1 P2): "<name> — 1,204 tracks, 12 albums, 7+ artists" (the ↵ mark after it
// or not). A kind the line doesn't name counts 0; "+" says the count is rows of an unknown total (D24). "no matches" is
// all zeros. Any other text, or a part it can't read, gives none. Kinds other than these three are read and skipped.
struct FlowCounts {
    size_t tracks = 0;
    size_t albums = 0;
    size_t artists = 0;
    bool tracksPlus = false;
    bool albumsPlus = false;
    bool artistsPlus = false;
};

inline std::optional<FlowCounts> flowStripCounts(const std::string &line, const std::string &name) {
    const std::string head = name + " \xe2\x80\x94 ";  // the em dash
    if (line.compare(0, head.size(), head) != 0) return std::nullopt;
    std::string rest = line.substr(head.size());
    const std::string mark = " \xe2\x86\xb5";  // the Return mark
    if (rest.size() >= mark.size() && rest.compare(rest.size() - mark.size(), mark.size(), mark) == 0) {
        rest.erase(rest.size() - mark.size());
    }
    FlowCounts out;
    if (rest == "no matches") return out;
    size_t at = 0;
    bool any = false;
    while (true) {
        size_t value = 0;
        size_t digits = 0;
        for (; at < rest.size(); at++) {
            const char c = rest[at];
            if (c >= '0' && c <= '9') {
                value = value * 10 + (size_t)(c - '0');
                digits++;
            } else if (c != ',' || digits == 0) {
                break;
            }
        }
        if (digits == 0) return std::nullopt;
        bool plus = false;
        if (at < rest.size() && rest[at] == '+') {
            plus = true;
            at++;
        }
        if (at >= rest.size() || rest[at] != ' ') return std::nullopt;
        at++;
        const size_t end = rest.find(", ", at);
        const std::string noun = rest.substr(at, end == std::string::npos ? std::string::npos : end - at);
        if (noun == "track" || noun == "tracks") {
            out.tracks = value;
            out.tracksPlus = plus;
        } else if (noun == "album" || noun == "albums") {
            out.albums = value;
            out.albumsPlus = plus;
        } else if (noun == "artist" || noun == "artists") {
            out.artists = value;
            out.artistsPlus = plus;
        } else if (noun != "playlist" && noun != "playlists" && noun != "mix" && noun != "mixes") {
            return std::nullopt;
        }
        any = true;
        if (end == std::string::npos) break;
        at = end + 2;
    }
    if (!any) return std::nullopt;
    return out;
}

// Local groups albums and artists from its first kFlowGroupWindow hits (LocalGroups::kWindow, design 5.5): the album and
// artist check needs a typed text past it. When no pick's text was, the trial types one more, kFlowWindowPick, a letter
// most tracks' tags hold. Its line is marked window=1 and the typing check leaves it out.
inline constexpr size_t kFlowGroupWindow = 2000;
inline constexpr const char *kFlowWindowPick = "e";

// The candidate whose hits are nearest target, skipping those in skip and those with no hits; SIZE_MAX for none. The
// first of equals.
inline size_t flowNearest(const std::vector<size_t> &hits, size_t target, const std::vector<size_t> &skip = {}) {
    size_t best = SIZE_MAX;
    size_t bestDistance = SIZE_MAX;
    for (size_t i = 0; i < hits.size(); i++) {
        if (hits[i] == 0 || std::find(skip.begin(), skip.end(), i) != skip.end()) continue;
        const size_t distance = hits[i] > target ? hits[i] - target : target - hits[i];
        if (distance < bestDistance) {
            best = i;
            bestDistance = distance;
        }
    }
    return best;
}

// The candidate with the most hits; SIZE_MAX for none with any. The first of equals.
inline size_t flowLargest(const std::vector<size_t> &hits) {
    size_t best = SIZE_MAX;
    for (size_t i = 0; i < hits.size(); i++) {
        if (hits[i] > 0 && (best == SIZE_MAX || hits[i] > hits[best])) best = i;
    }
    return best;
}

// The Instant launch's texts (S43, K2), as indexes into their hits, SIZE_MAX for none: near, the most hits at or under the
// ceiling, what its Show costs read against the ceiling's; over, the fewest above it; fill and other, the two nearest
// kFlowTarget of the rest under it.
struct FlowInstantPicks {
    size_t fill = SIZE_MAX;
    size_t other = SIZE_MAX;
    size_t near = SIZE_MAX;
    size_t over = SIZE_MAX;
};

inline FlowInstantPicks flowInstantPicks(const std::vector<size_t> &hits, size_t ceiling) {
    FlowInstantPicks out;
    std::vector<size_t> under(hits);
    for (size_t i = 0; i < hits.size(); i++) {
        if (hits[i] <= ceiling) continue;
        under[i] = 0;  // flowNearest and flowLargest pass over it
        if (out.over == SIZE_MAX || hits[i] < hits[out.over]) out.over = i;
    }
    out.near = flowLargest(under);
    out.fill = flowNearest(under, kFlowTarget, {out.near});
    out.other = flowNearest(under, kFlowTarget, {out.near, out.fill});
    return out;
}

// More candidates for the Instant launch beside the picks' first characters (up to this many): letter groups most tags
// hold, so some text is over the ceiling and one near it whatever the picks are. None is a word of the query syntax.
inline constexpr size_t kFlowInstantPrefix = 4;
inline constexpr const char *kFlowInstantTexts[] = {"er", "an", "on", "th", "re", "st", "ar", "al",
                                                    "ma", "li", "ro", "the", "ing", "ent", "ter", "man"};

// --- The search_flow trial's stream launch (U3-2 P3): do the drawn rows stay where they are while sources stream in? ---

// A line of the results as the element shows it at one refresh: what it is, its place (a row's source, section and slot),
// a row's or Show all's state, and its frame in window coordinates, top its upper edge. id: the row's, compared, never logged.
enum class StreamLine { Header, Title, Row, ShowAll };
enum class StreamState { Filled, Stale, Placeholder, Blank };

struct StreamRow {
    StreamLine line = StreamLine::Row;
    size_t source = 0;
    int section = 0;
    uint32_t slot = 0;
    StreamState state = StreamState::Filled;
    std::string id;
    double x = 0;
    double top = 0;
    double height = 0;
};

// Why a line moved: the first source, up to its own, whose lines changed in number since the refresh before.
enum class StreamCause {
    Collapse,  // it ended and its unfilled slots went
    Source,    // it came, went, or turned ready: its header or its sections appeared or were taken out
    Other,     // no source's lines changed: the strip's height, a notice, a scroll
};
inline constexpr size_t kStreamCauses = 3;

inline const char *streamCauseName(StreamCause cause) {
    switch (cause) {
        case StreamCause::Collapse: return "collapse";
        case StreamCause::Source: return "source";
        case StreamCause::Other: return "other";
    }
    return "other";
}

struct StreamMove {
    bool any = false;
    bool showAll = false;
    size_t source = 0;
    int section = 0;
    uint32_t slot = 0;
    double from = 0;
    double to = 0;
};

struct StreamCounts {
    size_t refreshes = 0;   // with the results shown
    size_t filled = 0;      // rows drawn filled, each place once a text
    size_t showAlls = 0;    // Show alls drawn with their count, each once a text
    // Judged, S40's promise: from its first drawing until the text changes, a filled row keeps its id and its frame, and a
    // Show all with its count keeps its frame, but when its own source ends part-filled (showAllMoved). gone: one no longer
    // drawn at all. sourceMoved: one that moved or went as a source up to its own came, went, turned ready or grew.
    size_t moved = 0;
    size_t idChanged = 0;
    size_t gone = 0;
    size_t sourceMoved = 0;
    StreamMove first;       // the first of moved and sourceMoved
    // Filled rows their own source's end moved up, its unfilled slots over them gone: an album's under three empty track
    // slots. S40's layout does it when no later source has rows, so the trial wants it in one step and nowhere else. By
    // source, and how long such a row had stood where it was, at most: under a frame's time nobody saw it there.
    size_t ownMoved = 0;
    std::map<size_t, size_t> ownBy;
    double ownStoodMs = 0;
    // Reported: placeholders and stale rows that moved, by cause and by the source whose collapse it was; a Show all with
    // its count moved up by its own source's end, as S40's layout has it once the unfilled slots over it go; any line that
    // moved between a Return and its outcome, and the farthest.
    size_t placeholdersMoved = 0;
    size_t staleMoved = 0;
    size_t softCauses[kStreamCauses] = {};
    std::map<size_t, size_t> collapsedBy;
    size_t showAllMoved = 0;
    size_t returnMoved = 0;
    double returnMost = 0;
};

class StreamFrames {
public:
    void begin() {
        m_counts = StreamCounts();
        m_rows.clear();
        m_text.clear();
        m_return = false;
    }
    // From a Return until its outcome: an Enter-only source's sections appear, and what moves then is reported alone.
    void setReturn(bool open) { m_return = open; }

    // One refresh: the field's normalized text, whether the results show, every line, and when. Nothing is compared while
    // they don't show; a text's first refresh only notes where its rows are.
    void refreshed(const std::string &text, bool shown, const std::vector<StreamRow> &rows, double atMs = 0) {
        if (!shown || text.empty()) return;
        const bool same = text == m_text;
        if (!same) {
            m_text = text;
            m_places.clear();
        }
        m_counts.refreshes++;
        for (auto &place : m_places) place.second.seen = false;
        for (const StreamRow &row : rows) {
            if (row.line != StreamLine::Row && row.line != StreamLine::ShowAll) continue;
            const Key key{row.source, row.line == StreamLine::ShowAll ? -1 : row.section, row.slot};
            const auto found = m_places.find(key);
            if (found == m_places.end()) {
                m_places[key] = Place{row, true, atMs};
                if (row.state == StreamState::Filled) countFilled(row);
                continue;
            }
            Place &place = found->second;
            compare(place.row, row, rows, atMs - place.sinceMs);
            if (row.state == StreamState::Filled && place.row.state != StreamState::Filled) countFilled(row);
            const bool stands = row.state == place.row.state && !movedFrom(place.row, row);
            place = Place{row, true, stands ? place.sinceMs : atMs};
        }
        for (auto it = m_places.begin(); it != m_places.end();) {
            if (it->second.seen) {
                ++it;
                continue;
            }
            if (it->second.row.state == StreamState::Filled) {
                if (m_return) {
                    m_counts.returnMoved++;
                } else if (causeOf(it->second.row.source, rows).cause == StreamCause::Source) {
                    m_counts.sourceMoved++;
                } else {
                    m_counts.gone++;
                }
            }
            it = m_places.erase(it);
        }
        m_rows = rows;
    }

    const StreamCounts &counts() const { return m_counts; }

private:
    struct Key {
        size_t source;
        int section;
        uint32_t slot;
        bool operator<(const Key &other) const {
            if (source != other.source) return source < other.source;
            if (section != other.section) return section < other.section;
            return slot < other.slot;
        }
    };
    struct Place {
        StreamRow row;
        bool seen = false;
        double sinceMs = 0;  // in this state and place
    };

    static bool movedFrom(const StreamRow &was, const StreamRow &now) {
        return std::fabs(was.top - now.top) > 0.5 || std::fabs(was.x - now.x) > 0.5 || std::fabs(was.height - now.height) > 0.5;
    }

    void countFilled(const StreamRow &row) {
        if (row.line == StreamLine::ShowAll) {
            m_counts.showAlls++;
        } else {
            m_counts.filled++;
        }
    }

    static size_t linesOf(size_t source, const std::vector<StreamRow> &rows) {
        size_t count = 0;
        for (const StreamRow &row : rows) count += row.source == source ? 1 : 0;
        return count;
    }

    struct Cause {
        StreamCause cause = StreamCause::Other;
        size_t source = SIZE_MAX;  // whose lines changed
    };

    // m_rows is the refresh before of the same text.
    Cause causeOf(size_t source, const std::vector<StreamRow> &rows) const {
        for (size_t at = 0; at <= source; at++) {
            const size_t before = linesOf(at, m_rows);
            const size_t now = linesOf(at, rows);
            if (before == now) continue;
            // Its header alone before: it wasn't ready, or waited for a Return. None now: it is hidden.
            if (now == 0 || before <= 1 || now > before) return {StreamCause::Source, at};
            return {StreamCause::Collapse, at};
        }
        return {};
    }

    void noteFirst(const StreamRow &was, const StreamRow &now) {
        if (m_counts.first.any) return;
        m_counts.first = StreamMove{true, now.line == StreamLine::ShowAll, now.source, now.section, now.slot, was.top, now.top};
    }

    void compare(const StreamRow &was, const StreamRow &now, const std::vector<StreamRow> &rows, double stoodMs) {
        const bool filled = was.state == StreamState::Filled;
        // A Show all's number may grow in place (an unknown total); a row may not become another row.
        if (filled && now.line == StreamLine::Row && (now.state != StreamState::Filled || now.id != was.id)) m_counts.idChanged++;
        if (!movedFrom(was, now) || was.state == StreamState::Blank) return;
        if (m_return) {
            m_counts.returnMoved++;
            m_counts.returnMost = std::max(m_counts.returnMost, std::fabs(was.top - now.top));
            return;
        }
        const Cause why = causeOf(now.source, rows);
        if (filled) {
            if (why.cause == StreamCause::Collapse && why.source == now.source) {
                if (now.line == StreamLine::ShowAll) {
                    m_counts.showAllMoved++;
                    return;
                }
                m_counts.ownMoved++;
                m_counts.ownBy[now.source]++;
                m_counts.ownStoodMs = std::max(m_counts.ownStoodMs, stoodMs);
                return;
            }
            noteFirst(was, now);
            if (why.cause == StreamCause::Source) {
                m_counts.sourceMoved++;
            } else {
                m_counts.moved++;
            }
            return;
        }
        if (was.state == StreamState::Stale) {
            m_counts.staleMoved++;
        } else {
            m_counts.placeholdersMoved++;
        }
        m_counts.softCauses[(size_t)why.cause]++;
        if (why.cause == StreamCause::Collapse) m_counts.collapsedBy[why.source]++;
    }

    StreamCounts m_counts;
    std::map<Key, Place> m_places;
    std::vector<StreamRow> m_rows;
    std::string m_text;
    bool m_return = false;
};

// One source's rows over one more key: drawn for the old text, stale in those places until its first page of the new one,
// then filled in those places.
struct StreamStaleWatch {
    size_t source = SIZE_MAX;
    std::string oldText;  // never logged
    bool oldDrawn = false;      // a refresh of the old text came: what was typed before it doesn't count
    std::vector<std::pair<int, uint32_t>> drawn;  // the old text's filled places, section and slot, as last drawn
    size_t staleRefreshes = 0;  // of the new text before its first page
    bool staleKept = true;      // in each of them the drawn places were stale, and no other
    bool filled = false;        // a refresh of the new text had a filled row
    bool filledIn = false;      // and in the first, every filled row was in a drawn place

    void begin(size_t watched, std::string text) {
        *this = StreamStaleWatch();
        source = watched;
        oldText = std::move(text);
    }
    void refreshed(const std::string &text, bool shown, const std::vector<StreamRow> &rows) {
        if (source == SIZE_MAX || !shown || filled) return;
        oldDrawn = oldDrawn || text == oldText;
        if (!oldDrawn) return;
        std::vector<std::pair<int, uint32_t>> full, stale;
        for (const StreamRow &row : rows) {
            if (row.source != source || row.line != StreamLine::Row) continue;
            if (row.state == StreamState::Filled) full.push_back({row.section, row.slot});
            if (row.state == StreamState::Stale) stale.push_back({row.section, row.slot});
        }
        if (text == oldText) {
            drawn = full;
            return;
        }
        if (full.empty()) {
            staleRefreshes++;
            staleKept = staleKept && stale == drawn;
            return;
        }
        filled = true;
        filledIn = true;
        for (const auto &place : full) {
            filledIn = filledIn && std::find(drawn.begin(), drawn.end(), place) != drawn.end();
        }
    }
    bool ok() const { return !drawn.empty() && staleRefreshes > 0 && staleKept && filledIn; }
};

// What a refresh costs by the lines it draws (U3-2 P3): the element's own time of it, by the clock.
class StreamRefreshCosts {
public:
    struct Cost {
        size_t refreshes = 0;
        uint64_t totalNs = 0;
        uint64_t mostNs = 0;
    };
    void add(size_t lines, uint64_t ns) {
        Cost &cost = m_costs[lines];
        cost.refreshes++;
        cost.totalNs += ns;
        cost.mostNs = std::max(cost.mostNs, ns);
    }
    const std::map<size_t, Cost> &costs() const { return m_costs; }

private:
    std::map<size_t, Cost> m_costs;
};

// The stream launch's steps: Fake A's and Fake C's pages at each of these gaps, then the single ones.
inline constexpr int64_t kStreamGapsMs[] = {50, 200, 1000};
// The text a step types: the first keys of a pick, at most this many, so a step's typing is under a second.
inline constexpr size_t kStreamKeys = 6;
// Where a text's two events a step's outcome hangs on must be at least this far apart.
inline constexpr int64_t kStreamApartMs = 300;

// A pick's texts as a stream step types them: its first most keys, cut back to a last key that changes the query, so
// the step's last search is that key's. Empty when fewer than two keys change it, or when any of them is query syntax by
// the product's own test ("WHO IS" on the way to a name): syntax has another debounce, and goes to no source that doesn't
// take it.
inline std::vector<std::string> streamTexts(const std::vector<std::string> &typed, size_t most,
                                            const std::function<std::string(const std::string &)> &normalize,
                                            const std::function<bool(const std::string &)> &syntax) {
    std::vector<std::string> out(typed.begin(), typed.begin() + (std::ptrdiff_t)std::min(typed.size(), most));
    while (out.size() >= 2 && normalize(out[out.size() - 1]) == normalize(out[out.size() - 2])) out.pop_back();
    if (out.size() < 2 || normalize(out[out.size() - 2]).empty()) return {};
    if (std::any_of(out.begin(), out.end(), syntax)) return {};
    return out;
}

}  // namespace spl_probe
