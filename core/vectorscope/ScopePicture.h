#pragma once
#include "common/Drawing.h"
#include "vectorscope/ScopeEngine.h"
#include <map>

JL_COMPONENT_BEGIN(vectorscope)

// Everything of a panel but the trace, whose image goes above this one, into layout().plot. In two parts, as the
// bars move each frame and the rest stands still: a window keeps them apart, so that a frame draws the bars alone, or
// draws one after the other. y runs up from the panel's lower edge.
class ScopePicture {
public:
    // A new one for another measurer, or if the same one comes to measure differently: sizes are kept.
    explicit ScopePicture(std::shared_ptr<TextMeasurer> text) : text_(std::move(text)) {}

    // What stands still: background, grid, letters, and of the meter the bars' tracks, their names and the scale. Of the
    // scope and the meter only what `dirty` touches is drawn, the background always as a whole. hostDark: foobar2000's
    // appearance.
    void draw(Canvas& canvas, const ScopeEngine& engine, bool hostDark, const Rect& dirty);
    // What Changed::meter is about, above that and all within layout().meter: the bars, their recent range and the
    // readouts. The canvas has to resolve Role::Red for settings().appearsDark(hostDark), which can differ.
    void drawBars(Canvas& canvas, const ScopeEngine& engine, bool hostDark);

private:
    class Drawing;
    const std::shared_ptr<TextMeasurer> text_;
    std::map<std::string, TextMetrics, std::less<>> sizes_;        // the panel has about 200 different texts, nearly all of them readings
};

std::string readout(const ScopeEngine::Bar& bar);                  // beside or under a bar: "+0.25", "--" for silence

JL_COMPONENT_END
