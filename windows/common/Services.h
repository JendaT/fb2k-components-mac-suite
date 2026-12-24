#pragma once
#include "common/Services.h"
JL_BEGIN
std::shared_ptr<Clock> makeClock();
std::shared_ptr<Executor> makeExecutor();                          // call it on the main thread, which has to run a message loop
std::shared_ptr<Files> makeFiles();
std::shared_ptr<Processes> makeProcesses();
std::shared_ptr<HttpClient> makeHttpClient(const HttpClientOptions& options = {});
std::shared_ptr<SecretStore> makeSecretStore(std::string service, std::string folder);   // in the profile, made when needed
JL_END
