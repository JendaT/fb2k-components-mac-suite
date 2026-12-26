#pragma once

#include <SDK/foobar2000.h>
#include "album_art/PanelModel.h"

JL_COMPONENT_BEGIN(album_art)

// foobar2000's side of a panel. The view and the pictures are the platform's.
std::shared_ptr<PanelModel> makePanel(PanelOptions options, std::shared_ptr<PanelView> view, std::shared_ptr<PanelPictures> pictures);

// Told by whoever has written a setting; every open panel reads its own again. Main thread, never destroyed.
ObserverList<>& artSettingsChanged();

// The panel's own track, or none.
metadb_handle_ptr trackOf(const PanelModel& panel);

// Tells the panel of foobar2000's callbacks for as long as it lives.
class PanelConnection {
public:
    explicit PanelConnection(const std::shared_ptr<PanelModel>& panel);
    ~PanelConnection();
    PanelConnection(const PanelConnection&) = delete;
    PanelConnection& operator=(const PanelConnection&) = delete;
private:
    std::shared_ptr<class PanelLink> link_;
};

JL_COMPONENT_END
