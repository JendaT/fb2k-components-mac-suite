// The scenarios of AccountScenarios.h on AccountPanel, and the texts of the token.
#include "tidal/AccountPanel.h"
#include "AccountScenarios.h"
#include "AuthRig.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;
using namespace jl::tidal::account;

namespace {

/// What a platform's page does with the panel.
struct ViewPage final : Page {
    explicit ViewPage(signin::CoreRig &r) : rig(r) {}

    void open() override {
        pasted.clear();
        panel = std::make_unique<AccountPanel>(rig.flow(), rig.executor, rig.clock,
                                               AccountPanel::Host{.show = [] {}, .clearPasted = [this] { pasted.clear(); }});
    }
    void close() override { panel = nullptr; }
    void press(Button button) override {
        const AccountView &view = panel->view();
        // As in the recording, a hidden button can be pressed.
        const auto isOn = [](const std::optional<AccountView::Button> &b) { return !b || b->isEnabled; };
        switch (button) {
            case Button::Account: if (isOn(view.account)) panel->pressAccount(); break;
            case Button::Browser: if (isOn(view.browser)) panel->pressBrowser(); break;
            case Button::Reconnect: if (isOn(view.reconnect)) panel->pressReconnect(); break;
            case Button::Finish: if (!view.isExchanging) panel->finishBrowser(pasted); break;
            case Button::CancelBrowser: panel->cancelBrowser(); break;
        }
    }
    void paste(const std::string &text) override { pasted = text; }
    void tick() override { panel->update(); }
    PageLook look() override {
        const auto toned = [](AccountView::Tone tone) { return std::array{"secondary", "tertiary", "red", "yellow", "orange"}[static_cast<std::size_t>(tone)]; };
        const auto button = [](const std::optional<AccountView::Button> &b) { return b ? std::optional(ButtonLook{b->title, b->isEnabled}) : std::nullopt; };
        const AccountView &v = panel->view();
        PageLook out{.name = v.name, .status = v.status, .statusColor = toned(v.statusTone), .token = v.token, .tokenColor = toned(v.tokenTone),
                     .kind = v.kind, .code = v.userCode, .reconnect = button(v.reconnect), .browser = button(v.browser), .account = button(v.account),
                     .isStacked = v.isStacked, .isBusy = v.isBusy, .message = v.message};
        if (v.isPasting) out.pasting = {pasted, !v.isExchanging, v.isExchanging};
        return out;
    }

    signin::CoreRig &rig;
    std::unique_ptr<AccountPanel> panel;
    std::string pasted;
};

std::string line(const std::vector<std::string> &lines, std::size_t i) { return i < lines.size() ? lines[i] : "(no line)"; }

}

TEST(scenariosAsRecorded) {
    const auto recorded = signin::readRecorded(JL_FIXTURES "/account_scenarios.txt");
    CHECK_EQ(recorded.size(), account::scenarios().size());
    for (const account::Scenario &scenario : account::scenarios()) {
        signin::CoreRig rig;
        ViewPage page(rig);
        const auto lines = signin::linesOf(account::outcome(rig, page, scenario));
        const auto expected = recorded.find(scenario.name);
        CHECK(expected != recorded.end());
        if (expected == recorded.end()) continue;
        for (std::size_t i = 0; i < std::max(lines.size(), expected->second.size()); ++i) {
            const std::string at = std::string(scenario.name) + " " + std::to_string(i) + ": ";
            CHECK_EQ(at + line(lines, i), at + line(expected->second, i));
            if (line(lines, i) != line(expected->second, i)) break;
        }
    }
}

TEST(tokenTexts) {
    const WallTime now(std::chrono::days(20000));
    const auto text = [&](double seconds, const RefreshOutcome &last = {}) {
        Session session;
        session.expiry = now + std::chrono::duration_cast<WallTime::duration>(std::chrono::duration<double>(seconds));
        return tokenText(session, last, now);
    };
    CHECK_EQ(text(36000), "Token valid \xC2\xB7 expires in 10h 0m");
    CHECK_EQ(text(300), "Token valid \xC2\xB7 expires in 5m 0s");
    CHECK_EQ(text(299.9), "Token expires in 4m 59s \xE2\x80\x94 refreshing soon");
    CHECK_EQ(text(0), "Token expired 0s ago \xE2\x80\x94 playback will fail until reconnect");
    CHECK_EQ(text(-59.9), "Token expired 59s ago \xE2\x80\x94 playback will fail until reconnect");
    CHECK_EQ(text(600, {.attempted = now - std::chrono::seconds(61)}), "Token valid \xC2\xB7 expires in 10m 0s\nLast refresh: ok 1m 1s ago");
    CHECK_EQ(text(600, {.attempted = now + std::chrono::seconds(5), .error = "offline"}),
             "Token valid \xC2\xB7 expires in 10m 0s\nLast refresh: failed 0s ago \xE2\x80\x94 offline");
}
