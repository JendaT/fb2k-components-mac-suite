//
//  WaveformScanner.h
//  foo_wave_seekbar_mac
//
//  Async audio scanning with peak extraction
//

#pragma once

#include "WaveformData.h"
#include "TrackFeatures.h"
#include "../fb2k_sdk.h"
#include <functional>
#include <memory>
#include <atomic>
#include <mutex>

// Forward declaration for Objective-C compatibility
#ifdef __OBJC__
@class WaveformScanOperation;
#else
typedef void* WaveformScanOperation;
#endif

// What a scan gathers
struct ScanParts {
    bool waveform = true;
    bool detail = false;        // the fine detail for deep zoom, with the waveform
    bool features = false;      // what the GPU designs need
};

// Scan result callback: the waveform, and its fine detail and features when
// they were asked for and could be gathered (null otherwise)
using WaveformScanCallback = std::function<void(std::optional<WaveformData>,
                                                std::shared_ptr<const WaveformDetail> detail,
                                                std::shared_ptr<const waveseek::gpu::TrackFeatures> features,
                                                const char* error)>;

// Scanner for extracting waveform data from audio files
class WaveformScanner {
public:
    WaveformScanner();
    ~WaveformScanner();

    // Start async scan of a track, gathering `parts`
    // Callback is invoked on main thread when complete
    void scanAsync(const metadb_handle_ptr& track, ScanParts parts, WaveformScanCallback callback);

    // Cancel any pending scan
    void cancel();

    // Check if a scan is in progress
    bool isScanning() const;

    // Synchronous scan (for testing)
    std::optional<WaveformData> scanSync(const metadb_handle_ptr& track, abort_callback& abort);

private:
    // Internal scan implementation; `detail` and `features` non-null gather those into
    // them. Without `waveform` only the features are gathered and nothing is returned.
    std::optional<WaveformData> performScan(const metadb_handle_ptr& track, abort_callback& abort,
                                            std::optional<WaveformDetail>* detail = nullptr,
                                            std::shared_ptr<const waveseek::gpu::TrackFeatures>* features = nullptr,
                                            bool waveform = true);

    // Atomic state
    std::atomic<bool> m_scanning{false};
    std::atomic<uint64_t> m_generation{0};  // Increments per scan to detect stale results

    // Each scan owns its abort object for its whole lifetime. A shared member
    // would let a newly started scan reset the flag an older, still-running scan
    // is about to observe - leaving two decoders racing on one abort_callback.
    std::mutex m_abortMutex;
    std::shared_ptr<abort_callback_impl> m_currentAbort;
};

// Singleton accessor
WaveformScanner& getWaveformScanner();
