//
//  MirrorController.h
//  foo_plorg
//
//  The mirror SSD behind %plorg_mirror_status%: follows the disk (by volume ID
//  only), has its files listed in the background (on connect, every 15 minutes,
//  on settings change and on "Rescan now") and publishes one immutable snapshot
//  that the field reads. Nothing is ever written to the SSD or the share. See
//  docs/shadow-link.md.
//

#pragma once

#include "common/Executor.h"
#include "common/Log.h"
#include "common/Settings.h"
#include "plorg/MirrorIndex.h"

#include <cstddef>
#include <cstdint>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

struct WalkResult {
    bool ok = false;
    bool rootMissing = false;      // the folder does not exist
    std::string error;             // set when !ok
    std::vector<uint64_t> keys;    // sorted, unique
    size_t fileCount = 0;          // regular files counted
};

// A mounted local disk. An empty text is one that is not known.
struct MirrorVolume {
    std::string uuid;              // uppercase
    std::string name;
    std::string mountPath;
    std::string device;            // tells an unmounted disk that no longer has a uuid
};

struct MirrorHost {
    virtual ~MirrorHost() = default;
    // Disks that come, go or change reach MirrorController::diskEvent.
    virtual void startWatching() = 0;
    virtual void stopWatching() = 0;
    virtual std::vector<MirrorVolume> volumes() = 0;  // must not touch network mounts
    // Absolute target of a link to a folder. Empty: no link, or it is on a
    // network mount, where even reading it could hang.
    virtual std::string linkTarget(const std::string &folder) = 0;
    // Any thread. Refuses if the disk at mountPath isn't uuid, before and after.
    virtual WalkResult walk(const std::string &folder, const std::string &mountPath, const std::string &uuid,
                            const CancelToken &cancel) = 0;
    virtual std::string number(size_t n) = 0;         // in the user's format, as the next one
    virtual std::string shortTime(WallTime t) = 0;
    virtual void scanned(double seconds, const WalkResult &result, bool discarded) { (void)seconds, (void)result, (void)discarded; }
};

// The published snapshot. Any thread; never waits for a scan.
class MirrorSnapshotHolder {
public:
    std::shared_ptr<const MirrorSnapshot> current() const;  // null before the start
    void set(std::shared_ptr<const MirrorSnapshot> snapshot);

private:
    mutable std::mutex mutex_;     // only ever held for the copy
    std::shared_ptr<const MirrorSnapshot> current_;
};

// The share folder setting, spaces around it aside; an empty one is valid.
bool isValidShareFolder(std::string_view setting, const std::string &home, path::Style style = path::kNative);

// Main thread only.
class MirrorController {
public:
    struct Services {
        std::shared_ptr<MirrorHost> host;
        std::shared_ptr<MirrorSnapshotHolder> snapshots;
        std::shared_ptr<SettingsStore> settings;
        std::shared_ptr<Log> log;
        std::shared_ptr<Executor> executor;
        std::shared_ptr<Clock> clock;
        std::string home;
        path::Style style = path::kNative;
    };
    explicit MirrorController(Services services);

    ObserverList<> published;      // after every snapshot, before statusChanged
    ObserverList<> statusChanged;  // statusText() may be another

    void start();
    void stop();                   // never waits for a running scan
    void settingsChanged();        // after the preferences wrote the mirror settings
    void rescanNow();              // looks for the disk too; a running scan is finished first

    enum class DiskEvent { Appeared, Disappeared, Changed };
    void diskEvent(DiskEvent event, const MirrorVolume &volume);

    std::string statusText() const;  // one line for the preferences

private:
    void loadSettings();
    bool rebuildPrefixes();
    bool usable() const { return !uuid_.empty() && !prefixes_.empty() && subfolderValid_; }
    void probe();
    void setVolume(const MirrorVolume &volume);
    void dropConnection();
    void updateTimer();
    void requestScan();
    void startScan();
    void scanFinished(WalkResult result, double seconds, uint64_t generation);
    void publish();

    Services services_;
    std::shared_ptr<Lane> lane_;
    CancelToken cancel_;
    bool started_ = false, stopped_ = false;

    // Settings
    std::string uuid_, name_;      // no uuid: the feature is off
    std::string subfolder_, shareFolder_;
    bool subfolderValid_ = true;
    std::vector<MirrorPrefix> prefixes_;

    // Connection
    std::string mountPath_, device_;  // no path: not connected
    uint64_t generation_ = 0;         // a scan that began in another one doesn't count
    TimerToken timer_;

    // The scans of this mount
    std::shared_ptr<const std::vector<uint64_t>> index_;
    size_t fileCount_ = 0;
    WallTime scannedAt_{};
    bool scanning_ = false, scanPending_ = false;
    std::optional<std::string> error_;
    bool rootMissing_ = false;
    LifeToken life_;
};

JL_COMPONENT_END
