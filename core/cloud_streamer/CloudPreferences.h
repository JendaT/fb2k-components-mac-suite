//
//  CloudPreferences.h
//  cloud_streamer
//
//  The preferences page: its rows, what they show and what they do
//

#pragma once

#include "cloud_streamer/CloudStreamer.h"
#include "common/Input.h"

JL_COMPONENT_BEGIN(cloud_streamer)

// Ids of the rows. The headings have none.
inline constexpr char kPathRow[] = "path";                         // with a button that picks a file
inline constexpr char kPathStatusRow[] = "pathStatus";             // shows PathStatus
inline constexpr char kMixcloudRow[] = "mixcloud";
inline constexpr char kSoundCloudRow[] = "soundcloud";
inline constexpr char kStreamsRow[] = "streams";                   // these three show CacheTexts
inline constexpr char kMetadataRow[] = "metadata";
inline constexpr char kThumbnailsRow[] = "thumbnails";
inline constexpr char kClearRow[] = "clear";
inline constexpr char kDebugRow[] = "debug";
inline constexpr char kDebugNoteRow[] = "debugNote";

struct PlacedPreference {
    SettingRow row;
    double height;                                                 // to the next row's top, in points
};

// Main thread
class CloudPreferences {
public:
    static constexpr const char* kTitle = "Cloud Streamer";
    static constexpr double kWidth = 500, kHeight = 400;
    static constexpr double kTop = 20, kTitleHeight = 30;
    static constexpr double kGap = 8;                              // between a label, its control and the button
    static constexpr double kPathLabelWidth = 40, kPathWidth = 250, kFormatLabelWidth = 80;

    static constexpr const char* kBrowse = "Browse...";
    static constexpr const char* kBrowseMessage = "Select yt-dlp executable";

    struct PathStatus {
        enum class Kind { Checking, Valid, Invalid, Missing } kind = Kind::Checking;
        std::string text;
    };
    struct CacheTexts { std::string streams, metadata, thumbnails; };
    // The controls' values. A format is the number of its choice, or whatever else is stored.
    struct Values {
        std::string path;
        std::int64_t mixcloud = 0, soundcloud = 0;
        bool debug = false;
        bool operator==(const Values&) const = default;
    };

    // show: the path's status changed
    CloudPreferences(CloudStreamer& cloud, std::function<void(const PathStatus&)> show)
        : m_cloud(cloud), m_show(std::move(show)) {}
    CloudPreferences(const CloudPreferences&) = delete;
    CloudPreferences& operator=(const CloudPreferences&) = delete;

    static std::vector<PlacedPreference> rows();
    std::string examplePath() const;                               // for an empty path; "" if the system has no usual place
    std::string browseFolder() const;                              // where picking a file starts

    Values load();                                                 // looks for yt-dlp if no path is set
    void save(const Values& values);                               // all of them, whichever changed
    // Tells what it finds: at once if there is no path, else after yt-dlp has run
    void check(const std::string& path);

    CacheTexts cacheTexts();
    void clearCaches();
    static Prompt cachesCleared();                                 // said after it

private:
    CloudStreamer& m_cloud;
    const std::function<void(const PathStatus&)> m_show;
    LifeToken m_life;
};

JL_COMPONENT_END
