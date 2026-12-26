//
//  AccountPanel.cpp
//

#include "tidal/AccountPanel.h"

#include "tidal/PreferencesText.h"
#include "tidal/TidalLog.h"

JL_COMPONENT_BEGIN(tidal)

using Tone = AccountView::Tone;

static constexpr char kDeviceButton[] = "Sign in with device code (AAC only)";
static constexpr char kBrowserButton[] = "Sign in with browser (FLAC)";

// MARK: - The token

static double secondsBetween(WallTime from, WallTime to) { return std::chrono::duration<double>(to - from).count(); }

static std::string durationText(double seconds) {
    const auto s = static_cast<std::int64_t>(seconds < 0 ? 0 : seconds);
    const std::int64_t hours = s / 3600, minutes = s % 3600 / 60;
    if (hours > 0) return std::to_string(hours) + "h " + std::to_string(minutes) + "m";
    if (minutes > 0) return std::to_string(minutes) + "m " + std::to_string(s % 60) + "s";
    return std::to_string(s) + "s";
}

std::string tokenText(const Session &session, const RefreshOutcome &last, WallTime now) {
    const double left = secondsBetween(now, session.expiry);
    std::string text = left <= 0 ? "Token expired " + durationText(-left) + " ago \xE2\x80\x94 playback will fail until reconnect"
                     : left < kTokenRefreshBuffer ? "Token expires in " + durationText(left) + " \xE2\x80\x94 refreshing soon"
                                                  : "Token valid \xC2\xB7 expires in " + durationText(left);
    if (!last.attempted) return text;
    const std::string ago = durationText(secondsBetween(*last.attempted, now)) + " ago";
    return text + "\nLast refresh: " + (last.error ? "failed " + ago + " \xE2\x80\x94 " + *last.error : "ok " + ago);
}

// MARK: - What is shown

/// Browser sign-in first, device code as the AAC-only fallback. While a browser
/// sign-in is pending its panel is the way forward, so both are hidden (the
/// panel's Cancel brings them back).
static void offerSignIn(AccountView &view) {
    view.isStacked = true;
    if (view.isPasting) return;
    view.browser = {kBrowserButton};
    view.account = {kDeviceButton};
}

static void showSignedIn(AccountView &view, const Session *session, const RefreshOutcome &last, WallTime now) {
    const auto text = [](const std::optional<std::string> &s) { return s.value_or(""); };
    const std::string userId = session ? text(session->userId) : "", country = session ? text(session->countryCode) : "";
    view.name = session ? text(session->username) : "";
    if (view.name.empty()) view.name = userId.empty() ? "Tidal User" : "User " + userId;

    const bool isExpired = session && session->isExpired(now);
    view.status = "Signed in" + (country.empty() ? "" : " [" + country + "]") + (isExpired ? " \xE2\x80\x94 Token expired" : "");
    view.statusTone = isExpired ? Tone::Alarm : Tone::Normal;
    if (isExpired) view.reconnect = {prefs::kReconnect};
    view.token = session ? tokenText(*session, last, now) : "";
    view.tokenTone = isExpired ? Tone::Alarm : session && session->needsRefresh(now) ? Tone::Warning : Tone::Faint;

    const bool isBrowsers = session && session->clientKind == ClientKind::Pkce;
    view.kind = isBrowsers ? "Sign-in type: Browser (FLAC)" : "Sign-in type: Device code (AAC only)";
    // The device-code session stays until the browser one is stored.
    if (!isBrowsers && !view.isPasting) view.browser = {"Switch to browser sign-in"};
    view.account = {"Disconnect"};
}

static AccountView viewOf(const AuthFlow &flow, WallTime now) {
    AccountView view{.isPasting = flow.isBrowserPending(), .isExchanging = flow.isExchanging()};
    if (!flow.browserMessage().value_or("").empty()) view.message = flow.browserMessage();

    switch (flow.state()) {
        case AuthState::Idle:
            view.name = "Not signed in";
            view.status = "Sign in to play Tidal music";
            offerSignIn(view);
            break;
        case AuthState::RequestingDeviceCode:
        case AuthState::ExchangingToken:
            view.name = flow.state() == AuthState::ExchangingToken ? "Completing..." : "Connecting...";
            view.account = {kDeviceButton, false};
            view.isBusy = true;
            break;
        case AuthState::WaitingForApproval:
            view.name = "Enter code at link.tidal.com:";
            view.userCode = flow.userCode().value_or("");
            view.account = {"Cancel"};
            view.isBusy = true;
            break;
        case AuthState::Authenticated: showSignedIn(view, flow.session().get(), flow.lastRefresh(), now); break;
        case AuthState::Cancelled:
            view.name = "Cancelled";
            view.status = "Authentication cancelled";
            offerSignIn(view);
            break;
        case AuthState::Error:
            view.name = "Error";
            view.status = flow.errorMessage().value_or("Authentication failed");
            view.statusTone = Tone::Bad;
            // Both sign-in buttons, not one "Try Again": a retry is an explicit
            // choice of flow, never a silent drop to the device code.
            offerSignIn(view);
            break;
    }
    return view;
}

AccountPanel::AccountPanel(std::shared_ptr<AuthFlow> flow, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, Host host)
    : flow_(std::move(flow)), executor_(std::move(executor)), clock_(std::move(clock)), host_(std::move(host)), view_(viewOf(*flow_, clock_->wall())) {
    changed_ = flow_->changed.add([this] { update(); });
}

void AccountPanel::update() {
    view_ = viewOf(*flow_, clock_->wall());
    host_.show();
}

// MARK: - The buttons

void AccountPanel::pressAccount() {
    switch (flow_->state()) {
        case AuthState::Authenticated: flow_->signOut(); break;
        case AuthState::WaitingForApproval:
        case AuthState::RequestingDeviceCode: flow_->cancel(); break;
        default:
            flow_->start([](const std::optional<Failure> &failure) {
                if (failure) logError(("Auth failed: " + failure->message).c_str());
            });
    }
}

void AccountPanel::pressReconnect() {
    view_.reconnect = {prefs::kReconnect, false};
    view_.status = "Reconnecting...";
    view_.statusTone = Tone::Normal;
    view_.isBusy = true;
    host_.show();

    logInfo("Reconnect: starting token refresh");
    flow_->refresh(true, [executor = executor_, done = life_.guard([this](bool succeeded) { reconnected(succeeded); })](bool succeeded) {
        executor->postMain([done, succeeded]() mutable { done(succeeded); });
    });
}

void AccountPanel::reconnected(bool succeeded) {
    if (succeeded) {
        logInfo("Reconnect: token refreshed successfully");
        // The state was Authenticated before, so `changed` says nothing.
        return update();
    }

    // The outage that makes the user click Reconnect is usually the same outage
    // that makes the refresh fail, so wiping the session here would turn a
    // self-healing state into a full re-pairing, on a network that can't
    // complete a device flow either. Only a rejected grant is worth discarding
    // the tokens for.
    const RefreshOutcome last = flow_->lastRefresh();
    if (!last.wasTerminal) {
        logInfo(("Reconnect: refresh failed transiently (" + last.error.value_or("unknown error") + "); keeping the session").c_str());
        return update();
    }

    // A browser session signs in with the browser again; dropping it to the
    // device code would silently cap it at AAC.
    const auto rejected = flow_->session();
    if (rejected && rejected->clientKind == ClientKind::Pkce) {
        logInfo("Reconnect: refresh token rejected, starting the browser sign-in");
        flow_->signOut();
        flow_->beginBrowser();
        return update();
    }

    logInfo("Reconnect: refresh token rejected, starting full OAuth flow");
    flow_->signOut();
    flow_->start([executor = executor_, done = life_.guard([this](const std::optional<Failure> &failure) {
                      logError(("Reconnect auth failed: " + failure->message).c_str());
                      update();
                  })](const std::optional<Failure> &failure) {
        if (failure) executor->postMain([done, failure]() mutable { done(failure); });
    });
}

bool AccountPanel::pressBrowser() {
    host_.clearPasted();
    const bool isOpen = flow_->beginBrowser();
    update();
    return isOpen;
}

void AccountPanel::finishBrowser(std::string pasted) {
    if (!flow_->isBrowserPending() || flow_->isExchanging()) return;
    flow_->finishBrowser(std::move(pasted), life_.guard([this](bool succeeded, const OptionalText &) {
        if (succeeded) host_.clearPasted();
        update();
    }));
    update();
}

void AccountPanel::cancelBrowser() {
    host_.clearPasted();
    flow_->cancelBrowser();
    update();
}

JL_COMPONENT_END
