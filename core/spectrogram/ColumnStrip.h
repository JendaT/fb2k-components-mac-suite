//
//  ColumnStrip.h
//
//  The scrolling picture: columns of coloured pixels in a strip of tiles. Only
//  the newest tile changes, so each frame uploads one small image and moves the
//  rest. The platform keeps an image for each tile, by the tile's id.
//
//  "Columns" are lines across the frequency axis, one per time step; "rows" are
//  pixels along the frequency axis (row 0 = highest frequency).
//

#pragma once

#include "common/Geometry.h"
#include <cstdint>
#include <deque>
#include <vector>

JL_COMPONENT_BEGIN(spectrogram)

class ColumnStrip {
public:
    // Narrow, because the whole newest tile is uploaded again on every frame.
    static constexpr int kTileColumns = 32;

    struct Tile {
        std::uint64_t id = 0;       // grows from tile to tile and never comes again, not after clear() either
        std::int64_t start = 0;     // index of the first column since the last clear()
        int  count = 0;             // columns written
        int  rows = 0;
        bool changed = false;       // since the last uploaded()
        std::vector<std::uint32_t> pixels;   // kTileColumns x rows, column after column
    };

    // Newest: a full tile's pixels go once it is uploaded. All: they stay, for a platform that can lose its images.
    enum class Keep { Newest, All };
    explicit ColumnStrip(Keep keep = Keep::Newest) : _keep(keep) {}

    // Frequency along x and time along y, or the other way round. New columns enter at the top or right, reversed at
    // the bottom or left. The tiles there are don't turn: clear() them.
    void setDirection(bool horizontal, bool reverse) { _horizontal = horizontal; _reverse = reverse; }

    // One column, `rows` levels of 0..1, in the colours of `lut` (colormap::kLutSize entries, 0xAARRGGBB).
    // The numbers go into the image as they are: `lut` has to be in the colour space the images are shown in, for
    // example SpectrogramPanel::lutIn(). SpectrogramPanel::lut() alone is Display P3 for some maps.
    void append(const float* levels, int rows, const std::uint32_t* lut);
    void clear();
    // How far time has moved past the newest column, in columns (0..1).
    void setPhase(double phase) { _phase = phase; }

    const std::deque<Tile>& tiles() const { return _tiles; }   // oldest first; the last one is being filled
    std::int64_t columns() const { return _columns; }          // since the last clear()

    // A tile's filled columns as an image, rows from the top down without padding: width x height pixels of 0xAARRGGBB.
    int imageWidth(const Tile& tile) const { return _horizontal ? tile.rows : tile.count; }
    int imageHeight(const Tile& tile) const { return _horizontal ? tile.count : tile.rows; }
    void writeImage(const Tile& tile, std::uint32_t* out) const;
    // All changed tiles have been handed over.
    void uploaded();
    // The images are lost; with Keep::All every tile can be uploaded again.
    void changeAll();

    // Lets go of the tiles that have left a plot of this size.
    void dropPassed(Size plot, double columnsPerPoint);
    // Where a tile goes, y up, from the plot's corner. It fills the plot along the frequency axis: while the plot is
    // being resized the image stretches.
    Rect place(const Tile& tile, Size plot, double columnsPerPoint) const;

private:
    std::int64_t columnsIn(Size plot, double columnsPerPoint) const;

    const Keep _keep;
    bool   _horizontal = false, _reverse = false;
    double _phase = 0.0;
    std::int64_t  _columns = 0;
    std::uint64_t _lastId = 0;
    std::deque<Tile> _tiles;
};

JL_COMPONENT_END
