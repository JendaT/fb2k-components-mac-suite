#include "cloud_streamer/fb2k/CloudHost.h"
#include "cloud_streamer/fb2k/CloudSources.h"
JL_COMPONENT_BEGIN(cloud_streamer)

CloudStreamer& cloud() {
    static auto* const made = new CloudStreamer(cloudPlatform());
    return *made;
}

void rereadInfo(metadb_handle_list_cref items) {
    metadb_io_v2::get()->load_info_async(
        items, metadb_io::load_info_force, core_api::get_main_window(),
        metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui | metadb_io_v2::op_flag_no_errors |
            metadb_io_v2::op_flag_silent,
        nullptr);
}

namespace {
class CloudStreamerInit : public initquit {
public:
    void on_init() override { cloud().start(); }
    void on_quit() override {
        // First, so no search source calls its host from here on
        shutdownCloudSources();
        cloud().quit();
    }
};
FB2K_SERVICE_FACTORY(CloudStreamerInit);
}

JL_COMPONENT_END
