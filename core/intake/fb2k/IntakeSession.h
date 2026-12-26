//
//  IntakeSession.h
//  foo_jl_intake
//
//  The session in foobar2000: an initquit that starts and stops the
//  component's service (IntakeService), wired to the provider, the fields,
//  the status line, the tag flow, the settings store and the console; and
//  what the rest of the component asks of that service. Each function does
//  what the service's function of that name says.
//
//  Nothing here runs while the component loads. Main thread only.
//

#pragma once

#include <functional>
#include <string>

#include "common/Base.h"
#include "intake/IntakeAutoScanDriver.h"
#include "intake/IntakeLogFile.h"
#include "intake/IntakeRootErrors.h"
#include "intake/IntakeService.h"

JL_COMPONENT_BEGIN(intake)

// The system and the parts that the component's code for each system has.
struct SessionHost {
    ServiceSystem system;
    LogFilePlace logFile;  // hidden option log_file
    // All of these for good.
    AutoScanDriver *autoScan = nullptr;
    RootErrorStore *errors = nullptr;     // of failed commands, by root
    std::function<void()> startRunScan;  // the actions: runs an earlier session left
    std::function<void()> stopActions;
};

// From the component's code for each system; asked once, on the main thread.
SessionHost sessionHost();

void serviceReload(bool recheckVersion, std::function<void(const LoaderStatus &status)> finished = nullptr);
void serviceRefreshAfterCommand(std::function<void(const LoaderStatus &status)> finished = nullptr);
void serviceRelink();
std::string serviceStatusLine();
LoaderStatus serviceStatus();
ServiceActionInfo serviceActionInfo();
bool serviceMutationConfig(CliConfig &out);
const BundledCli &serviceBundledCli();
void serviceTestCli(std::function<void(bool ok, const std::string &text)> completion);
bool serviceSetupConfig(CliConfig &out, std::string &why);
void serviceDoctor(std::function<void(const ServiceDoctorResult &result)> completion);

JL_COMPONENT_END
