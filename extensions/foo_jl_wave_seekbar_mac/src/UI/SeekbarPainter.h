//
//  SeekbarPainter.h
//  foo_wave_seekbar_mac
//
//  Core's SeekbarPainter in CoreGraphics: the masks and the picture as
//  images, the cursor effects with blend modes and image masks.
//

#pragma once

#include "MaskSink.h"

#import <Cocoa/Cocoa.h>
#include <optional>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

class MacSeekbarPainter final : public SeekbarPainter {
public:
    MacSeekbarPainter();
    ~MacSeekbarPainter() override;
    MacSeekbarPainter(const MacSeekbarPainter &) = delete;
    MacSeekbarPainter &operator=(const MacSeekbarPainter &) = delete;

    // The frame's; only masks and the picture are made without one
    void setContext(CGContextRef context) { _ctx = context; }

    MaskSink *beginMask(std::size_t width, std::size_t height, double lineWidth, bool round) override;
    bool endMask(int slot) override;
    void dropMasks() override;
    bool makePicture(std::size_t width, std::size_t height, const std::vector<PictureLayer> &layers) override;
    void dropPicture() override;
    void drawPicture(const Rect &rect, bool smooth) override;

    void dim(const std::vector<DimStep> &steps, const Colour &background, const Colour &wave) override;
    void glow(const Rect &clip, const std::vector<Gradient> &layers, bool screen) override;
    void dots(const std::vector<DotBatch> &batches, const Rect *clip, bool screen) override;
    void fireRow(const HeatRow &row, const Rect &clip) override;
    void fireWall(const std::uint8_t *rgba, int width, int height, const Rect &rect, const Rect &clip) override;
    void setCrackImages(const CrackImages &images) override;
    void scorch(const ScorchPlan &plan) override;
    void jaggedLine(const std::vector<Point> &line, const std::vector<LinePass> &passes, double miterLimit) override;

    void text(const std::vector<ColouredText> &line, Point corner, const Font &font) override;
    void fillEach(const std::vector<Rect> &rects, const Colour &colour) override;

    std::optional<Size> cogSize(double points) override;
    void cog(double points, Point corner, const Colour &colour) override;
    Colour accentOnDark() override;

private:
    static constexpr int kMasks = 3;

    CGColorSpaceRef space(ColourSpace s) const { return s == ColourSpace::Srgb ? _srgb : _p3; }
    void setFill(const Colour &c);
    NSImage *cogIcon(double points, const Colour &colour);

    CGContextRef _ctx = nullptr;            // not kept
    const CGColorSpaceRef _p3, _srgb, _device;

    CGContextRef _maskContext = nullptr;
    std::optional<MacMaskSink> _sink;
    CGImageRef _masks[kMasks] = {};
    CGImageRef _picture = nullptr;

    std::vector<std::uint8_t> _rowPixels, _rowRgba, _rowTemp;
    CGImageRef _pieces = nullptr, _embers = nullptr;
    CGImageRef _piecesRamp = nullptr, _embersRamp = nullptr;

    double _cogPoints = 0.0;                // of the icons kept
    std::vector<std::pair<Colour, NSImage *>> _cogs;
};

JL_COMPONENT_END
