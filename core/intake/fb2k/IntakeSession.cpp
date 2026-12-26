//
//  IntakeSession.cpp
//  foo_jl_intake
//

#include "intake/fb2k/IntakeSession.h"

#include <SDK/foobar2000.h>

#include <atomic>
#include <utility>

#include "intake/IntakeActivityHub.h"
#include "intake/IntakeLog.h"
#include "intake/fb2k/IntakeConfig.h"
#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "intake/fb2k/IntakeFieldProvider.h"
#include "intake/fb2k/IntakeNativePath.h"
#include "intake/fb2k/IntakeStatusProvider.h"
#include "intake/fb2k/IntakeTagFlow.h"

JL_COMPONENT_BEGIN(intake)

namespace {

std::atomic<LogFile *> g_logFile{nullptr};  // null: the console alone. Leaked: any thread may still log

// Messages arrive "[intake] "-prefixed, from any thread.
void consoleBackend(LogLevel level, const char *message) {
    if (level == LogLevel::Error) {
        console::error(message);
    } else {
        console::info(message);
    }
    if (LogFile *file = g_logFile.load()) file->append(level, message);
}

class Parts final : public ServiceParts {
public:
    explicit Parts(const SessionHost &host) : host_(host) {}

    IntakeSettings settings() override { return config::load(); }
    void openLog(bool alsoToFile) override {
        if (alsoToFile) g_logFile = new LogFile(host_.logFile);
        setLogBackend(consoleBackend);
    }
    void closeLog() override { setLogBackend(nullptr); }

    void setDecorStats(bool on) override { providerSetStatsEnabled(on); }
    void startStatusLine() override { statusProviderStart(); }
    void startFields() override { fieldsStart(); }
    void stopFields() override { fieldsShutdown(); }
    void reseedFieldVolumes(const char *why) override { fieldsReseedVolumes(why); }
    bool forgetSlowVolumes(const char *why) override { return resetSlowVolumes(why); }
    void invalidateRows() override { providerInvalidateAll(); }
    void publish(std::shared_ptr<const IntakeView> view, bool invalidateAll, PublishReason reason) override {
        // B14: the n/m of running execute and resume runs, from the statuses
        // this view shows (nothing unless a run is tracked).
        activityHub().viewPublished(view);
        // B13: the title-formatting fields read every view too (swapped in on
        // the main thread, refreshed there when they changed).
        fieldsPublishView(view);
        providerPublish(view, invalidateAll, reason == PublishReason::Load);
        // The tag review flow, once the view is the current one: the open
        // window's status, re-reads waiting for a first view (main thread).
        tagFlowViewPublished(std::move(view));
    }

    void autoScanEnabled(bool on) override { host_.autoScan->setEnabled(on); }
    void autoScanEvents(const std::vector<AutoScanEvent> &events) override { host_.autoScan->sink(events); }
    void autoScanAfterLoad(const LoaderStatus &status) override { host_.autoScan->afterLoad(status); }
    void stopAutoScan() override { host_.autoScan->shutdown(); }

    void startRunScan() override { host_.startRunScan(); }
    void stopActions() override { host_.stopActions(); }
    void annotate(std::vector<IntakeRecord> &records, std::chrono::steady_clock::time_point statusStarted) override {
        host_.errors->apply(records, statusStarted);
    }
    void forgetRootErrors() override { host_.errors->clearAll(); }

private:
    const SessionHost &host_;
};

struct Session {
    const SessionHost host = sessionHost();
    Parts parts{host};
    IntakeService service{host.system, parts};
};

// Leaked on purpose: tasks may run after on_quit.
IntakeService &service() {
    static Session *session = new Session();
    return session->service;
}

class intake_initquit : public initquit {
public:
    void on_init() override { service().start(); }
    void on_quit() override { service().stop(); }
};

FB2K_SERVICE_FACTORY(intake_initquit);

} // anonymous namespace

void serviceReload(bool recheckVersion, std::function<void(const LoaderStatus &status)> finished) {
    service().reload(recheckVersion, std::move(finished));
}

void serviceRefreshAfterCommand(std::function<void(const LoaderStatus &status)> finished) {
    service().refreshAfterCommand(std::move(finished));
}

void serviceRelink() {
    service().relink();
}

std::string serviceStatusLine() {
    return service().statusLine();
}

LoaderStatus serviceStatus() {
    return service().status();
}

ServiceActionInfo serviceActionInfo() {
    return service().actionInfo();
}

bool serviceMutationConfig(CliConfig &out) {
    return service().mutationConfig(out);
}

const BundledCli &serviceBundledCli() {
    return service().bundledCli();
}

void serviceTestCli(std::function<void(bool ok, const std::string &text)> completion) {
    service().testCli(std::move(completion));
}

bool serviceSetupConfig(CliConfig &out, std::string &why) {
    return service().setupConfig(out, why);
}

void serviceDoctor(std::function<void(const ServiceDoctorResult &result)> completion) {
    service().doctor(std::move(completion));
}

JL_COMPONENT_END
