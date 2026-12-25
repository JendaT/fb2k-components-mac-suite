#pragma once
// The account part of the preferences: from what the user presses, TIDAL's answers and the clock to the texts, colours
// and buttons. The text is compared with fixtures/account_scenarios.txt, recorded once from the Mac's page, and never
// changed to make a test pass.
//
// The Mac component's Tests/PrefsTests.mm runs the same scenarios on its own page.
#include "AuthScenarios.h"

JL_COMPONENT_BEGIN(tidal)
namespace account {

struct ButtonLook { std::string title; bool isEnabled = true; };

/// What isn't there is hidden.
struct PageLook {
    std::string name, status, statusColor;
    std::optional<std::string> token;
    std::string tokenColor;
    std::optional<std::string> kind, code;
    std::optional<ButtonLook> reconnect, browser, account;
    bool isStacked = false;  // the buttons, one above the other
    bool isBusy = false;
    struct Pasting { std::string pasted; bool isEnabled = true, isBusy = false; };
    std::optional<Pasting> pasting;
    std::optional<std::string> message;
};

enum class Button { Account, Browser, Reconnect, Finish, CancelBrowser };

/// On the sign-in of a rig.
class Page {
public:
    virtual ~Page() = default;
    virtual void open() = 0;
    virtual void close() = 0;
    virtual void press(Button button) = 0;
    virtual void paste(const std::string &text) = 0;
    /// What the page does every 15 s.
    virtual void tick() = 0;
    virtual PageLook look() = 0;
};

class User {
public:
    User(signin::Rig &r, Page &p) : rig(r), page(p), script{r} {}

    signin::Rig &rig;
    Page &page;
    signin::Script script;
    std::string written;

    void start() {
        script.start();
        page.open();
        look("the page opens");
    }
    void startSignedIn(const char *kind, int seconds) {
        script.keep(kind, seconds);
        start();
    }
    void press(Button button) {
        const char *const names[] = {"the account button", "the browser button", "Reconnect", "Finish", "Cancel"};
        page.press(button);
        look(std::string("press ") + names[static_cast<int>(button)] + ", at once");
        rig.runMain();
        look("then");
    }
    void paste(const std::string &text) {
        page.paste(text);
        look("paste");
    }
    void answer(int status, const std::string &body) {
        rig.answer(status, body);
        look("TIDAL answers " + std::to_string(status));
    }
    void breakOff() {
        rig.breakOff();
        look("no connection");
    }
    void pass(int seconds) {
        rig.pass(seconds);
        page.tick();
        look(std::to_string(seconds) + " s pass");
    }
    void look(const std::string &after) {
        written += "> " + after + "\n";
        // Of what is written down elsewhere, what the page did.
        for (const std::string &line : signin::linesOf(rig.written.substr(read_))) {
            for (const char *part : {" log I Reconnect", " log E Reconnect", " log E Auth failed", "  open ", "!!"}) {
                if (line.find(part) != std::string::npos) written += line + "\n";
            }
        }
        read_ = rig.written.size();
        const PageLook p = page.look();
        std::vector<std::string> lines = {p.name + " | " + p.status + (p.status.empty() ? "" : " (" + p.statusColor + ")") + (p.isBusy ? " | busy" : "")};
        if (p.token) {
            for (const std::string_view line : text::split(*p.token, "\n")) lines.push_back("token: " + std::string(line));
            lines.back() += " (" + p.tokenColor + ")";
        }
        if (p.kind) lines.push_back(*p.kind);
        if (p.code) lines.push_back("code " + *p.code);
        std::string buttons;
        for (const auto &b : {p.reconnect, p.browser, p.account}) {
            if (b) buttons += (buttons.empty() ? "" : p.isStacked ? " / " : " ") + ("[" + b->title + "]") + (b->isEnabled ? "" : " off");
        }
        lines.push_back(buttons.empty() ? "no buttons" : buttons);
        if (p.pasting) lines.push_back("paste: \"" + p.pasting->pasted + "\"" + (p.pasting->isEnabled ? "" : " off") + (p.pasting->isBusy ? " | busy" : ""));
        if (p.message) lines.push_back("! " + *p.message);
        if (lines == looked_) {
            written += "  the same\n";
            return;
        }
        for (const std::string &line : lines) written += "  " + line + "\n";
        looked_ = std::move(lines);
    }

private:
    std::size_t read_ = 0;
    std::vector<std::string> looked_;
};

struct Scenario { const char *name; void (*run)(User &user); };

inline const std::vector<Scenario> &scenarios() {
    using namespace signin;
    static const std::vector<Scenario> all = {
        {"device code",
         [](User &u) {
             u.start();
             u.press(Button::Account);
             u.answer(200, codeAnswer("A"));
             u.pass(5);
             u.answer(200, tokens("1", kAda));
             u.press(Button::Account);
         }},
        {"device code, cancelled",
         [](User &u) {
             u.start();
             u.press(Button::Account);
             u.press(Button::Account);
             u.press(Button::Account);
             u.answer(200, codeAnswer("A"));
             u.press(Button::Account);
         }},
        {"device code, no code",
         [](User &u) {
             u.start();
             u.press(Button::Account);
             u.answer(500, "");
             u.press(Button::Account);
             u.breakOff();
         }},
        {"browser",
         [](User &u) {
             u.start();
             u.press(Button::Browser);
             u.paste("nonsense");
             u.press(Button::Finish);
             u.paste(kPasted);
             u.press(Button::Finish);
             u.press(Button::Finish);
             u.answer(500, "");
             u.press(Button::Finish);
             u.answer(200, tokens("1", kBob));
         }},
        {"browser, rejected",
         [](User &u) {
             u.start();
             u.press(Button::Browser);
             u.paste(kPasted);
             u.press(Button::Finish);
             u.answer(400, kRejected);
             u.press(Button::Browser);
             u.paste("something");
             u.press(Button::CancelBrowser);
         }},
        {"browser that can't be opened",
         [](User &u) {
             u.start();
             u.rig.canOpen = false;
             u.press(Button::Browser);
             u.rig.canOpen = true;
             u.press(Button::Account);
             u.answer(200, codeAnswer("A"));
             u.press(Button::Browser);
         }},
        {"from the device code to the browser",
         [](User &u) {
             u.startSignedIn("device", 7265);
             u.press(Button::Browser);
             u.paste(kPasted);
             u.press(Button::Finish);
             u.answer(200, tokens("2", kAda));
             u.press(Button::Account);
         }},
        {"names",
         [](User &u) {
             u.script.keep("pkce", 3600);
             u.rig.details.erase("username");
             u.start();
             u.script.keep("pkce", 3600);
             u.rig.details.erase("username");
             u.rig.details.erase("user_id");
             u.rig.details.erase("country_code");
             u.start();
         }},
        {"the token's time",
         [](User &u) {
             u.startSignedIn("pkce", 3661);
             u.pass(1);
             u.pass(61);
             u.pass(3240);
             u.pass(60);
             u.pass(240);
             u.pass(59);
             u.pass(1);
             u.pass(3725);
         }},
        {"renewed",
         [](User &u) {
             u.startSignedIn("pkce", 400);
             u.pass(100);
             u.answer(200, tokens("1", kAda, 100000));
             u.pass(30);
             u.pass(90);
         }},
        {"reconnect",
         [](User &u) {
             u.startSignedIn("pkce", -30);
             u.breakOff();
             u.pass(15);
             u.press(Button::Reconnect);
             u.pass(15);
             u.answer(200, tokens("1", kAda));
         }},
        {"reconnect without a connection",
         [](User &u) {
             u.startSignedIn("pkce", -7300);
             u.breakOff();
             u.press(Button::Reconnect);
             u.breakOff();
             u.press(Button::Reconnect);
             u.answer(500, "");
         }},
        {"reconnect, rejected, with the browser",
         [](User &u) {
             u.startSignedIn("pkce", -30);
             u.breakOff();
             u.press(Button::Reconnect);
             u.answer(400, kRejected);
         }},
        {"reconnect, rejected, with a device code",
         [](User &u) {
             u.startSignedIn("device", -30);
             u.breakOff();
             u.press(Button::Reconnect);
             u.answer(400, kRejected);
             u.answer(500, "");
             u.press(Button::Account);
             u.answer(200, codeAnswer("A"));
         }},
        {"closed while it reconnects",
         [](User &u) {
             u.startSignedIn("device", -30);
             u.breakOff();
             u.press(Button::Reconnect);
             u.page.close();
             u.rig.answer(400, kRejected);
             u.page.open();
             u.look("the page opens again");
         }},
        {"closed while it signs in",
         [](User &u) {
             u.start();
             u.press(Button::Account);
             u.page.close();
             u.rig.answer(500, "");
             u.page.open();
             u.look("the page opens again");
             u.press(Button::Browser);
             u.paste(kPasted);
             u.press(Button::Finish);
             u.page.close();
             u.rig.answer(200, tokens("1", kAda));
             u.page.open();
             u.look("the page opens again");
         }},
        {"nothing that can be read",
         [](User &u) {
             u.script.keep("pkce", 3600);
             u.rig.isLocked = true;
             u.start();
         }},
    };
    return all;
}

/// All that a scenario shows, from the first look to the last.
inline std::string outcome(signin::Rig &rig, Page &page, const Scenario &scenario) {
    User user(rig, page);
    scenario.run(user);
    rig.runMain();
    user.look("at the end");
    page.close();
    return user.written;
}

}
JL_COMPONENT_END
