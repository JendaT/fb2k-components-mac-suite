//
//  Accounts.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/Accounts.h"

JL_COMPONENT_BEGIN(scrobble)

Accounts::Accounts(const Account::Shared& shared, const std::function<std::shared_ptr<QueueFile>(const std::string& name)>& queueFile)
    : settings_(shared.settings), clock_(shared.clock), log_(shared.log) {
    for (const ServiceInfo& info : kServices) all_.push_back(std::make_unique<Account>(info, shared, queueFile(info.queueName())));
}

void Accounts::start() {
    for (const auto& account : all_) account->start();
}

void Accounts::stop() {
    for (const auto& account : all_) account->submitter.stop();
}

void Accounts::submit(const Track& track) {
    if (!settings_.get(Settings::kScrobbling)) return;
    for (const auto& account : all_) account->submitter.submit(track);
}

void Accounts::keepForNextStart(const Track& track) {
    if (!settings_.get(Settings::kScrobbling)) return;
    for (const auto& account : all_) account->submitter.keepForNextStart(track);
}

void Accounts::sendNowPlaying(const Track& track) {
    if (!track.isValid(wholeSeconds(clock_->wall()))) {
        log_->line("Now Playing: invalid track");
        return;
    }
    if (!settings_.get(Settings::kNowPlaying)) {
        log_->line("Now Playing: disabled in settings");
        return;
    }
    if (lastFm().isConnected()) nowPlayingChanged.notify(&track);
    for (const auto& account : all_) account->submitter.sendNowPlaying(track);
}

JL_COMPONENT_END
