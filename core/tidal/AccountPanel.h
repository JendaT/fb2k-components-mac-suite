//
//  AccountPanel.h
//
//  The account part of the preferences: who is signed in, for how long, and
//  the buttons for signing in and out
//

#pragma once

#include "tidal/AuthFlow.h"

JL_COMPONENT_BEGIN(tidal)

/// Parts that are missing are hidden and take no room.
struct AccountView {
    enum class Tone { Normal, Faint, Bad, Warning, Alarm };  // secondary, tertiary, red, yellow, orange
    struct Button {
        std::string title;
        bool isEnabled = true;
    };
    std::string name;
    std::string status;
    Tone statusTone = Tone::Normal;
    /// One line or two.
    std::optional<std::string> token;
    Tone tokenTone = Tone::Faint;
    std::optional<std::string> kind;
    std::optional<std::string> userCode;
    bool isBusy = false;
    std::optional<Button> reconnect, browser, account;
    /// The buttons one above the other: side by side their titles are wider than
    /// the page.
    bool isStacked = false;
    /// The field for the address, with its two buttons.
    bool isPasting = false;
    bool isExchanging = false;  // the field and Finish are off
    std::optional<std::string> message;  // why the last step in the browser failed
};

/// For what `session` says; `last` is the refresh before. Two lines after one.
std::string tokenText(const Session &session, const RefreshOutcome &last, WallTime now);

inline constexpr Millis kAccountUpdateInterval{15'000};

/// Main thread. Answers that come after it has gone change nothing.
class AccountPanel {
public:
    struct Host {
        /// view() is another one.
        Task show;
        Task clearPasted;
    };
    AccountPanel(std::shared_ptr<AuthFlow> flow, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, Host host);
    AccountPanel(const AccountPanel &) = delete;
    AccountPanel &operator=(const AccountPanel &) = delete;

    const AccountView &view() const { return view_; }
    /// Also every kAccountUpdateInterval while the page is visible: times pass.
    void update();

    // MARK: The buttons
    void pressAccount();
    void pressReconnect();
    /// Whether the browser opened: the field for the address takes the focus.
    bool pressBrowser();
    void finishBrowser(std::string pasted);
    void cancelBrowser();

private:
    void reconnected(bool succeeded);

    const std::shared_ptr<AuthFlow> flow_;
    const std::shared_ptr<Executor> executor_;
    const std::shared_ptr<Clock> clock_;
    const Host host_;
    AccountView view_;
    ObserverList<>::Token changed_;
    LifeToken life_;
};

JL_COMPONENT_END
