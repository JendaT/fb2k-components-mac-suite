//
//  LabelCore.h
//  Rules of the "is this selling page a label?" lookup (pure: no clock, no threads, no networking).
//
#pragma once

#include <cctype>
#include <string>

namespace bclabel {

constexpr double kKeepSeconds = 90.0 * 24 * 60 * 60;   // a found or not-found answer is trusted this long
constexpr double kPause = 2;                           // between two lookups
constexpr size_t kPublishEvery = 10;                   // answers between two publications during a run
constexpr size_t kMaxHostLength = 253;

// What one lookup came to. Only Label, NotLabel and NotFound are kept.
enum class Answer { Label, NotLabel, NotFound, Unreadable };

// Lower-case host of an https URL ("" for anything else, a port, user info or an unusable host).
inline std::string hostOf(const std::string& url) {
    static const std::string scheme = "https://";
    if (url.size() < scheme.size()) return "";
    for (size_t i = 0; i < scheme.size(); i++)
        if (std::tolower((unsigned char)url[i]) != scheme[i]) return "";
    const size_t end = url.find_first_of("/?#:@", scheme.size());
    if (end != std::string::npos && (url[end] == ':' || url[end] == '@')) return "";
    std::string host = url.substr(scheme.size(), end == std::string::npos ? std::string::npos : end - scheme.size());
    if (host.empty() || host.size() > kMaxHostLength) return "";
    for (char& c : host) {
        const unsigned char u = (unsigned char)c;
        if (!(std::isalnum(u) || c == '-' || c == '.')) return "";
        c = (char)std::tolower(u);
    }
    if (host.front() == '.' || host.back() == '.') return "";
    return host;
}

// A kept answer holds while it is no older than 90 days; one stamped in the future (clock moved) does not.
inline bool answerValid(double storedAt, double now) {
    return storedAt <= now && now - storedAt < kKeepSeconds;
}

inline bool keepAnswer(Answer a) { return a != Answer::Unreadable; }

// Whether a publication is due during a run, after `answersSincePublish` answers.
inline bool publishDue(size_t answersSincePublish) { return answersSincePublish >= kPublishEvery; }

}  // namespace bclabel
