//
//  WorldCommands.h
//  foo_jl_scrobble_mac
//
//  What the scripts of the widget and of the preferences page have in common:
//  the settings, time, the replies and the scrobbler
//

#pragma once

#include "FakeWorld.h"

namespace fake {

/// False: it is none of these
inline bool run(World& w, Scrobbler& s, const std::function<void(std::string)>& note, const std::function<void()>& settle, const std::string& command,
                const scenarios::Arguments& a) {
    const auto whole = [&](std::size_t i) { return num::parseInt(a.at(i)).value(); };
    const auto index = [&] { return static_cast<std::size_t>(whole(0) - 1); };
    const auto finish = [&](Result<HttpResponse> result) { if (!w.network->finish(index(), std::move(result))) note("nothing waits for that"); };
    const auto answer = [&](const std::string& body) { finish(FakeHttp::text(200, body)); };
    const auto play = [&] { return track({a.at(0), a.at(1), whole(2), whole(3)}, w.clock->wall()); };
    if (command == "set") w.settings->setInt("foo_scrobble." + a.at(0), whole(1));
    else if (command == "set-text") w.settings->setString("foo_scrobble." + a.at(0), a.at(1));
    else if (command == "stored") {                         // "-": nothing, as it reads through two fallbacks
        const std::string key = "foo_scrobble." + a.at(0);
        const std::string words = w.settings->getString(key, "-");
        const std::int64_t one = w.settings->getInt(key, -7), other = w.settings->getInt(key, -8);
        note(words != "-" ? words : one == other ? std::to_string(one) : "-");
    }
    else if (command == "account") w.secrets->held = {{"lastfm_session", a.at(0)}, {"lastfm_username", a.at(1)}};
    else if (command == "advance") {
        for (std::int64_t i = 0; i < whole(0) * 10; ++i) {
            w.executor->advance(Millis(100));
            settle();
        }
    }
    else if (command == "asleep") w.executor->sleep(std::chrono::seconds(whole(0)));
    else if (command == "answer") answer(a.at(1));
    else if (command == "picture") {
        const Bytes gif = decodeBase64(scenarios::kPicture).value();
        answer(std::string(gif.begin(), gif.end()));
    }
    else if (command == "accept") answer(R"({"scrobbles":{"@attr":{"accepted":)" + a.at(1) + R"(,"ignored":0}}})");
    else if (command == "refuse") answer(R"({"error":)" + a.at(1) + R"(,"message":")" + a.at(2) + "\"}");
    else if (command == "fail") finish(fake::failure(w.network->sent.at(index()).request, whole(1), a.at(2)));
    else if (command == "start") s.submitter.start();
    else if (command == "sign-out") s.auth.signOut();
    else if (command == "sign-in") s.auth.start(nullptr);
    else if (command == "queue") s.submitter.submit(play());
    else if (command == "now-playing") s.submitter.sendNowPlaying(play());
    else if (command == "clear-now-playing") s.submitter.clearNowPlaying();
    else return false;
    return true;
}

} // namespace fake
