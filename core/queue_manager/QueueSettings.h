#pragma once
#include "common/Settings.h"
JL_COMPONENT_BEGIN(queue_manager)

// The component's stored settings, by what they mean. Keys and defaults are in QueueConfig.h.
class QueueSettings {
public:
    explicit QueueSettings(std::shared_ptr<SettingsStore> store) : store_(std::move(store)) {}

    bool transparentBackground() const;
    bool persistQueue() const;
    bool stopAfterQueue() const;
    bool stopAfterQueueOnce() const;
    std::string savedQueue() const;                                // as serialize() wrote it, or empty

    void setStopAfterQueue(bool on);
    void setStopAfterQueueOnce(bool on);
    void setSavedQueue(const std::string& saved);

    SettingsStore& store() const { return *store_; }
private:
    std::shared_ptr<SettingsStore> store_;
};

std::string storedName(const char* key);                           // one of the keys in QueueConfig.h, with the prefix

JL_COMPONENT_END
