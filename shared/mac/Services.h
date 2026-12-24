#pragma once
#include "common/Services.h"
JL_BEGIN
std::shared_ptr<Clock> makeClock();
std::shared_ptr<Executor> makeExecutor();
std::shared_ptr<Files> makeFiles();
std::shared_ptr<Processes> makeProcesses();
std::shared_ptr<HttpClient> makeHttpClient(const HttpClientOptions& options = {});
std::shared_ptr<SecretStore> makeSecretStore(std::string service);  // the service as the Keychain shows it: a component keeps the one it has
JL_END
