//
//  Scenarios.h
//  foo_jl_scrobble_mac
//
//  Runs fixtures/scenarios.txt: what the scrobbler as a whole does, from
//  playback and the clock on one side to requests and events on the other.
//
//  "== name" starts a scenario on a new Rig. "> command a | b" is something
//  that happens, the lines after it are all that came of it. "#" is a comment.
//  The file was recorded once from the running code. It is never changed to
//  make a test pass.
//

#pragma once

#include <map>

#include "common/tests/Check.h"
#include "Fixtures.h"
#include "common/Codec.h"
#include "common/Json.h"
#include "common/Numbers.h"

namespace scenarios {

using Arguments = std::vector<std::string>;

struct Play {
    std::string artist, title;
    std::int64_t duration = 0;
    std::int64_t secondsAgo = 0;
};

/// "-" is a missing tag
struct Tags {
    std::optional<std::string> artist, title, album, albumArtist, trackNumber;
    double length = 0;
};

inline constexpr std::int64_t kStart = 1803902400;              // 2027-03-01 12:00 UTC, an hour later on the local clock
inline constexpr std::int64_t kUtcOffset = 3600;
inline constexpr const char* kKey = "testkey";
inline constexpr const char* kSecret = "testsecret";
inline constexpr const char* kPicture = "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7";

/// In the order of the states' numbers
inline constexpr const char* kSubmitterStates[] = {"idle", "processing", "sleeping", "paused", "stopped"};
inline constexpr const char* kAccountStates[] = {"signed out", "requesting token", "waiting for approval", "exchanging token", "signed in", "error"};

class Rig {
public:
    virtual ~Rig() = default;
    std::vector<std::string> notes;
    void note(std::string line) { notes.push_back(std::move(line)); }

    // The world
    virtual void set(const std::string& key, std::int64_t value) = 0;
    virtual void account(const std::string& key, const std::string& name) = 0;
    virtual void setText(const std::string& key, const std::string& value) = 0;
    virtual void secret(const std::string& name, const std::string& value) = 0;
    virtual void saved(const std::string& service, const std::vector<Play>& plays) = 0;
    virtual void advance(double seconds) = 0;
    /// `headers`: names and values
    virtual void answer(std::size_t index, int status, const std::map<std::string, std::string>& headers, const std::string& body) = 0;
    virtual void fail(std::size_t index, std::int64_t code, const std::string& text) = 0;
    // Looking
    virtual std::string file(const std::string& service) = 0;
    virtual std::string counts() = 0;
    virtual std::string service(const std::string& id) = 0;
    virtual std::string who() = 0;
    virtual std::string raw(std::size_t index) = 0;
    // The services
    int pressed = 0;                                            // the button that answers every question
    virtual void connect(const std::string& id, const std::string& server, const std::string& username, const std::string& secret) = 0;
    virtual void cancelConnecting(const std::string& id) = 0;
    virtual void disconnect(const std::string& id, bool discard) = 0;
    virtual void enable(const std::string& id, bool on) = 0;
    // The scrobbler
    virtual void start() = 0;
    virtual void stop() = 0;
    virtual void process() = 0;
    virtual void queue(const Play& play) = 0;
    virtual void queueForShutdown(const Play& play) = 0;
    virtual void nowPlaying(const Play& play) = 0;
    virtual void clearNowPlaying() = 0;
    virtual void signIn() = 0;
    virtual void cancelSignIn() = 0;
    virtual void signOut() = 0;
    virtual void chart(const std::string& kind, const std::string& user, const std::string& period, std::int64_t limit) = 0;
    virtual void recent(const std::string& user, std::int64_t limit) = 0;
    virtual void count(const std::string& user, std::int64_t from) = 0;
    virtual void trackInfo(const std::string& artist, const std::string& track) = 0;
    virtual void artistImage(const std::string& artist) = 0;
    virtual void streak(const std::string& user) = 0;
    virtual void cancelStreak() = 0;
    // Playback
    virtual void newTrack(const Tags& tags) = 0;
    virtual void editedTrack(const Tags& tags) = 0;
    virtual void time(double seconds) = 0;
    virtual void seek(double seconds) = 0;
    virtual void pause(bool on) = 0;
    virtual void stopped(int reason) = 0;                       // the SDK's: 0 user, 1 end of file, 2 starting another, 3 shutting down
};

/// With sorted keys: nothing depends on their order, and the releases sent them in any
inline std::string sortedJson(const jl::Json& json) {
    const auto text = [](const std::string& s) { return jl::writeJson(jl::Json::string(s)); };
    std::vector<std::string> parts;
    if (const auto* const object = json.asObject()) {
        std::map<std::string, std::string> members;
        for (const auto& [key, value] : *object) members[key] = sortedJson(value);
        for (const auto& [key, value] : members) parts.push_back(text(key) + ":" + value);
        return "{" + joined(parts, ",") + "}";
    }
    if (const auto* const array = json.asArray()) {
        for (const jl::Json& value : *array) parts.push_back(sortedJson(value));
        return "[" + joined(parts, ",") + "]";
    }
    return json.asString() ? text(*json.asString()) : jl::writeJson(json);
}
inline std::string shownBody(const std::string& body) {
    const jl::Result<jl::Json> json = jl::parseJson(body);
    return json ? sortedJson(json.value()) : body;
}

/// One line for a request, without what every one has
inline std::string shortRequest(const std::string& method, const std::string& url, const std::string& body) {
    if (!url.starts_with("https://ws.audioscrobbler.com/") && !(method == "GET" && url.find('?') == std::string::npos))
        return "sent " + method + " " + url + (body.empty() ? "" : " " + shownBody(body));
    const std::size_t mark = url.find('?');
    const std::string all = method == "POST" ? body : mark == std::string::npos ? "" : url.substr(mark + 1);
    if (all.empty()) return "sent " + method + " " + url;
    std::vector<std::string> rest, titles;
    bool batch = false;
    for (const std::string_view pair : jl::text::split(all, "&")) {
        if (pair.starts_with("api_key=") || pair.starts_with("api_sig=") || pair == "format=json") continue;
        if (pair == "method=track.scrobble") batch = true;
        if (pair.starts_with("track%5B")) titles.emplace_back(pair.substr(pair.find('=') + 1));
        rest.emplace_back(pair);
    }
    if (!batch) return "sent " + method + " " + joined(rest, "&");
    if (titles.size() > 3) return "sent " + std::to_string(titles.size()) + " scrobbles";
    return "sent scrobbles " + joined(titles, ", ");
}

inline std::vector<Play> numbered(std::int64_t n) {
    std::vector<Play> plays;
    for (std::int64_t i = 1; i <= n; ++i) plays.push_back({"Vela Norn", "Song" + std::to_string(i), 200, 100000 - i * 300});
    return plays;
}

inline void run(Rig& rig, const std::string& command, const Arguments& a) {
    const auto number = [&](std::size_t i) { return jl::num::parseDouble(a.at(i)).value(); };
    const auto whole = [&](std::size_t i) { return jl::num::parseInt(a.at(i)).value(); };
    const auto index = [&] { return static_cast<std::size_t>(whole(0) - 1); };
    const auto play = [&] { return Play{a.at(0), a.at(1), whole(2), whole(3)}; };
    const auto tags = [&] {
        const auto tag = [&](std::size_t i) -> std::optional<std::string> { return a.at(i) == "-" ? std::nullopt : std::optional(a.at(i)); };
        return Tags{tag(0), tag(1), tag(2), tag(3), tag(4), number(5)};
    };
    if (command == "set") rig.set(a.at(0), whole(1));
    else if (command == "account") rig.account(a.at(0), a.at(1));
    else if (command == "set-text") rig.setText(a.at(0), a.at(1));
    else if (command == "secret") rig.secret(a.at(0), a.at(1));
    else if (command == "saved") rig.saved("lastfm", numbered(whole(0)));
    else if (command == "saved-for") rig.saved(a.at(0), numbered(whole(1)));
    else if (command == "press") rig.pressed = static_cast<int>(whole(0));
    else if (command == "connect") rig.connect(a.at(0), a.at(1), a.at(2), a.at(3));
    else if (command == "cancel-connecting") rig.cancelConnecting(a.at(0));
    else if (command == "disconnect") rig.disconnect(a.at(0), whole(1) != 0);
    else if (command == "enable") rig.enable(a.at(0), whole(1) != 0);
    else if (command == "service") rig.note(rig.service(a.at(0)));
    else if (command == "advance") rig.advance(number(0));
    else if (command == "answer") rig.answer(index(), 200, {}, a.at(1));
    else if (command == "reply") {                              // status | header | its value | body
        std::map<std::string, std::string> headers;
        if (!a.at(2).empty()) headers[a.at(2)] = a.at(3);
        rig.answer(index(), static_cast<int>(whole(1)), headers, a.at(4));
    }
    else if (command == "answer-picture") {
        const jl::Bytes picture = jl::decodeBase64(kPicture).value();
        rig.answer(index(), 200, {}, std::string(picture.begin(), picture.end()));
    }
    else if (command == "accept") rig.answer(index(), 200, {}, R"({"scrobbles":{"@attr":{"accepted":)" + a.at(1) + R"(,"ignored":)" + a.at(2) + "}}}");
    else if (command == "refuse") rig.answer(index(), 200, {}, R"({"error":)" + a.at(1) + R"(,"message":")" + a.at(2) + "\"}");
    else if (command == "fail") rig.fail(index(), whole(1), a.at(2));
    else if (command == "file") rig.note(rig.file("lastfm"));
    else if (command == "file-of") rig.note(rig.file(a.at(0)));
    else if (command == "counts") rig.note(rig.counts());
    else if (command == "who") rig.note(rig.who());
    else if (command == "raw") {
        const std::string all = rig.raw(index());
        for (const std::string_view line : jl::text::split(all, "\n")) rig.note(std::string(line));
    }
    else if (command == "start") rig.start();
    else if (command == "stop") rig.stop();
    else if (command == "process") rig.process();
    else if (command == "queue") rig.queue(play());
    else if (command == "queue-for-shutdown") rig.queueForShutdown(play());
    else if (command == "now-playing") rig.nowPlaying(play());
    else if (command == "clear-now-playing") rig.clearNowPlaying();
    else if (command == "sign-in") rig.signIn();
    else if (command == "cancel-sign-in") rig.cancelSignIn();
    else if (command == "sign-out") rig.signOut();
    else if (command == "chart") rig.chart(a.at(0), a.at(1), a.at(2), whole(3));
    else if (command == "recent") rig.recent(a.at(0), whole(1));
    else if (command == "count") rig.count(a.at(0), whole(1));
    else if (command == "track-info") rig.trackInfo(a.at(0), a.at(1));
    else if (command == "artist-image") rig.artistImage(a.at(0));
    else if (command == "streak") rig.streak(a.at(0));
    else if (command == "cancel-streak") rig.cancelStreak();
    else if (command == "track") rig.newTrack(tags());
    else if (command == "edited") rig.editedTrack(tags());
    else if (command == "seek") rig.seek(number(0));
    else if (command == "pause") rig.pause(whole(0) != 0);
    else if (command == "stopped") rig.stopped(static_cast<int>(whole(0)));
    else if (command == "listen") {                             // from second a to second b
        for (std::int64_t t = whole(0) + 1; t <= whole(1); ++t) {
            rig.advance(1);
            rig.time(static_cast<double>(t));
        }
    }
    else if (command == "times") {
        for (std::int64_t i = 0; i < whole(0); ++i) run(rig, a.at(1), {});
    }
    else rig.note("unknown command " + command);
}

/// Without the spaces around it. "\\n" is a new line and "\\xff" that byte: the file itself is UTF-8.
inline std::string trimmed(std::string_view s) {
    return jl::text::replaceAll(jl::text::replaceAll(jl::text::trim(s), "\\xff", "\xff"), "\\n", "\n");
}

/// `run` does a command on what `makeRig` made and leaves in its notes what came of it
template <class MakeRig, class Run> void runFile(const char* name, MakeRig makeRig, Run run) {
    std::ifstream file(std::string(JL_FIXTURES) + "/" + name, std::ios::binary);
    std::vector<std::string> lines;
    for (std::string line; std::getline(file, line);) lines.push_back(line);
    CHECK(lines.size() > 100);

    decltype(makeRig()) rig;
    std::string scenario, last;
    std::vector<std::string> wanted;
    const auto compare = [&] {
        if (!rig) return;
        if (wanted == rig->notes) CHECK(true);
        else jl::test::report(false, __FILE__, __LINE__, scenario + ", " + last + "\n  got:\n" + joined(rig->notes, "\n") + "\n  expected:\n" + joined(wanted, "\n"));
        rig->notes.clear();
        wanted.clear();
    };
    for (const std::string& line : lines) {
        if (line.starts_with("== ")) {
            compare();
            rig.reset();
            rig = makeRig();
            scenario = line;
        } else if (line.starts_with("> ")) {
            compare();
            last = line;
            const std::size_t space = line.find(' ', 2);
            Arguments a;
            const std::string rest = space == std::string::npos ? "" : line.substr(space) + " ";
            for (const std::string_view part : jl::text::split(rest, " | ")) a.push_back(trimmed(part));
            if (a.empty()) a.emplace_back();
            run(*rig, line.substr(2, space == std::string::npos ? space : space - 2), a);
        } else if (line.empty() || line.starts_with("#")) {
            compare();
        } else {
            wanted.push_back(line);
        }
    }
    compare();
    rig.reset();
}

template <class MakeRig> void runAll(MakeRig makeRig) { runFile("scenarios.txt", makeRig, run); }

}  // namespace scenarios
