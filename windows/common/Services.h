#pragma once
#include "common/Services.h"
JL_BEGIN
std::shared_ptr<Clock> makeClock();
std::shared_ptr<Executor> makeExecutor();                          // call it on the main thread, which has to run a message loop
std::shared_ptr<Files> makeFiles();
std::shared_ptr<Processes> makeProcesses();
std::shared_ptr<HttpClient> makeHttpClient(const HttpClientOptions& options = {});
std::shared_ptr<SecretStore> makeSecretStore(std::string service, std::string folder);   // in the profile, made when needed

struct ServiceOptions {
    std::string logPrefix;                                         // "[Vectorscope]"
    std::optional<HttpClientOptions> http = {};                    // none: no client
    std::string secretService = {};                                // empty: no store. The files are in the profile's folder "jl-secrets"
};
// For the component's Main, once, on the main thread. What has no adapter yet is null: calendar, folders, volumes, watchers,
// reachability, images, text, prompts.
std::shared_ptr<Services> makeServices(const ServiceOptions& options);
JL_END
