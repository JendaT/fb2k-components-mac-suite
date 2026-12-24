//
//  ArtNegatives.h
//  foo_simplaylist_mac
//
//  What the art cache remembers about tracks it has no image for: those confirmed to have none,
//  and those whose load said nothing either way, which wait a while before the next try.
//
//  No locking and no clock: the caller holds its lock and passes the time, in seconds that only go
//  forward. No I/O and no SDK.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <iterator>
#include <list>
#include <string>
#include <unordered_map>

JL_COMPONENT_BEGIN(simplaylist)
namespace art {

enum class ArtAnswer {
    Image,     // Art came back
    NotFound,  // The host has no art for the track, or none that passes the guard or is an image
    Failed,    // Anything else, an image that won't render included, which says nothing about the art
    Aborted,   // The call was cut short
};

// What the probe logs for an answer. 1 and 0 are what an art_mgr's a has always meant: an image, or none.
inline int artAnswerCode(ArtAnswer answer) {
    switch (answer) {
        case ArtAnswer::Image: return 1;
        case ArtAnswer::NotFound: return 0;
        case ArtAnswer::Failed: return 2;
        case ArtAnswer::Aborted: return 3;
    }
    return 2;
}

// What a load's answer is, given whether its abort has gone out. Once it has, nobody can say what the
// rest of an aborted call would have found, and it may have ended in any exception, so only an image
// counts. An abort isn't "no image". With none gone out, an abort is the host's own doing and says as
// little, so it's an error: as an abort it would leave no trace, the next draw would start the key
// again, and that would go round for as long as the key is wanted.
inline ArtAnswer answerGivenAbort(ArtAnswer answer, bool aborting) {
    if (aborting) return answer == ArtAnswer::Image ? answer : ArtAnswer::Aborted;
    return answer == ArtAnswer::Aborted ? ArtAnswer::Failed : answer;
}

class ArtNegatives {
public:
    static constexpr double kRetrySeconds = 60;

    explicit ArtNegatives(size_t maxKeys = 50000) : m_maxKeys(maxKeys) {}

    // The answer of a finished load. A not-found only confirms anything if the track itself could
    // be reached: a volume that's away answers the same way. Without that, and on Failed, the key
    // waits for kRetrySeconds and the next draw after that tries again. Aborted leaves no trace.
    void record(const std::string &key, ArtAnswer answer, bool reachable, double now) {
        m_retryAfter.erase(key);
        switch (answer) {
            case ArtAnswer::Image:
            case ArtAnswer::Aborted:
                return;
            case ArtAnswer::NotFound:
                if (reachable) {
                    addConfirmed(key);
                    return;
                }
                [[fallthrough]];
            case ArtAnswer::Failed:
                addRetry(key, now);
                return;
        }
    }

    // Confirmed to have no image, or waiting for its next try. A draw shows no art for these and
    // starts no load.
    bool hasNoImage(const std::string &key, double now) const {
        if (m_confirmed.count(key) > 0) return true;
        const auto retry = m_retryAfter.find(key);
        return retry != m_retryAfter.end() && now < retry->second;
    }

    // Known to have no image, as opposed to waiting for its next try.
    bool isConfirmed(const std::string &key) const {
        return m_confirmed.count(key) > 0;
    }

    // This track has changed, so nothing known about it holds and the next draw asks again. True if
    // anything was known.
    bool forget(const std::string &key) {
        const bool waiting = m_retryAfter.erase(key) > 0;
        const auto confirmed = m_confirmed.find(key);
        if (confirmed == m_confirmed.end()) return waiting;
        m_confirmedOrder.erase(confirmed->second);
        m_confirmed.erase(confirmed);
        return true;
    }

    // Everything goes, whatever volume its key is on. A mount can't be tied to the keys it concerns:
    // a mac-volume:// UUID matches nothing macOS reports. Returns how many keys were held.
    size_t clear() {
        const size_t held = m_confirmed.size() + m_retryAfter.size();
        m_confirmed.clear();
        m_confirmedOrder.clear();
        m_retryAfter.clear();
        return held;
    }

private:
    void addConfirmed(const std::string &key) {
        if (m_confirmed.count(key) > 0) return;
        if (m_confirmed.size() >= m_maxKeys) {
            // The oldest tenth, so this runs once per that many inserts.
            const size_t evict = m_maxKeys / 10 > 0 ? m_maxKeys / 10 : 1;
            for (size_t i = 0; i < evict && !m_confirmedOrder.empty(); i++) {
                m_confirmed.erase(m_confirmedOrder.front());
                m_confirmedOrder.pop_front();
            }
        }
        m_confirmedOrder.push_back(key);
        m_confirmed[key] = std::prev(m_confirmedOrder.end());
    }

    // record has already taken this key out.
    void addRetry(const std::string &key, double now) {
        if (m_retryAfter.size() >= m_maxKeys) {
            // Nothing else takes out a key that lapsed and was never drawn again. If they're all
            // still waiting, dropping them only means they try again sooner.
            for (auto it = m_retryAfter.begin(); it != m_retryAfter.end();) {
                if (now < it->second) {
                    ++it;
                } else {
                    it = m_retryAfter.erase(it);
                }
            }
            if (m_retryAfter.size() >= m_maxKeys) m_retryAfter.clear();
        }
        m_retryAfter[key] = now + kRetrySeconds;
    }

    size_t m_maxKeys;
    std::list<std::string> m_confirmedOrder;  // Insertion order, oldest first
    std::unordered_map<std::string, std::list<std::string>::iterator> m_confirmed;
    std::unordered_map<std::string, double> m_retryAfter;
};

}  // namespace art
JL_COMPONENT_END
