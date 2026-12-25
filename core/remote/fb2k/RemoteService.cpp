//
//  RemoteService.cpp
//

#include "remote/fb2k/RemoteService.h"

#include "common/Codec.h"
#include "fb2k/SdkServices.h"
#include "remote/PlayerApi.h"
#include "remote/fb2k/SdkPlayer.h"

JL_COMPONENT_BEGIN(remote)

namespace {

struct Service {
    std::shared_ptr<RemoteSettings> settings;
    std::unique_ptr<HttpServer> server;

    Service() : settings(std::make_shared<RemoteSettings>(fb2kx::makeSettingsStore(), randomBytes)) {
        RemotePlatform platform = makeRemotePlatform();
        server = std::make_unique<HttpServer>(HttpServer::Parts{
            std::move(platform.executor), std::move(platform.network), settings, fb2kx::makeConsoleLog("[Remote]"),
            std::move(platform.page),
            [player = std::shared_ptr<Player>(makeSdkPlayer())](Route route, const Request& request) {
                return execute(route, request, *player);
            }});
    }
};

// Never destroyed: on_quit shuts the server down, and later the SDK that the player holds on to is gone.
Service& service() {
    static Service* const instance = new Service;
    return *instance;
}

class remote_initquit : public initquit {
public:
    void on_init() override { remoteServer().apply(); }
    void on_quit() override { remoteServer().shutdown(); }
};

FB2K_SERVICE_FACTORY(remote_initquit);

} // namespace

HttpServer& remoteServer() { return *service().server; }
RemoteSettings& remoteSettings() { return *service().settings; }

JL_COMPONENT_END
