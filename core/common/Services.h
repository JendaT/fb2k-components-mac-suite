#pragma once
#include "common/Drawing.h"
#include "common/Executor.h"
#include "common/Files.h"
#include "common/Http.h"
#include "common/Input.h"
#include "common/Log.h"
#include "common/Process.h"
#include "common/Settings.h"
JL_BEGIN
// Made once in the component's Main. Each class takes the few it needs in its constructor, not this struct.
struct Services {
    std::shared_ptr<Clock> clock; std::shared_ptr<LocalCalendar> calendar; std::shared_ptr<Executor> executor;
    std::shared_ptr<Files> files; std::shared_ptr<Folders> folders; std::shared_ptr<Volumes> volumes; std::shared_ptr<FolderWatchers> watchers;
    std::shared_ptr<HttpClient> http; std::shared_ptr<Reachability> reachability; std::shared_ptr<Processes> processes;
    std::shared_ptr<SettingsStore> settings; std::shared_ptr<SecretStore> secrets;
    std::shared_ptr<ImageCodec> images; std::shared_ptr<TextMeasurer> text; std::shared_ptr<Prompts> prompts; std::shared_ptr<Log> log;
};
JL_END
