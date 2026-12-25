//
//  DesignPanelMac.h
//  foo_wave_seekbar_mac
//
//  The GPU designs for core's session: a GpuWaveView below the seekbar's own
//  view, the stored choice, and live audio for the designs that read it.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "GpuWaveView.h"
#include "../Integration/GpuLiveData.h"
#include "wave_seekbar/DesignPanel.h"

JL_COMPONENT_BEGIN(wave_seekbar)

class JL_HIDDEN MacDesignPanel final : public DesignPanel {
public:
    // `container` owns `seekbar`, whose points the session speaks of. Neither
    // is retained: both outlive the session.
    MacDesignPanel(NSView *container, NSView *seekbar);
    ~MacDesignPanel() override;

    std::string chosen() override;
    std::string title(const std::string &design) override;
    bool available(std::string &reason) override;
    const char *computer() const override { return "Mac"; }
    bool complete(const waveseek::gpu::TrackFeatures &features) override;
    void prepare(const std::string &design) override;

    void open() override;
    bool isOpen() const override { return _view != nil; }
    void close() override;
    void show(bool on) override;
    void place(const Rect &rect) override;
    void setDesign(const std::string &design) override;
    void setParams(const std::string &design) override;
    void setColours(const settings::ColourPair &colours) override;
    void setMouse(std::optional<Point> at) override;
    void setFeatures(FeaturesPtr features) override;
    void setDuration(double seconds) override;
    void setPosition(double seconds, bool playing) override;
    void seek(double from, double to) override;
    void jump(double to) override;
    void setBeatGrid(double bpm, double anchorSeconds) override;
    void releaseAudio() override;
    void shutdown() override;

private:
    __weak NSView *_container, *_seekbar;
    GpuWaveView *_view = nil;
    // The view's block has it too, but only as long as this does
    std::shared_ptr<waveseek::gpu::LiveData> _audio;
};

JL_COMPONENT_END
