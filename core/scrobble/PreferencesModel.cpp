#include "scrobble/PreferencesModel.h"

#include <algorithm>

JL_COMPONENT_BEGIN(scrobble)

static constexpr BoolSetting kScrobblingSwitches[] = {Settings::kScrobbling, Settings::kNowPlaying, Settings::kLibraryOnly, Settings::kDynamicSources};

PreferencesModel::PreferencesModel(Scrobbler& scrobbler, std::shared_ptr<LocalCalendar> shortDates, std::shared_ptr<Prompts> prompts, Host host)
    : scrobbler_(scrobbler), shortDates_(std::move(shortDates)), prompts_(std::move(prompts)), host_(std::move(host)), plays_(scrobbler.queue.pending()) {
    for (const PlacedRow& placed : page_.rows)
        if (!placed.row.key.empty()) values_[placed.row.key] = storedSetting(placed.row, scrobbler_.settings.store());
    account_.button = "Sign In with Last.fm";
    updateAccount();

    // Not at once: whoever tells is in the middle of something
    const auto later = [this](auto f) { return [this, f] { scrobbler_.executor->postMain(life_.guard(f)); }; };
    accountToken_ = scrobbler_.auth.changed.add(later([this] {
        updateAccount();
        host_.accountChanged();
    }));
    stateToken_ = scrobbler_.submitter.stateChanged.add(later([this] { host_.linesChanged(); }));
    queueToken_ = scrobbler_.queue.changed.add(later([this] {
        plays_ = scrobbler_.queue.pending();
        host_.linesChanged();
        host_.queueChanged();
    }));
}

// MARK: Settings

bool PreferencesModel::isEnabled(std::string_view key) const {
    return key != Settings::kBackgroundColor.key || value(Settings::kGlassBackground.key) == 0;
}

void PreferencesModel::change(std::string_view key, double value) {
    const auto placed = std::ranges::find(page_.rows, key, [](const PlacedRow& p) -> std::string_view { return p.row.key; });
    if (placed == page_.rows.end() || !changeSetting(placed->row, scrobbler_.settings.store(), value)) return;
    values_.find(key)->second = value;
    // One of these stores them all, as they show
    const auto isKey = [key](const BoolSetting& s) { return key == s.key; };
    if (std::ranges::any_of(kScrobblingSwitches, isKey))
        for (const BoolSetting& s : kScrobblingSwitches) scrobbler_.settings.set(s, this->value(s.key) != 0);
    if (std::ranges::any_of(Settings::kShownAtOnce, [key](const char* one) { return key == one; })) scrobbler_.settingChanged.notify(key);
}

// MARK: Account

void PreferencesModel::updateAccount() {
    const AuthFlow& auth = scrobbler_.auth;
    Account& a = account_;
    a.buttonEnabled = true;
    a.busy = false;
    switch (auth.state()) {
        case AuthState::NotAuthenticated:
            a.name = "Not signed in";
            a.status = "Sign in to scrobble";
            a.button = "Sign In with Last.fm";
            break;
        case AuthState::RequestingToken:
        case AuthState::ExchangingToken:
            a.name = "Connecting...";
            a.status = "";
            a.buttonEnabled = false;                // with the words it had
            a.busy = true;
            break;
        case AuthState::WaitingForApproval:
            a.name = "Waiting...";
            a.status = "Approve in browser";
            a.button = "Cancel";
            a.busy = true;
            break;
        case AuthState::Authenticated:
            a.name = auth.session() ? auth.session()->username : "";
            a.status = "Signed in";
            a.button = "Sign Out";
            break;
        case AuthState::Error:
            a.name = "Error";
            a.status = auth.errorMessage().value_or("Authentication failed");
            a.button = "Try Again";
            break;
    }
}

void PreferencesModel::pressAccountButton() {
    AuthFlow& auth = scrobbler_.auth;
    if (auth.state() == AuthState::Authenticated) auth.signOut();
    else if (auth.state() == AuthState::WaitingForApproval) auth.cancel();
    else auth.start(nullptr);
}

// MARK: Queue

std::string PreferencesModel::queueLine() const {
    const std::size_t inFlight = scrobbler_.queue.inFlightCount();
    return "Queue: " + std::to_string(scrobbler_.queue.pendingCount()) + " pending" + (inFlight > 0 ? ", " + std::to_string(inFlight) + " submitting" : "");
}

std::string PreferencesModel::sessionLine() const { return "Session: " + std::to_string(scrobbler_.submitter.sessionCount()) + " scrobbled"; }

std::string PreferencesModel::cell(std::size_t row, QueueColumn::What column) const {
    if (row >= plays_.size()) return {};
    const Track& play = plays_[row];
    switch (column) {
        case QueueColumn::What::Artist: return play.artist;
        case QueueColumn::What::Title: return play.title;
        case QueueColumn::What::Album: return play.album.value_or("");
        case QueueColumn::What::Date: return play.timestamp > 0 ? shortDates_->displayDate(WallTime(std::chrono::seconds(play.timestamp))) : "";
    }
    return {};
}

void PreferencesModel::deletePlays(std::vector<std::size_t> rows) {
    if (rows.empty() || rows.front() >= plays_.size()) return;
    Prompt question;
    question.title = rows.size() == 1 ? "Delete \"" + plays_[rows.front()].displayText() + "\" from the scrobble queue?"
                                      : "Delete " + std::to_string(rows.size()) + " tracks from the scrobble queue?";
    question.message = "These tracks will not be scrobbled to Last.fm.";
    question.buttons = {"Delete", "Cancel"};
    question.cancel = 1;
    question.warning = true;
    prompts_->ask(std::move(question), life_.guard([this, rows = std::move(rows)](int button) {
        if (button != 0) return;
        std::set<std::string> ids;
        for (const std::size_t row : rows)          // by now the list can be another one
            if (row < plays_.size()) ids.insert(plays_[row].submissionId);
        scrobbler_.queue.remove(ids);
    }));
}

JL_COMPONENT_END
