//
//  AccountTests.cpp
//  foo_jl_scrobble_mac
//
//  Connecting a service, where the order of events matters. Whole runs of
//  every service are in service_scenarios.txt.
//

#include "FakeWorld.h"

using namespace fake;

namespace {

struct Rig {
    World w;
    std::vector<Prompt> asked;
    std::vector<std::function<void(int)>> answers;          // questions stay open until the test answers them
    std::unique_ptr<Scrobbler> s;

    struct OpenQuestions final : Prompts {
        Rig& rig;
        explicit OpenQuestions(Rig& r) : rig(r) {}
        void ask(Prompt p, std::function<void(int)> onMain) override {
            rig.asked.push_back(std::move(p));
            rig.answers.push_back(std::move(onMain));
        }
    };

    Account& listenBrainz() { return named(*s, "listenbrainz"); }
    void connect(const std::string& token) {
        listenBrainz().connect("", "", token, [](const auto&) {});
        w.advance(0);
    }
    void answer(const std::string& body) {
        w.network->finish(w.network->sent.size() - 1, FakeHttp::text(200, body));
        w.advance(0);
    }
};

} // namespace

TEST(a_token_that_could_not_be_checked) {
    Rig r;
    r.s = r.w.scrobbler();
    r.s->accounts.start();
    r.connect("token");
    r.answer("<html>Are you a bot?</html>");
    CHECK(r.listenBrainz().isConnected());
    CHECK_EQ(r.listenBrainz().statusText(), "Saved; checked with the next scrobble");

    r.listenBrainz().submitter.submit(track({"Artist", "Title", 180, 300}, r.w.clock->wall()));
    r.w.advance(0);
    CHECK_EQ(r.listenBrainz().statusText(), "Saved; checked with the next scrobble, 1 queued");
    r.answer(R"({"status":"ok"})");
    CHECK_EQ(r.listenBrainz().statusText(), "Connected, 1 sent");
}

TEST(one_question_about_the_queue_at_a_time) {
    Rig r;
    r.w.settings->setInt("foo_scrobble.service_listenbrainz_connection", 0);
    r.w.settings->setString("foo_scrobble.service_listenbrainz_queue_owner", "before@https://api.listenbrainz.org");
    const auto file = std::make_shared<File>();
    file->held = {track({"Artist", "Title", 180, 300}, r.w.clock->wall())};
    r.w.files["scrobble_queue_listenbrainz"] = file;
    const auto questions = std::make_shared<Rig::OpenQuestions>(r);
    r.s = r.w.scrobbler();
    const Account::Shared shared{r.s->settings, r.s->serviceHttp, r.w.network, r.w.secrets, r.w.clock, r.w.executor,
                                 questions, r.w.lines, {}, {}, r.s->api, r.s->auth};
    Account account(named(*r.s, "listenbrainz").info(), shared, file);
    account.start();
    const auto connect = [&](const std::string& token, const std::string& name) {
        account.connect("", "", token, [](const auto&) {});
        r.w.advance(0);
        r.answer(R"({"valid":true,"user_name":")" + name + "\"}");
    };
    connect("first", "one");
    CHECK_EQ(r.asked.size(), 1);
    connect("second", "two");
    CHECK_EQ(r.asked.size(), 1);
    CHECK(!account.isConnected());
    const std::size_t sent = r.w.network->sent.size();

    r.answers.at(0)(0);
    r.w.advance(0);
    CHECK(account.isConnected());
    CHECK_EQ(account.username(), "two");
    CHECK_EQ(r.w.network->sent.size(), sent + 1);           // the play, once
}
