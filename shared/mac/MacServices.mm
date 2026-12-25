#include "Bridge.h"
#include "Services.h"
#include "common/Path.h"
#include "fb2k/SdkServices.h"
JL_BEGIN
std::shared_ptr<Services> makeServices(const ServiceOptions& o) {
    fb2kx::setForeignCatch(catchObjc);
    const auto s = std::make_shared<Services>();
    s->clock = makeClock();
    s->executor = makeExecutor();
    s->calendar = makeCalendar(o.dates);
    s->files = makeFiles();
    s->folders = makeFolders(path::fromFb2k(core_api::get_profile_path()).value_or(std::string()));
    s->volumes = makeVolumes();
    s->watchers = makeFolderWatchers(s->executor);
    s->reachability = makeReachability(s->executor);
    s->processes = makeProcesses();
    if (o.http) s->http = makeHttpClient(*o.http);
    if (!o.secretService.empty()) s->secrets = makeSecretStore(o.secretService);
    s->images = makeImageCodec();
    s->text = makeTextMeasurer(o.tailCut);
    s->prompts = makePrompts(o.prompts);
    s->settings = fb2kx::makeSettingsStore();
    s->log = fb2kx::makeConsoleLog(o.logPrefix.c_str());
    return s;
}
JL_END
