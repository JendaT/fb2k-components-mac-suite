#include "scrobble/PreferencesModel.h"

#include <algorithm>
#include <set>

JL_COMPONENT_BEGIN(scrobble)

static constexpr BoolSetting kScrobblingSwitches[] = {Settings::kScrobbling, Settings::kNowPlaying, Settings::kLibraryOnly, Settings::kDynamicSources};

PreferencesModel::PreferencesModel(Scrobbler& scrobbler, std::shared_ptr<LocalCalendar> shortDates, std::shared_ptr<Prompts> prompts, Host host)
    : scrobbler_(scrobbler), shortDates_(std::move(shortDates)), prompts_(std::move(prompts)), host_(std::move(host)) {
    for (const PlacedRow& placed : page_.rows)
        if (!placed.row.key.empty()) values_[placed.row.key] = storedSetting(placed.row, scrobbler_.settings.store());
    reloadPlays({});

    for (const auto& account : scrobbler_.accounts.all()) {
        tokens_.push_back(account->changed.add([this] { host_.servicesChanged(); }));
        tokens_.push_back(account->queue.changed.add([this] {
            // Not at once: whoever tells is in the middle of something
            scrobbler_.executor->postMain(life_.guard([this] {
                host_.servicesChanged();
                host_.queueChanged();
            }));
        }));
    }
}

// MARK: Settings

// The row's own rule asks the store, which may have changed since the page opened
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
    scrobbler_.settingStored(key);
}

// MARK: Services

PreferencesModel::Service PreferencesModel::service(std::size_t number) const {
    const Account& a = account(number);
    Service s;
    s.canCheck = a.isConnected() || a.needsSignIn();
    s.checked = s.canCheck && a.isEnabled();
    s.status = a.statusText();
    s.button = a.isSigningIn() ? "Cancel" : a.needsSignIn() ? "Reconnect..." : a.isConnected() ? "Disconnect" : "Connect...";
    s.spokenButton = s.button + " " + a.info().name;
    if (a.auth()) s.picture = a.auth()->picture();
    return s;
}

void PreferencesModel::switchService(std::size_t number, bool on) { account(number).setEnabled(on); }

void PreferencesModel::pressServiceButton(std::size_t number) {
    Account& a = account(number);
    if (a.isSigningIn()) a.cancelSignIn();
    else if (a.isConnected()) disconnectService(a, *prompts_);
    else connectService(a, host_.askConnect, prompts_, scrobbler_.executor);
}

// MARK: Queue

std::vector<std::size_t> PreferencesModel::reloadPlays(const std::vector<std::size_t>& selected) {
    std::set<std::pair<const Account*, std::string>> chosen;
    for (const std::size_t row : selected)
        if (row < plays_.size()) chosen.emplace(plays_[row].account, plays_[row].track.submissionId);

    std::vector<std::size_t> selection;
    plays_.clear();
    for (const auto& account : scrobbler_.accounts.all()) {
        for (Track& track : account->queue.pending()) {
            if (chosen.contains({account.get(), track.submissionId})) selection.push_back(plays_.size());
            plays_.push_back({account.get(), std::move(track)});
        }
    }
    return selection;
}

std::string PreferencesModel::cell(std::size_t row, QueueColumn::What column) const {
    if (row >= plays_.size()) return {};
    const Track& play = plays_[row].track;
    switch (column) {
        case QueueColumn::What::Service: return plays_[row].account->info().name;
        case QueueColumn::What::Artist: return play.artist;
        case QueueColumn::What::Title: return play.title;
        case QueueColumn::What::Album: return play.album.value_or("");
        case QueueColumn::What::Date: return play.timestamp > 0 ? shortDates_->displayDate(WallTime(std::chrono::seconds(play.timestamp))) : "";
    }
    return {};
}

void PreferencesModel::deletePlays(const std::vector<std::size_t>& rows) {
    // By the plays, not the rows: until the answer comes the list can be another one
    std::vector<std::pair<Account*, std::string>> chosen;
    for (const std::size_t row : rows)
        if (row < plays_.size()) chosen.emplace_back(plays_[row].account, plays_[row].track.submissionId);
    if (chosen.empty()) return;
    Prompt question;
    question.title = rows.size() == 1 ? "Delete \"" + plays_[rows.front()].track.displayText() + "\" from the scrobble queue?"
                                      : "Delete " + std::to_string(rows.size()) + " tracks from the scrobble queue?";
    question.message = "They will not be sent to the service they are queued for.";
    question.buttons = {"Delete", "Cancel"};
    question.cancel = 1;
    question.warning = true;
    prompts_->ask(std::move(question), [chosen = std::move(chosen)](int button) {
        if (button != 0) return;
        for (const auto& [account, id] : chosen) account->queue.remove({id});
    });
}

JL_COMPONENT_END
