#include "wave_seekbar/fb2k/MissingFiles.h"
#include "wave_seekbar/fb2k/SeekbarServices.h"
#include "wave_seekbar/fb2k/WaveformService.h"

JL_COMPONENT_BEGIN(wave_seekbar)

MissingFiles &MissingFiles::shared() {
    static MissingFiles one;
    return one;
}

void MissingFiles::clear() {
    if (_clearing) return;
    _clearing = true;
    services().executor->post(Priority::Utility, [this] {
        const Result result = getWaveformService().removeMissingFiles();
        services().executor->postMain([this, result] {
            _clearing = false;
            if (const auto page = _page) page(result);
        });
    });
}

JL_COMPONENT_END
