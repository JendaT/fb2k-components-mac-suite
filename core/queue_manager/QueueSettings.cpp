#include "queue_manager/QueueSettings.h"
#include "queue_manager/QueueConfig.h"
JL_COMPONENT_BEGIN(queue_manager)

std::string storedName(const char* key) { return std::string(kConfigPrefix) + key; }

bool QueueSettings::transparentBackground() const { return store_->getBool(storedName(kKeyTransparentBackground), kDefaultTransparentBackground); }
bool QueueSettings::persistQueue() const { return store_->getBool(storedName(kKeyPersistQueue), kDefaultPersistQueue); }
bool QueueSettings::stopAfterQueue() const { return store_->getBool(storedName(kKeyStopAfterQueue), kDefaultStopAfterQueue); }
bool QueueSettings::stopAfterQueueOnce() const { return store_->getBool(storedName(kKeyStopAfterQueueOnce), kDefaultStopAfterQueueOnce); }
std::string QueueSettings::savedQueue() const { return store_->getString(storedName(kKeySavedQueue), ""); }

void QueueSettings::setStopAfterQueue(bool on) { store_->setBool(storedName(kKeyStopAfterQueue), on); }
void QueueSettings::setStopAfterQueueOnce(bool on) { store_->setBool(storedName(kKeyStopAfterQueueOnce), on); }
void QueueSettings::setSavedQueue(const std::string& saved) { store_->setString(storedName(kKeySavedQueue), saved); }

JL_COMPONENT_END
