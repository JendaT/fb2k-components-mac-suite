//
//  InitQuit.cpp
//  foo_jl_scrobble_mac
//
//  Starts the scrobbler with foobar2000 and saves the queue when it quits
//

#include "common/Text.h"
#include "fb2k/SdkServices.h"
#include "scrobble/Scrobbler.h"

JL_COMPONENT_BEGIN(scrobble)
namespace {

class ScrobbleInitQuit : public initquit {
public:
    void on_init() override {
        fb2kx::guarded("[Scrobble] Exception in on_init", [] {
            Scrobbler& s = scrobbler();
            s.log->line("Last.fm Scrobbler initializing...");
            const auto word = [&](const BoolSetting& setting) { return std::string(s.settings.get(setting) ? "enabled" : "disabled"); };
            s.log->line("Scrobbling: " + word(Settings::kScrobbling) + ", Now Playing: " + word(Settings::kNowPlaying));
            s.accounts.start();
            std::vector<std::string> connected;
            for (const auto& account : s.accounts.all())
                if (account->isConnected()) connected.emplace_back(account->info().name);
            s.log->line(connected.empty() ? "No service connected - use Preferences to connect one" : "Connected: " + text::join(connected, ", "));
            s.log->line("Initialized successfully");
        });
    }

    void on_quit() override {
        fb2kx::guarded("[Scrobble] Exception in on_quit", [] {
            Scrobbler& s = scrobbler();
            s.log->line("Shutting down...");
            s.accounts.stop();
            s.log->line("Shut down complete");
        });
    }
};

FB2K_SERVICE_FACTORY(ScrobbleInitQuit);

} // namespace
JL_COMPONENT_END
