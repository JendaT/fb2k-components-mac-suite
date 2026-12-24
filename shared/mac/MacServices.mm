#include "Bridge.h"
#include "Services.h"
#include "fb2k/SdkServices.h"
JL_BEGIN
std::shared_ptr<Services> makeServices(const ServiceOptions& o) {
    fb2kx::setForeignCatch(catchObjc);
    const auto s = std::make_shared<Services>();
    s->clock = makeClock();
    s->executor = makeExecutor();
    s->files = makeFiles();
    s->processes = makeProcesses();
    if (o.http) s->http = makeHttpClient(*o.http);
    if (!o.secretService.empty()) s->secrets = makeSecretStore(o.secretService);
    s->settings = fb2kx::makeSettingsStore();
    s->log = fb2kx::makeConsoleLog(o.logPrefix.c_str());
    return s;
}
JL_END
