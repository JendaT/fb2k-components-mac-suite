//
//  SeekbarPainter.mm
//  foo_wave_seekbar_mac
//

#include "SeekbarPainter.h"
#include "Bridge.h"
#include "MacCanvas.h"
#include "wave_seekbar/CursorFx.h"

#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <array>
#include <cstring>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

// Of rows top first. Colour: premultiplied RGBA; grey without a space.
CGImageRef createImage(const std::uint8_t *bytes, std::size_t width, std::size_t height, CGColorSpaceRef colours) {
    const std::size_t stride = width * (colours ? 4 : 1);
    CFDataRef data = CFDataCreate(nullptr, bytes, static_cast<CFIndex>(stride * height));
    CGDataProviderRef provider = data ? CGDataProviderCreateWithCFData(data) : nullptr;
    if (data) CFRelease(data);
    if (!provider) return nullptr;
    CGColorSpaceRef space = colours ? CGColorSpaceRetain(colours) : CGColorSpaceCreateDeviceGray();
    CGImageRef image = CGImageCreate(width, height, 8, colours ? 32 : 8, stride, space,
                                     static_cast<CGBitmapInfo>(colours ? kCGImageAlphaPremultipliedLast : kCGImageAlphaNone),
                                     provider, nullptr, true, kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return image;
}

void replace(CGImageRef &image, CGImageRef with) {
    CGImageRelease(image);
    image = with;
}

}  // namespace

MacSeekbarPainter::MacSeekbarPainter()
    : _p3(CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3)), _srgb(CGColorSpaceCreateWithName(kCGColorSpaceSRGB)),
      _device(CGColorSpaceCreateDeviceRGB()) {}

MacSeekbarPainter::~MacSeekbarPainter() {
    CGContextRelease(_maskContext);
    dropMasks();
    dropPicture();
    for (CGImageRef image : { _pieces, _embers, _piecesRamp, _embersRamp }) CGImageRelease(image);
    CGColorSpaceRelease(_p3);
    CGColorSpaceRelease(_srgb);
    CGColorSpaceRelease(_device);
}

void MacSeekbarPainter::setFill(const Colour &c) {
    const CGFloat parts[4] = { c.value.r, c.value.g, c.value.b, c.value.a };
    CGContextSetFillColorSpace(_ctx, space(c.space));
    CGContextSetFillColor(_ctx, parts);
}

#pragma mark - The waveform

// Greyscale: black hides, white shows
MaskSink *MacSeekbarPainter::beginMask(std::size_t width, std::size_t height, double lineWidth, bool round) {
    CGContextRelease(_maskContext);
    CGColorSpaceRef grey = CGColorSpaceCreateDeviceGray();
    _maskContext = CGBitmapContextCreate(nullptr, width, height, 8, 0, grey, static_cast<CGBitmapInfo>(kCGImageAlphaNone));
    CGColorSpaceRelease(grey);
    if (!_maskContext) return nullptr;
    CGContextSetGrayFillColor(_maskContext, 0.0, 1.0);
    CGContextFillRect(_maskContext, CGRectMake(0, 0, width, height));
    CGContextSetGrayFillColor(_maskContext, 1.0, 1.0);
    CGContextSetGrayStrokeColor(_maskContext, 1.0, 1.0);
    CGContextSetLineWidth(_maskContext, lineWidth);
    if (round) {
        CGContextSetLineJoin(_maskContext, kCGLineJoinRound);
        CGContextSetLineCap(_maskContext, kCGLineCapRound);
    }
    return &_sink.emplace(_maskContext);
}

bool MacSeekbarPainter::endMask(int slot) {
    replace(_masks[slot], CGBitmapContextCreateImage(_maskContext));
    CGContextRelease(_maskContext);
    _maskContext = nullptr;
    return _masks[slot] != nullptr;
}

void MacSeekbarPainter::dropMasks() {
    for (CGImageRef &mask : _masks) replace(mask, nullptr);
}

bool MacSeekbarPainter::makePicture(std::size_t width, std::size_t height, const std::vector<PictureLayer> &layers) {
    dropPicture();
    CGContextRef ctx = CGBitmapContextCreate(nullptr, width, height, 8, 0, _p3,
                                             static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Host);
    if (!ctx) return false;
    const CGRect full = CGRectMake(0, 0, width, height);
    for (const PictureLayer &layer : layers) {
        CGContextSaveGState(ctx);
        CGContextClipToMask(ctx, full, _masks[layer.mask]);
        for (const PictureLayer::Part &part : layer.parts) {
            if (const Colour *colour = std::get_if<Colour>(&part.ink)) {
                MacCanvas(ctx, MacCanvas::Y::Up).fill(Shape::of(part.rect), { *colour });
            } else if (const Gradient *gradient = std::get_if<Gradient>(&part.ink)) {
                CGContextSaveGState(ctx);
                CGContextClipToRect(ctx, cg(part.rect));
                MacCanvas(ctx, MacCanvas::Y::Up).gradient(*gradient);
                CGContextRestoreGState(ctx);
            } else if (CGImageRef strip = createImage(std::get<std::vector<std::uint8_t>>(part.ink).data(), width, 1, _p3)) {
                // One pixel high, stretched over the part
                CGContextSaveGState(ctx);
                CGContextSetInterpolationQuality(ctx, kCGInterpolationNone);
                CGContextDrawImage(ctx, cg(part.rect), strip);
                CGContextRestoreGState(ctx);
                CGImageRelease(strip);
            }
        }
        CGContextRestoreGState(ctx);
    }
    _picture = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return _picture != nullptr;
}

void MacSeekbarPainter::dropPicture() { replace(_picture, nullptr); }

void MacSeekbarPainter::drawPicture(const Rect &rect, bool smooth) {
    CGContextSaveGState(_ctx);
    if (smooth) CGContextSetInterpolationQuality(_ctx, kCGInterpolationMedium);
    CGContextDrawImage(_ctx, cg(rect), _picture);
    CGContextRestoreGState(_ctx);
}

#pragma mark - The played part

void MacSeekbarPainter::dim(const std::vector<DimStep> &steps, const Colour &background, const Colour &wave) {
    struct Parts { CGFloat r, g, b; };
    const auto inDevice = [](const Colour &c) -> std::optional<Parts> {
        NSColor *made = [colour({ c }, nil) colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
        if (!made) return std::nullopt;
        return Parts{ made.redComponent, made.greenComponent, made.blueComponent };
    };
    std::optional<Parts> known[2];
    CGContextSaveGState(_ctx);
    for (const DimStep &step : steps) {
        std::optional<Parts> &c = known[step.wave];
        if (!c) c = inDevice(step.wave ? wave : background);
        if (!c) break;
        const Rect &r = step.rect;
        switch (step.kind) {
            case DimStep::Kind::Fill:
                CGContextSetRGBFillColor(_ctx, c->r, c->g, c->b, step.alpha);
                CGContextFillRect(_ctx, cg(r));
                break;
            case DimStep::Kind::Fade: {
                const CGFloat stops[8] = { c->r, c->g, c->b, step.alpha, c->r, c->g, c->b, 0.0 };
                CGGradientRef gradient = CGGradientCreateWithColorComponents(_device, stops, nullptr, 2);
                CGContextSaveGState(_ctx);
                CGContextClipToRect(_ctx, CGRectMake(std::max(0.0, r.x), r.y, r.w, r.h));
                CGContextDrawLinearGradient(_ctx, gradient, CGPointMake(r.x, 0), CGPointMake(r.right(), 0), 0);
                CGContextRestoreGState(_ctx);
                CGGradientRelease(gradient);
                break;
            }
            case DimStep::Kind::Line:
                CGContextSetRGBStrokeColor(_ctx, c->r, c->g, c->b, step.alpha);
                CGContextSetLineWidth(_ctx, r.w);
                CGContextMoveToPoint(_ctx, r.x, r.y);
                CGContextAddLineToPoint(_ctx, r.x, r.bottom());
                CGContextStrokePath(_ctx);
                break;
        }
    }
    CGContextRestoreGState(_ctx);
}

#pragma mark - Cursor effects

void MacSeekbarPainter::glow(const Rect &clip, const std::vector<Gradient> &layers, bool screen) {
    CGContextSaveGState(_ctx);
    CGContextClipToRect(_ctx, cg(clip));
    if (screen) CGContextSetBlendMode(_ctx, kCGBlendModeScreen);
    MacCanvas canvas(_ctx, MacCanvas::Y::Up);
    for (const Gradient &layer : layers) canvas.gradient(layer);
    CGContextRestoreGState(_ctx);
}

void MacSeekbarPainter::dots(const std::vector<DotBatch> &batches, const Rect *clip, bool screen) {
    CGContextSaveGState(_ctx);
    if (clip) CGContextClipToRect(_ctx, cg(*clip));
    if (screen) CGContextSetBlendMode(_ctx, kCGBlendModeScreen);
    for (const DotBatch &batch : batches) {
        if (batch.dots.empty()) continue;
        CGMutablePathRef path = CGPathCreateMutable();
        for (const Rect &dot : batch.dots) CGPathAddEllipseInRect(path, nullptr, cg(dot));
        setFill(batch.colour);
        CGContextAddPath(_ctx, path);
        CGContextFillPath(_ctx);
        CGPathRelease(path);
    }
    CGContextRestoreGState(_ctx);
}

// Up to the screen's pixels with vImage, then coloured: CoreGraphics scaling
// an image this wide takes several milliseconds, drawing one at its own size
// a fraction of that
void MacSeekbarPainter::fireRow(const HeatRow &row, const Rect &clip) {
    const std::size_t w = row.pixelColumns, h = row.pixelRows;
    _rowPixels.resize(w * h);
    vImage_Buffer from = { const_cast<std::uint8_t *>(row.heat), static_cast<vImagePixelCount>(row.rows),
                           static_cast<vImagePixelCount>(row.columns), static_cast<std::size_t>(row.columns) };
    vImage_Buffer to = { _rowPixels.data(), h, w, w };
    const vImage_Error temp = vImageScale_Planar8(&from, &to, nullptr, kvImageGetTempBufferSize);
    if (temp < 0) return;
    _rowTemp.resize(static_cast<std::size_t>(temp) + 1);
    if (vImageScale_Planar8(&from, &to, _rowTemp.data(), kvImageNoFlags) != kvImageNoError) return;
    // The palette as whole pixels, one store each
    static const std::array<std::uint32_t, 256> palette = [] {
        std::array<std::uint32_t, 256> t{};
        for (std::size_t i = 0; i < t.size(); ++i) std::memcpy(&t[i], fx::FireField::colour(static_cast<std::uint8_t>(i)).data(), 4);
        return t;
    }();
    _rowRgba.resize(w * h * 4);
    std::uint32_t *out = reinterpret_cast<std::uint32_t *>(_rowRgba.data());
    for (std::size_t i = 0; i < w * h; ++i) out[i] = palette[_rowPixels[i]];
    CGImageRef image = createImage(_rowRgba.data(), w, h, _srgb);
    if (!image) return;
    CGContextSaveGState(_ctx);
    CGContextClipToRect(_ctx, cg(clip));
    CGContextSetInterpolationQuality(_ctx, kCGInterpolationNone);
    CGContextDrawImage(_ctx, cg(row.rect), image);
    CGContextRestoreGState(_ctx);
    CGImageRelease(image);
}

void MacSeekbarPainter::fireWall(const std::uint8_t *rgba, int width, int height, const Rect &rect, const Rect &clip) {
    CGImageRef image = createImage(rgba, static_cast<std::size_t>(width), static_cast<std::size_t>(height), _srgb);
    if (!image) return;
    CGContextSaveGState(_ctx);
    CGContextClipToRect(_ctx, cg(clip));
    CGContextSetInterpolationQuality(_ctx, kCGInterpolationHigh);
    CGContextDrawImage(_ctx, cg(rect), image);
    CGContextRestoreGState(_ctx);
    CGImageRelease(image);
}

void MacSeekbarPainter::setCrackImages(const CrackImages &images) {
    const auto size = static_cast<std::size_t>(images.size);
    replace(_pieces, createImage(images.pieces.data(), size, size, _p3));
    replace(_embers, createImage(images.embers.data(), size, size, _p3));
    replace(_piecesRamp, createImage(images.piecesRamp.data(), images.piecesRamp.size(), 1, nullptr));
    replace(_embersRamp, createImage(images.embersRamp.data(), images.embersRamp.size(), 1, nullptr));
}

void MacSeekbarPainter::scorch(const ScorchPlan &plan) {
    if (!_pieces || !_embers || !_piecesRamp || !_embersRamp || !_masks[0]) return;
    CGImageRef part = CGImageCreateWithImageInRect(_masks[0], CGRectMake(plan.maskFrom, 0, plan.maskTo - plan.maskFrom,
                                                                         CGImageGetHeight(_masks[0])));
    if (!part) return;
    CGContextSaveGState(_ctx);
    CGContextClipToRect(_ctx, cg(plan.zone));
    CGContextClipToMask(_ctx, cg(plan.maskRect), part);
    CGImageRelease(part);

    MacCanvas(_ctx, MacCanvas::Y::Up).gradient(plan.wash);

    CGContextSaveGState(_ctx);
    CGContextClipToMask(_ctx, cg(plan.zone), _piecesRamp);
    CGContextSetAlpha(_ctx, plan.piecesAlpha);
    CGContextDrawTiledImage(_ctx, cg(plan.tile), _pieces);
    CGContextRestoreGState(_ctx);

    if (plan.embersAlpha > 0.0) {
        CGContextSaveGState(_ctx);
        CGContextClipToMask(_ctx, cg(plan.embersRect), _embersRamp);
        if (plan.screen) CGContextSetBlendMode(_ctx, kCGBlendModeScreen);
        CGContextSetAlpha(_ctx, plan.embersAlpha);
        CGContextDrawTiledImage(_ctx, cg(plan.tile), _embers);
        CGContextRestoreGState(_ctx);
    }
    CGContextRestoreGState(_ctx);
}

void MacSeekbarPainter::jaggedLine(const std::vector<Point> &line, const std::vector<LinePass> &passes, double miterLimit) {
    Path outline;
    addLines(outline, line);
    CGPathRef path = newPath(outline);
    CGContextSaveGState(_ctx);
    CGContextSetLineJoin(_ctx, kCGLineJoinMiter);
    CGContextSetMiterLimit(_ctx, miterLimit);
    for (const LinePass &pass : passes) {
        const Rgba &c = pass.colour.value;
        const CGFloat parts[4] = { c.r, c.g, c.b, c.a };
        CGContextAddPath(_ctx, path);
        CGContextSetStrokeColorSpace(_ctx, space(pass.colour.space));
        CGContextSetStrokeColor(_ctx, parts);
        CGContextSetLineWidth(_ctx, pass.width);
        CGContextStrokePath(_ctx);
    }
    CGContextRestoreGState(_ctx);
    CGPathRelease(path);
}

#pragma mark - Overlays

void MacSeekbarPainter::text(const std::vector<ColouredText> &line, Point corner, const Font &f) {
    NSFont *face = font(f);
    NSMutableAttributedString *whole = [[NSMutableAttributedString alloc] init];
    for (const ColouredText &part : line) {
        [whole appendAttributedString:[[NSAttributedString alloc] initWithString:ns(part.text) attributes:@{
            NSFontAttributeName: face,
            NSForegroundColorAttributeName: colour({ part.colour }, nil)
        }]];
    }
    [whole drawAtPoint:cg(corner)];
}

void MacSeekbarPainter::fillEach(const std::vector<Rect> &rects, const Colour &c) {
    CGContextSaveGState(_ctx);
    setFill(c);
    for (const Rect &rect : rects) CGContextFillRect(_ctx, cg(rect));
    CGContextRestoreGState(_ctx);
}

NSImage *MacSeekbarPainter::cogIcon(double points, const Colour &c) {
    if (points != _cogPoints) _cogs.clear();
    _cogPoints = points;
    for (const auto &[of, icon] : _cogs) {
        if (of == c) return icon;
    }
    NSImage *symbol = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:nil];
    NSImageSymbolConfiguration *config =
        [[NSImageSymbolConfiguration configurationWithPointSize:points weight:NSFontWeightRegular]
            configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[ colour({ c }, nil) ]]];
    NSImage *icon = [symbol imageWithSymbolConfiguration:config];
    if (icon) _cogs.emplace_back(c, icon);
    return icon;
}

std::optional<Size> MacSeekbarPainter::cogSize(double points) {
    // The same in every colour
    NSImage *icon = points == _cogPoints && !_cogs.empty() ? _cogs.front().second : cogIcon(points, {});
    return icon ? std::optional(size(icon.size)) : std::nullopt;
}

void MacSeekbarPainter::cog(double points, Point corner, const Colour &c) {
    NSImage *icon = cogIcon(points, c);
    [icon drawInRect:NSMakeRect(corner.x, corner.y, icon.size.width, icon.size.height)];
}

Colour MacSeekbarPainter::accentOnDark() {
    __block NSColor *made = nil;
    [[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] performAsCurrentDrawingAppearance:^{
        made = [NSColor.controlAccentColor colorUsingColorSpace:NSColorSpace.displayP3ColorSpace];
    }];
    return { { made.redComponent, made.greenComponent, made.blueComponent, made.alphaComponent }, ColourSpace::DisplayP3 };
}

JL_COMPONENT_END
