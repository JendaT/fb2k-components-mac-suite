//
//  Accounts.h
//  foo_jl_scrobble_mac
//
//  Hands every play to all connected scrobbling services
//

#pragma once

#include "scrobble/Account.h"

JL_COMPONENT_BEGIN(scrobble)

class Accounts {
public:
    /// `queueFile` gets a service's ServiceInfo::queueName()
    Accounts(const Account::Shared& shared, const std::function<std::shared_ptr<QueueFile>(const std::string& name)>& queueFile);

    /// Every supported service, Last.fm first
    const std::vector<std::unique_ptr<Account>>& all() const { return all_; }
    /// The widget shows this one only
    Account& lastFm() { return *all_.front(); }

    /// The widget shows a track right away, before the server answers. Null: nothing is being played.
    ObserverList<const Track*> nowPlayingChanged;

    void start();
    /// Writes the queues before it returns
    void stop();

    void submit(const Track& track);
    /// Saves the play before it returns, for the next start. Any thread.
    void keepForNextStart(const Track& track);
    void sendNowPlaying(const Track& track);
    void clearNowPlaying() { nowPlayingChanged.notify(nullptr); }

private:
    ScrobbleSettings& settings_;
    std::shared_ptr<Clock> clock_;
    std::shared_ptr<Log> log_;
    std::vector<std::unique_ptr<Account>> all_;
};

JL_COMPONENT_END
