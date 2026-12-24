#include "Services.h"
#include "common/Path.h"
#include "fb2k/SdkServices.h"
JL_BEGIN
std::shared_ptr<Services> makeServices(const ServiceOptions& o) {
    const auto s = std::make_shared<Services>();
    s->clock = makeClock();
    s->executor = makeExecutor();
    s->files = makeFiles();
    s->processes = makeProcesses();
    if (o.http) s->http = makeHttpClient(*o.http);
    if (!o.secretService.empty()) {
        const std::string profile = core_api::get_profile_path();
        s->secrets = makeSecretStore(o.secretService, path::join(path::fromFb2k(profile).value_or(profile), "jl-secrets"));
    }
    s->settings = fb2kx::makeSettingsStore();
    s->log = fb2kx::makeConsoleLog(o.logPrefix.c_str());
    return s;
}
JL_END
