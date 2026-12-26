//
//  OpenPanels.h
//
//  The panels that are open, for those who look at all of them: the callbacks, the status line, the background builder,
//  a command that needs a Browser on the screen and a changed note. A panel adds itself when it opens and leaves when it
//  closes. Main thread.
//

#pragma once

#include "simplaylist/BackgroundBuilder.h"
#include "simplaylist/PanelEvents.h"
#include "simplaylist/StatusFlow.h"
#include "simplaylist/StylePreview.h"

#include <functional>
#include <memory>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

class OpenPanel : public EventPanel {
public:
    virtual status::PanelFacts statusFacts(const std::optional<PlaylistRef> &active) const = 0;
    virtual void showLine(const status::Line &line, bool stale) = 0;
    virtual void hidePill() = 0;
    virtual void setStatusItems(const std::vector<status::Item> &items) = 0;
    virtual void closeStatusList() = 0;

    virtual GroupSpec buildSpec() const = 0;
    virtual bool idleForBuild() const = 0;
    virtual bool showsBrowserOnScreen() const = 0;

    virtual void notesChanged(const PlaylistRef &playlist) = 0;   // by the user, in any panel

    // The welcome sheet's look, shown over the stored settings while the sheet is up, and its end: kept once it is stored.
    virtual void previewLook(const PreviewLook &look) = 0;
    virtual void endLook(bool keep) = 0;
};

class OpenPanels final : public EventPanels, public StatusPanels {
public:
    // active: the active playlist.
    explicit OpenPanels(std::function<std::optional<PlaylistRef>()> active) : m_active(std::move(active)) {}

    void add(const std::shared_ptr<OpenPanel> &panel);
    void remove(const OpenPanel *panel);
    bool holds(const OpenPanel *panel) const;
    std::vector<std::shared_ptr<OpenPanel>> alive() const;
    // The number of the panel that has just drawn for the first time.
    status::PanelId nextDrawOrder() { return ++m_drawn; }

    BackgroundBuilder::Panels forBuilder();
    bool browserOnScreen();

    bool any() override { return !m_panels.empty(); }
    std::vector<std::shared_ptr<EventPanel>> all() override;

    std::vector<status::PanelFacts> facts() override;
    bool anyDrawn() override;
    bool has(status::PanelId panel) override { return withId(panel) != nullptr; }
    status::PanelId pillPanel() override;
    void closePopover() override;
    void hidePill() override;
    void showLine(status::PanelId panel, const status::Line &line, bool stale) override;
    bool setPillPanel(status::PanelId panel, bool shownNow) override;
    void setItems(const std::vector<status::Item> &items) override;
    void found(size_t) override {}
    void stop() override { closePopover(); }

private:
    struct Entry {
        const OpenPanel *key;
        std::weak_ptr<OpenPanel> panel;
    };
    std::shared_ptr<OpenPanel> withId(status::PanelId panel) const;

    const std::function<std::optional<PlaylistRef>()> m_active;
    std::vector<Entry> m_panels;   // in the order they opened
    std::weak_ptr<OpenPanel> m_pill;
    status::PanelId m_drawn = status::kNoPanel;
};

JL_COMPONENT_END
