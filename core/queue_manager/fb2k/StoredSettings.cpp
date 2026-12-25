#include "queue_manager/fb2k/StoredSettings.h"
#include "fb2k/SdkServices.h"
JL_COMPONENT_BEGIN(queue_manager)
QueueSettings& settings() {
    static QueueSettings instance(fb2kx::makeSettingsStore());
    return instance;
}
JL_COMPONENT_END
