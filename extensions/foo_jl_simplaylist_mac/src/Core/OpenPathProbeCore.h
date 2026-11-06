//
//  OpenPathProbeCore.h
//  foo_simplaylist_mac
//
//  The SDK-free parts of the open-path probe, split out so unit tests can run
//  them: the event ring, the interlock's decision and the settled test. Only
//  Integration/OpenPathProbe.mm includes this, and only in a probe build.
//

#pragma once

#include <atomic>
#include <cstdint>
#include <string>

namespace spl_probe {

// One event. seq is written last: it holds the ring index + 1 once the rest of
// the entry is complete, so a flush never reads a half-written entry.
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

private:
    Entry *m_entries = nullptr;
    uint64_t m_capacity = 0;
    uint64_t m_mask = 0;
    std::atomic<uint64_t> m_head{0};
    uint64_t m_read = 0;
    uint64_t m_dropped = 0;
};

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
    uint64_t artPending = 0;       // art loads not delivered yet, whoever asked
    uint64_t draws = 0;            // draws of the panel since the latest rebuild began
    uint64_t sinceLastDrawNs = 0;
    // A cold trial's own.
    bool firstRebuildFinished = false;  // the panel's first rebuild has ended
    bool hostSwitched = false;          // the host has switched away from what it rebuilt on
    uint64_t totalDraws = 0;            // draws of the panel since the process started
};

// How long the panel has to stay undrawn. Longer than the art cache's 50 ms redraw batch.
constexpr uint64_t kSettledQuietNs = 300000000ULL;

inline bool isSettled(const TrialProgress &p) {
    return p.rebuilds > 0 && p.completions > 0 && !p.detectionOpen && p.artPending == 0 && p.draws > 0 &&
           p.sinceLastDrawNs >= kSettledQuietNs;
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

}  // namespace spl_probe
