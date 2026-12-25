//
//  DesignProgram.h
//  foo_wave_seekbar_mac
//
//  A GPU design as its approach.json describes it: the textures and buffers it
//  keeps and the passes that make a frame. The platform compiles the shader
//  functions named here and binds what ShaderLayout.h says. The format is in
//  docs/GPU-RENDERERS.md. A description that can't be drawn gives an error text.
//

#pragma once

#include "wave_seekbar/DesignChoice.h"
#include "wave_seekbar/DesignTable.h"
#include "wave_seekbar/ShaderLayout.h"

#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// All designs by number. Never destroyed: a drawing or compiling thread may
// still read them while the player exits.
const std::vector<DesignInfo> &designInfos();
const DesignInfo *designInfo(const std::string &slug);
// For designInfos: what one description says of itself
DesignInfo readDesignInfo(const DesignSource &source);

constexpr size_t kMaxTextureSide = 16384;
constexpr size_t kMaxBufferBytes = 64u << 20;
constexpr int kMaxSettles = 600;

struct PixelSize {
    size_t width = 0, height = 0;
    bool operator==(const PixelSize &) const = default;
};

enum class TextureFormat { Rgba16Float, Rgba32Float, R16Float, R32Float, Rg16Float, Rg32Float, Rgba8Unorm, R32Uint };

struct TextureSpec {
    std::string name;
    bool fixedSize = false;
    double w = 1, h = 1;            // pixels, or shares of the target
    size_t minW = 1, minH = 1;      // smallest size of a scaled one
    TextureFormat format = TextureFormat::Rgba16Float;
    bool pingpong = false;          // two of them: the current one and the next
    bool mip = false;

    PixelSize sizeFor(PixelSize target) const;
};
struct BufferSpec {
    std::string name;
    size_t count = 0, stride = 0;
};
struct TextureRef {
    int index = -1;                 // of the textures; -1 is the screen
    bool next = false;              // the half that becomes current after the pass
};

enum class PassKind { Compute, Fragment, Draw, Mipmaps };
enum class Grid { Target, Fixed, Texture, Buffer };
enum class Blend { None, Add, Alpha, Premultiplied };
enum class Primitive { Point, Line, LineStrip, Triangle, TriangleStrip };

struct PassSpec {
    PassKind kind = PassKind::Compute;
    std::string kernel;             // compute
    std::string vertex, fragment;   // fragment and draw
    int repeat = 1;
    int settles = 0;                // runs this many frames after a change, then its result stands; 0: always
    std::vector<TextureRef> textures;
    std::vector<int> buffers;
    PassWrites writes;              // which of them it writes; the others it only reads
    std::vector<int> swaps;         // ping-pong pairs written by the pass
    Grid grid = Grid::Target;       // compute: a thread for each pixel or element of it
    PixelSize threads{ 1, 1 };      // of a fixed one
    TextureRef gridTexture;
    int gridBuffer = 0;
    TextureRef target;              // fragment and draw
    bool clear = false;
    Blend blend = Blend::None;
    Primitive primitive = Primitive::Triangle;
    size_t vertices = 3, instances = 1;
    int counts = -1;                // buffer with the DrawCounts, those above at most
    std::vector<size_t> limits;     // compute: the later passes whose counts it wrote
};

struct DesignProgram {
    DesignInfo info;
    std::vector<TextureSpec> textures;
    std::vector<BufferSpec> buffers;
    std::vector<PassSpec> passes;
    bool usesLiveSpec = false, usesLiveWave = false, usesFineSpec = false;

    // The threads of a compute pass on a target of that size
    PixelSize threadsOf(const PassSpec &pass, PixelSize target) const;
};

std::optional<DesignProgram> readDesignProgram(const DesignSource &source, std::string &error);

JL_COMPONENT_END
