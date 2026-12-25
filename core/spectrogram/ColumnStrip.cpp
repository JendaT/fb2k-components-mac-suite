#include "spectrogram/ColumnStrip.h"
#include "spectrogram/SpectrogramColormaps.h"
#include <cmath>

JL_COMPONENT_BEGIN(spectrogram)

void ColumnStrip::append(const float* levels, int rows, const std::uint32_t* lut) {
    if (rows <= 0) return;
    if (_tiles.empty() || _tiles.back().rows != rows || _tiles.back().count == kTileColumns) {
        Tile tile;
        tile.id = ++_lastId;
        tile.start = _columns;
        tile.rows = rows;
        tile.pixels.assign(static_cast<std::size_t>(kTileColumns) * static_cast<std::size_t>(rows), 0);
        _tiles.push_back(std::move(tile));
    }

    Tile& tile = _tiles.back();
    constexpr int kLast = colormap::kLutSize - 1;
    std::uint32_t* out = tile.pixels.data() + static_cast<std::size_t>(tile.count) * static_cast<std::size_t>(rows);
    for (int r = 0; r < rows; ++r) {
        const float at = levels[r] * kLast + 0.5f;
        // NaN is the lowest level too
        out[r] = lut[at > 0.0f ? (at < static_cast<float>(kLast) ? static_cast<int>(at) : kLast) : 0];
    }
    tile.count++;
    tile.changed = true;
    _columns++;
}

void ColumnStrip::clear() {
    _tiles.clear();
    _columns = 0;
    _phase = 0.0;
}

void ColumnStrip::writeImage(const Tile& tile, std::uint32_t* out) const {
    if (tile.pixels.empty()) return;
    const std::size_t n = static_cast<std::size_t>(tile.count), rows = static_cast<std::size_t>(tile.rows);
    const std::uint32_t* pixels = tile.pixels.data();
    if (_horizontal) {
        // Image row i is one column, low frequencies on the left. New audio
        // enters at the top (image row 0) unless reversed.
        for (std::size_t i = 0; i < n; ++i) {
            const std::uint32_t* column = pixels + (_reverse ? i : n - 1 - i) * rows;
            std::uint32_t* line = out + i * rows;
            for (std::size_t x = 0; x < rows; ++x) line[x] = column[rows - 1 - x];
        }
    } else {
        // Image column j is one column. New audio enters at the right unless
        // reversed.
        for (std::size_t j = 0; j < n; ++j) {
            const std::uint32_t* column = pixels + (_reverse ? n - 1 - j : j) * rows;
            for (std::size_t r = 0; r < rows; ++r) out[r * n + j] = column[r];
        }
    }
}

void ColumnStrip::uploaded() {
    for (std::size_t i = 0; i < _tiles.size(); ++i) {
        Tile& tile = _tiles[i];
        tile.changed = false;
        // Only the newest tile is written to again.
        if (_keep == Keep::Newest && i + 1 < _tiles.size() && !tile.pixels.empty()) std::vector<std::uint32_t>().swap(tile.pixels);
    }
}

void ColumnStrip::changeAll() {
    for (Tile& tile : _tiles) tile.changed = !tile.pixels.empty();
}

std::int64_t ColumnStrip::columnsIn(Size plot, double columnsPerPoint) const {
    return std::llround((_horizontal ? plot.h : plot.w) * columnsPerPoint);
}

void ColumnStrip::dropPassed(Size plot, double columnsPerPoint) {
    const std::int64_t first = _columns - columnsIn(plot, columnsPerPoint);
    while (!_tiles.empty() && _tiles.front().start + _tiles.front().count <= first) _tiles.pop_front();
}

// The newest column sits at the edge where new audio enters, less the phase;
// everything else follows from its distance in columns.
Rect ColumnStrip::place(const Tile& tile, Size plot, double columnsPerPoint) const {
    // Distances from the entry edge to the tile's newer and older side
    const double newer = static_cast<double>(_columns - tile.start - tile.count) + _phase;
    const double older = static_cast<double>(_columns - tile.start) + _phase;
    const double at = (_reverse ? newer : static_cast<double>(columnsIn(plot, columnsPerPoint)) - older) / columnsPerPoint;
    const double length = static_cast<double>(tile.count) / columnsPerPoint;
    return _horizontal ? Rect{0.0, at, plot.w, length} : Rect{at, 0.0, length, plot.h};
}

JL_COMPONENT_END
