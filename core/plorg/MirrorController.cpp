//
//  MirrorController.cpp
//  foo_plorg
//

#include "plorg/MirrorController.h"

#include "common/Text.h"
#include "plorg/PlorgSettings.h"

#include <algorithm>
#include <chrono>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

constexpr Millis kRescanInterval = std::chrono::minutes(15), kRescanTolerance = std::chrono::minutes(1);

bool samePrefixes(const std::vector<MirrorPrefix> &a, const std::vector<MirrorPrefix> &b) {
    return std::ranges::equal(a, b, {}, &MirrorPrefix::raw, &MirrorPrefix::raw);
}

} // namespace

std::shared_ptr<const MirrorSnapshot> MirrorSnapshotHolder::current() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return current_;
}

void MirrorSnapshotHolder::set(std::shared_ptr<const MirrorSnapshot> snapshot) {
    std::lock_guard<std::mutex> lock(mutex_);
    current_.swap(snapshot);  // the old one goes after the lock: parameters outlive locals
}

bool isValidShareFolder(std::string_view setting, const std::string &home, path::Style style) {
    const std::string folder(text::trim(setting));
    return folder.empty() || !normalizeFolderSetting(folder, home, style).empty();
}

MirrorController::MirrorController(Services services)
    : services_(std::move(services)),
      lane_(services_.executor->makeLane("com.foobar2000.plorg.mirror-scan", Priority::Default)) {}

void MirrorController::start() {
    if (std::exchange(started_, true)) return;

    // Once: a setup from before the Mirror SSD checkbox that has an SSD chosen
    // stays on. From then on the stored value decides.
    if (services_.settings->getInt(settings::kMirrorEnabled, -1) < 0 &&
        !textSetting(*services_.settings, settings::kMirrorVolumeUUID).empty()) {
        services_.settings->setInt(settings::kMirrorEnabled, 1);
    }

    loadSettings();
    rebuildPrefixes();
    services_.host->startWatching();
    probe();
    if (mountPath_.empty()) publish();  // connected: the probe did
}

void MirrorController::stop() {
    if (!started_ || std::exchange(stopped_, true)) return;
    cancel_.cancel();
    services_.host->stopWatching();
    timer_.reset();
}

// --- Settings

void MirrorController::loadSettings() {
    // Unticked: as if there was no SSD, so that settingsChanged drops the
    // connection and the index. The saved one is kept for the next time.
    SettingsStore &store = *services_.settings;
    uuid_ = mirrorEnabled(store) ? text::upper(textSetting(store, settings::kMirrorVolumeUUID)) : "";
    name_ = textSetting(store, settings::kMirrorVolumeName);
    subfolder_.clear();
    subfolderValid_ = normalizeSubfolder(textSetting(store, settings::kMirrorSubfolder), subfolder_, services_.style);
    if (!subfolderValid_) subfolder_.clear();
    shareFolder_ = normalizeFolderSetting(textSetting(store, settings::kMirrorShareFolder), services_.home, services_.style);
}

// The share folder, and where it leads if it is a link. True when they changed.
bool MirrorController::rebuildPrefixes() {
    std::vector<MirrorPrefix> prefixes;
    MirrorPrefix share, alias;
    if (!shareFolder_.empty() && makePrefix(shareFolder_, share, services_.style)) {
        prefixes.push_back(share);
        const std::string target = services_.host->linkTarget(shareFolder_);
        if (!target.empty() && makePrefix(target, alias, services_.style) && alias.raw != share.raw) prefixes.push_back(alias);
    }
    if (samePrefixes(prefixes, prefixes_)) return false;
    prefixes_ = std::move(prefixes);
    return true;
}

void MirrorController::settingsChanged() {
    if (!started_ || stopped_) return;
    const std::string uuid = uuid_, subfolder = subfolder_;
    const bool subfolderValid = subfolderValid_;
    loadSettings();
    rebuildPrefixes();

    if (uuid != uuid_) {
        dropConnection();
        probe();
        if (mountPath_.empty()) publish();
        return;
    }
    if (subfolder != subfolder_ || subfolderValid != subfolderValid_) {
        // The index answers for the other folder.
        generation_++;
        index_.reset();
        fileCount_ = 0;
    }
    if (!index_) {
        // A new configuration gets a fresh first scan ("SSD indexing").
        error_.reset();
        rootMissing_ = false;
    }
    publish();
    requestScan();
}

void MirrorController::rescanNow() {
    if (!started_ || stopped_) return;
    probe();
    requestScan();
}

// --- Connection

void MirrorController::probe() {
    MirrorVolume found;
    if (!uuid_.empty()) {
        for (MirrorVolume &volume : services_.host->volumes()) {
            if (volume.uuid != uuid_) continue;
            found = std::move(volume);
            break;
        }
    }
    setVolume(found);
}

void MirrorController::diskEvent(DiskEvent event, const MirrorVolume &volume) {
    if (stopped_ || uuid_.empty()) return;
    const bool matches = volume.uuid == uuid_;
    const bool isOurs = !volume.device.empty() && volume.device == device_;
    if (event == DiskEvent::Disappeared) {
        if (matches || isOurs) setVolume({});
    } else if (matches) {
        setVolume(volume);
    } else if (isOurs && !mountPath_.empty()) {
        setVolume({});  // the disk that was in use is another volume now
    }
}

// Without a mount path the disk is gone.
void MirrorController::setVolume(const MirrorVolume &volume) {
    const bool connected = !volume.mountPath.empty();
    if (connected && !volume.name.empty() && volume.name != name_) {
        name_ = volume.name;
        services_.settings->setString(settings::kMirrorVolumeName, name_);
    }
    if (volume.mountPath == mountPath_) {
        if (connected && !volume.device.empty()) device_ = volume.device;
        return;
    }
    dropConnection();
    mountPath_ = volume.mountPath;
    device_ = connected ? volume.device : "";
    updateTimer();
    publish();
    if (connected) requestScan();
}

// Forgets the mount and its index: no answers from an SSD that is unplugged.
void MirrorController::dropConnection() {
    generation_++;
    mountPath_.clear();
    device_.clear();
    index_.reset();
    fileCount_ = 0;
    error_.reset();
    rootMissing_ = false;
    updateTimer();
}

void MirrorController::updateTimer() {
    if (mountPath_.empty() || stopped_) timer_.reset();
    else if (!timer_) timer_ = services_.executor->every(kRescanInterval, kRescanTolerance, life_.guard([this] { requestScan(); }));
}

// --- Scanning

void MirrorController::requestScan() {
    if (!started_ || stopped_ || mountPath_.empty() || !usable()) return;
    if (scanning_) scanPending_ = true;
    else startScan();
}

void MirrorController::startScan() {
    scanning_ = true;
    scanPending_ = false;

    // Each scan reads the link again, so a link that leads elsewhere now maps too.
    if (rebuildPrefixes()) publish();
    if (!usable()) {
        scanning_ = false;
        statusChanged.notify();
        return;
    }

    const std::string folder = subfolder_.empty() ? mountPath_ : path::join(mountPath_, subfolder_, services_.style);
    const std::string mountPath = mountPath_, uuid = uuid_;
    auto finished = life_.guard([this, generation = generation_](WalkResult &result, double seconds) {
        scanFinished(std::move(result), seconds, generation);
    });
    statusChanged.notify();
    lane_->post([host = services_.host, clock = services_.clock, executor = services_.executor, folder, mountPath, uuid,
                 cancel = cancel_, finished = std::move(finished)] {
        const MonoTime started = clock->awake();
        const auto result = std::make_shared<WalkResult>(host->walk(folder, mountPath, uuid, cancel));
        const double seconds = std::chrono::duration<double>(clock->awake() - started).count();
        executor->postMain([finished, result, seconds]() mutable { finished(*result, seconds); });
    });
}

void MirrorController::scanFinished(WalkResult result, double seconds, uint64_t generation) {
    scanning_ = false;
    if (stopped_) return;
    services_.host->scanned(seconds, result, generation != generation_);

    bool failedWithoutIndex = false;
    if (generation == generation_ && result.ok) {
        index_ = std::make_shared<const std::vector<uint64_t>>(std::move(result.keys));
        fileCount_ = result.fileCount;
        scannedAt_ = services_.clock->wall();
        error_.reset();
        rootMissing_ = false;
        publish();
    } else if (generation == generation_) {
        // An index from before stays; the status line shows the error.
        error_ = text::isValidUtf8(result.error) ? result.error : "";
        rootMissing_ = result.rootMissing;
        failedWithoutIndex = !index_;
        services_.log->line("Scan failed: " + result.error);
    }

    if (std::exchange(scanPending_, false)) requestScan();
    // No index: the field goes empty, not "SSD indexing". Retries (timer,
    // Rescan now) stay that way while they run, so a failing setup causes no
    // refresh pass until the outcome changes.
    if (failedWithoutIndex) publish();
    else statusChanged.notify();
}

// --- Publishing

void MirrorController::publish() {
    auto snapshot = std::make_shared<MirrorSnapshot>();
    snapshot->prefixes = prefixes_;
    snapshot->mountGeneration = generation_;
    if (!usable()) {
        snapshot->state = MirrorState::Off;
    } else if (mountPath_.empty()) {
        snapshot->state = MirrorState::NotConnected;
    } else if (index_) {
        snapshot->state = MirrorState::Ready;
        snapshot->index = index_;
    } else if (error_) {
        // No answers until a scan succeeds, also while a retry runs.
        snapshot->state = MirrorState::ScanFailed;
    } else {
        // First scan after connect or a settings change: running or queued.
        snapshot->state = MirrorState::Indexing;
    }
    services_.snapshots->set(std::move(snapshot));
    published.notify();
    statusChanged.notify();
}

std::string MirrorController::statusText() const {
    if (uuid_.empty()) return "Off: no SSD chosen";
    if (shareFolder_.empty()) return "Share folder not set";
    if (!subfolderValid_) return "Folder on the SSD is not a relative path";
    if (mountPath_.empty()) return "Not connected";

    std::string connected;
    if (index_) {
        connected = "Connected at " + mountPath_ + ": " + services_.host->number(fileCount_) + " files, scanned " +
                    services_.host->shortTime(scannedAt_);
    }
    if (scanning_) return connected.empty() ? "Scanning..." : connected + ". Rescanning...";
    if (error_) {
        const std::string error = rootMissing_ ? "SSD folder not found" : "Scan failed: " + *error_;
        return connected.empty() ? error : connected + ". " + error;
    }
    return connected.empty() ? "Scanning..." : connected;
}

JL_COMPONENT_END
