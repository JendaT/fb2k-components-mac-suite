//
//  PreferencesModel.h
//  foo_jl_scrobble_mac
//
//  What the preferences page shows and what its controls do, from its opening
//  until it is closed. Main thread.
//

#pragma once

#include "common/Input.h"
#include "scrobble/ConnectPrompt.h"
#include "scrobble/PreferencesPage.h"
#include "scrobble/Scrobbler.h"

JL_COMPONENT_BEGIN(scrobble)

class PreferencesModel {
public:
    /// What is to be drawn again. Never called before the constructor has returned.
    struct Host {
        std::function<void()> servicesChanged;      // service(): before the call that changed it returns
        std::function<void()> queueChanged;         // to call reloadPlays()
        AskConnect askConnect;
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

    // The services, by their number in kServices
    struct Service {
        bool checked = false, canCheck = false;     // the checkbox
        std::string status;                         // for its tooltip, too: it can be cut
        std::string button, spokenButton;           // spokenButton: for screen readers
        SharedBytes picture;                        // null: none is shown
    };
    Service service(std::size_t number) const;
    void switchService(std::size_t number, bool on);
    void pressServiceButton(std::size_t number);

    struct QueuedPlay {
        Account* account;
        Track track;
    };
    const std::vector<QueuedPlay>& plays() const { return plays_; }     // of all services, as of the last reloadPlays()
    /// The list as it is now. Returns the rows to select, for the same plays as the ones selected before.
    std::vector<std::size_t> reloadPlays(const std::vector<std::size_t>& selected);
    std::string cell(std::size_t row, QueueColumn::What column) const;
    /// Asks first. `rows` are in their order; without any nothing happens.
    void deletePlays(const std::vector<std::size_t>& rows);

private:
    Account& account(std::size_t number) const { return *scrobbler_.accounts.all()[number]; }

    Scrobbler& scrobbler_;
    std::shared_ptr<LocalCalendar> shortDates_;
    std::shared_ptr<Prompts> prompts_;
    Host host_;
    PreferencesPage page_ = preferencesPage();
    std::map<std::string, double, std::less<>> values_;
    std::vector<QueuedPlay> plays_;

    std::vector<ObserverList<>::Token> tokens_;
    LifeToken life_;
};

JL_COMPONENT_END
