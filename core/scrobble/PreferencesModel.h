//
//  PreferencesModel.h
//  foo_jl_scrobble_mac
//
//  What the preferences page shows and what its controls do, from its opening
//  until it is closed. Main thread.
//

#pragma once

#include "common/Input.h"
#include "scrobble/PreferencesPage.h"
#include "scrobble/Scrobbler.h"

JL_COMPONENT_BEGIN(scrobble)

class PreferencesModel {
public:
    /// What is to be drawn again. Never called before the constructor has returned.
    struct Host {
        std::function<void()> accountChanged;       // account() and picture()
        std::function<void()> linesChanged;         // queueLine() and sessionLine()
        std::function<void()> queueChanged;         // plays(). The selection ends.
    };
    /// `shortDates` writes a short date and a short time
    PreferencesModel(Scrobbler& scrobbler, std::shared_ptr<LocalCalendar> shortDates, std::shared_ptr<Prompts> prompts, Host host);
    PreferencesModel(const PreferencesModel&) = delete;
    PreferencesModel& operator=(const PreferencesModel&) = delete;

    const PreferencesPage& page() const { return page_; }

    // The settings are read once, when the page opens: what changes elsewhere doesn't show. A colour is its ARGB as a number.
    double value(std::string_view key) const { return values_.find(key)->second; }
    bool isEnabled(std::string_view key) const;     // to be asked again after each change
    void change(std::string_view key, double value);

    struct Account {
        std::string name, status, button;
        bool buttonEnabled = true, busy = false;    // busy: the spinner turns
    };
    const Account& account() const { return account_; }
    const SharedBytes& picture() const { return scrobbler_.auth.picture(); }   // null: a placeholder
    void pressAccountButton();

    std::string queueLine() const;
    std::string sessionLine() const;

    const std::vector<Track>& plays() const { return plays_; }
    std::string cell(std::size_t row, QueueColumn::What column) const;
    /// Asks first. `rows` are in their order; without any nothing happens.
    void deletePlays(std::vector<std::size_t> rows);

private:
    void updateAccount();

    Scrobbler& scrobbler_;
    std::shared_ptr<LocalCalendar> shortDates_;
    std::shared_ptr<Prompts> prompts_;
    Host host_;
    PreferencesPage page_ = preferencesPage();
    std::map<std::string, double, std::less<>> values_;
    Account account_;
    std::vector<Track> plays_;

    ObserverList<>::Token accountToken_, stateToken_, queueToken_;
    LifeToken life_;
};

JL_COMPONENT_END
