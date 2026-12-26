//
//  CloudPreferences.cpp
//  cloud_streamer
//

#include "cloud_streamer/CloudPreferences.h"
#include "common/Numbers.h"
#include "common/Path.h"

JL_COMPONENT_BEGIN(cloud_streamer)

std::vector<PlacedPreference> CloudPreferences::rows() {
    using Kind = SettingRow::Kind;
    constexpr double kRow = 24, kSection = 16;
    std::vector<PlacedPreference> rows;
    const auto add = [&rows](Kind kind, const char* id, const char* label, double height, const char* key = "") -> SettingRow& {
        SettingRow row;
        row.kind = kind;
        row.id = id;
        row.label = label;
        row.key = key;
        rows.push_back({std::move(row), height});
        return rows.back().row;
    };
    add(Kind::Heading, "", "yt-dlp Configuration", kRow);
    add(Kind::Text, kPathRow, "Path:", 28, kYtDlpPath);
    add(Kind::Note, kPathStatusRow, "", kRow + kSection);

    // Playback uses neither
    add(Kind::Heading, "", "Audio Format Preferences", kRow);
    add(Kind::Choice, kMixcloudRow, "Mixcloud:", 28, kMixcloudFormat).choices = {{0, "Best Quality"}, {1, "128 kbps AAC"}, {2, "64 kbps AAC"}};
    add(Kind::Choice, kSoundCloudRow, "SoundCloud:", 28 + kSection, kSoundCloudFormat).choices = {{0, "Best Quality"}, {1, "256 kbps MP3"}, {2, "128 kbps MP3"}};

    add(Kind::Heading, "", "Cache", kRow);
    add(Kind::Note, kStreamsRow, "", kRow);
    add(Kind::Note, kMetadataRow, "", kRow);
    add(Kind::Note, kThumbnailsRow, "", kRow + 8);
    add(Kind::Button, kClearRow, "Clear All Caches", 32 + kSection);

    add(Kind::Heading, "", "Troubleshooting", kRow);
    add(Kind::Toggle, kDebugRow, "Enable debug logging", kRow, kDebugLogging);
    add(Kind::Note, kDebugNoteRow, "Debug messages appear in View > Console", kRow);
    return rows;
}

std::string CloudPreferences::examplePath() const {
    const std::vector<std::string>& programs = m_cloud.ytDlpPlaces.programs;
    return programs.empty() ? "" : programs.front();
}

std::string CloudPreferences::browseFolder() const { return path::parent(examplePath(), m_cloud.ytDlpPlaces.style); }

CloudPreferences::Values CloudPreferences::load() {
    CloudConfig& config = *m_cloud.config;
    return {config.getYtDlpPath(), static_cast<std::int64_t>(config.getMixcloudFormat()),
            static_cast<std::int64_t>(config.getSoundCloudFormat()), config.isDebugLoggingEnabled()};
}

void CloudPreferences::save(const Values& values) {
    CloudConfig& config = *m_cloud.config;
    config.setYtDlpPath(values.path);
    config.setMixcloudFormat(static_cast<MixcloudFormat>(values.mixcloud));
    config.setSoundCloudFormat(static_cast<SoundCloudFormat>(values.soundcloud));
    config.setDebugLoggingEnabled(values.debug);
}

// The answers of two checks come in the order in which yt-dlp ends, so an earlier path's can come last.
void CloudPreferences::check(const std::string& path) {
    if (path.empty()) {
        m_show({PathStatus::Kind::Missing, "No path specified - auto-detection failed"});
        return;
    }
    m_show({PathStatus::Kind::Checking, "Validating..."});
    auto show = m_life.guard([this](bool valid) {
        m_show(valid ? PathStatus{PathStatus::Kind::Valid, "Valid yt-dlp installation"}
                     : PathStatus{PathStatus::Kind::Invalid, "Invalid or not executable"});
    });
    m_cloud.executor->post(Priority::Default, [&cloud = m_cloud, path, show] {
        const bool valid = cloud.ytDlp.validateBinary(path);
        cloud.executor->postMain([show, valid]() mutable { show(valid); });
    });
}

CloudPreferences::CacheTexts CloudPreferences::cacheTexts() {
    const double megabytes = static_cast<double>(m_cloud.thumbnails->diskUsage()) / (1024.0 * 1024.0);
    return {
        "Stream URLs: " + std::to_string(m_cloud.streams->size()) + " entries",
        "Metadata: " + std::to_string(m_cloud.metadata->size()) + " entries",
        "Thumbnails: " + std::to_string(m_cloud.thumbnails->entryCount()) + " entries, " + num::fixed(megabytes, 1) + " MB",
    };
}

void CloudPreferences::clearCaches() {
    m_cloud.streams->clear();
    m_cloud.metadata->clear();
    m_cloud.thumbnails->clear();
}

Prompt CloudPreferences::cachesCleared() {
    return {.title = "Caches Cleared",
            .message = "All cached stream URLs, metadata, and thumbnails have been removed.",
            .buttons = {"OK"}};
}

JL_COMPONENT_END
