//
//  FakePanels.h
//  foo_simplaylist_mac
//
//  A panel for the suites of the parts that only look at the panels: it does nothing, and a suite overrides what it watches.
//

#pragma once

#include "simplaylist/fb2k/OpenPanels.h"

JL_COMPONENT_BEGIN(simplaylist)

struct FakePanel : OpenPanel {
    void playlistSwitched() override {}
    void playlistSetChanged() override {}
    void changesCame(const PlaylistChangesPtr &, const ChangedTracksPtr &) override {}
    void selectionChanged(const std::optional<PlaylistRef> &, bool) override {}
    void focusChanged(std::optional<size_t>, std::optional<size_t>, const std::optional<PlaylistRef> &, bool) override {}
    void playlistRenamed(const PlaylistRef &) override {}
    void newTrack() override {}
    void playbackStopped() override {}
    void queueChanged() override {}
    void saveForQuit() override {}
    void stopForQuit() override {}

    status::PanelFacts statusFacts(const std::optional<PlaylistRef> &) const override { return {}; }
    void showLine(const status::Line &, bool) override {}
    void hidePill() override {}
    void setStatusItems(const std::vector<status::Item> &) override {}
    void closeStatusList() override {}

    GroupSpec buildSpec() const override { return {}; }
    bool idleForBuild() const override { return true; }
    bool showsBrowserOnScreen() const override { return false; }
    void notesChanged(const PlaylistRef &) override {}
    void previewLook(const PreviewLook &) override {}
    void endLook(bool) override {}
};

JL_COMPONENT_END
