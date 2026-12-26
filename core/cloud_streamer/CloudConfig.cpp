//
//  CloudConfig.cpp
//  cloud_streamer
//
//  The component's settings
//

#include "cloud_streamer/CloudConfig.h"

JL_COMPONENT_BEGIN(cloud_streamer)

std::string CloudConfig::getYtDlpPath() {
    std::string path = m_store->getString(kYtDlpPath, "");
    if (path.empty()) {
        path = detectYtDlpPath();
        if (!path.empty()) setYtDlpPath(path);
    }
    return path;
}

std::string CloudConfig::detectYtDlpPath() {
    for (const std::string& path : m_places.programs) {
        if (m_files->isExecutable(path)) return path;
    }
    return "";
}

JL_COMPONENT_END
