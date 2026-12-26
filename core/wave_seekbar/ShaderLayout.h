//
//  ShaderLayout.h
//  foo_wave_seekbar_mac
//
//  What the GPU designs' shaders are given: its layout in memory and the slots
//  it is bound to. The other side is struct U in common.metal; what the tables
//  hold is in TrackFeatures.h and docs/GPU-RENDERERS.md.
//

#pragma once

#include "wave_seekbar/TrackFeatures.h"
#include <cstddef>
#include <cstdint>
#include <type_traits>

JL_COMPONENT_BEGIN(wave_seekbar)

constexpr size_t kMaxParams = 8;
constexpr size_t kLiveBands = 512;       // log bands 30 Hz to 16 kHz, 0..1
constexpr size_t kLiveSamples = 2048;    // stereo, centred on now

// struct U: nothing but floats. Colours are linear sRGB. An array in a D3D
// constant buffer takes 16 bytes an element: declare each float there.
struct Uniforms {
    float w, h, scale;                          // the target in pixels, pixels per point
    float time, dt, frame;
    float t, dur, pos;                          // seconds, seconds, 0..1
    float playing;
    float mouseX, mouseY, hover;
    float sinceSeek, seekFrom;
    float bpm, beat;
    float cols, fineCount, fineRate, segCount;
    float bass, mid, high, onset, loud;         // now
    float dark;
    float bg[3], accent[3], hot[3];
    float centroid, correlation;                // now
    float params[kMaxParams];
};
static_assert(std::is_trivially_copyable_v<Uniforms> && std::is_standard_layout_v<Uniforms>);
static_assert(sizeof(Uniforms) == 46 * sizeof(float));
static_assert(offsetof(Uniforms, time) == 3 * 4);
static_assert(offsetof(Uniforms, t) == 6 * 4);
static_assert(offsetof(Uniforms, playing) == 9 * 4);
static_assert(offsetof(Uniforms, mouseX) == 10 * 4);
static_assert(offsetof(Uniforms, sinceSeek) == 13 * 4);
static_assert(offsetof(Uniforms, bpm) == 15 * 4);
static_assert(offsetof(Uniforms, cols) == 17 * 4);
static_assert(offsetof(Uniforms, bass) == 21 * 4);
static_assert(offsetof(Uniforms, dark) == 26 * 4);
static_assert(offsetof(Uniforms, bg) == 27 * 4);
static_assert(offsetof(Uniforms, accent) == 30 * 4);
static_assert(offsetof(Uniforms, hot) == 33 * 4);
static_assert(offsetof(Uniforms, centroid) == 36 * 4);
static_assert(offsetof(Uniforms, params) == 38 * 4);
// A D3D constant buffer's size is a multiple of 16
constexpr size_t kConstantBufferBytes = (sizeof(Uniforms) + 15) / 16 * 16;

// Buffers by slot
namespace bufferslot {
constexpr size_t kUniforms = 0;
constexpr size_t kLiveSpec = 1;             // float[kLiveBands]
constexpr size_t kLiveWave = 2;             // float2[kLiveSamples]: left, right
constexpr size_t kFineSpec = 3;             // uint8[fineCount * kFineBands], 0..255 for 0..1
constexpr size_t kFineFeat = 4;             // float4[fineCount]: bass, mid, high, onset
constexpr size_t kSegments = 5;             // float4[kMaxSegments]: start, end, kind, energy
constexpr size_t kIteration = 7;            // uint: which repeat of the pass
constexpr size_t kLiveSpecBytes = kLiveBands * sizeof(float);
constexpr size_t kLiveWaveBytes = kLiveSamples * 2 * sizeof(float);
static_assert(kLiveSpecBytes == 2048 && kLiveWaveBytes == 16384);
}

// Textures by slot: the track's tables, read with x = 0..1 over the track.
// The colours of track are floats of 32 bits, the others one float of 16.
namespace textureslot {
constexpr size_t kTrack = 0;                // kTrackColumns x kTrackRows
constexpr size_t kSpec = 1;                 // kTrackColumns x kSpecBands, row 0 the lowest
constexpr size_t kSsm = 2;                  // kSsmSize x kSsmSize
constexpr size_t kChroma = 3;               // kTrackColumns x kChromaBands, row 0 is A
constexpr size_t kTables = 4;
}

// A pass's own textures and buffers follow the common ones, in its order
constexpr size_t kFirstOwnSlot = 8;
constexpr size_t kMaxOwnSlots = 16;

// The registers in D3D11, where the slots above can't be kept: textures and
// buffers that are read share the t registers, and what a kernel writes has
// only u0 to u7.
//   b0  Uniforms        b1  the iteration
//   t   a texture that is read: its slot; a buffer: kBuffers + its slot
//   u   from u0 on, what the pass writes (PassSpec::writes): its textures in
//       their order, then its buffers. These take no t register, also when the
//       kernel reads them too.
// Nothing may be bound to a t and a u register or a target at once: unbind it
// between the pass that writes and the one that reads. A buffer whose stride is
// no multiple of 4 (kFineSpec, ushort) can't be a structured one: give it a typed view.
namespace d3d {
constexpr size_t kUniforms = 0, kIteration = 1;
constexpr size_t kBuffers = 32;
constexpr size_t kMaxWritten = 8;
static_assert(kBuffers >= kFirstOwnSlot + kMaxOwnSlots && kBuffers + kFirstOwnSlot + kMaxOwnSlots <= 128);
}

// What a kernel writes at the start of the buffer named in "counts"
struct DrawCounts {
    uint32_t vertices, instances;
};
// What an indirect draw reads, of Metal and of D3D11 alike
struct DrawArguments {
    uint32_t vertices, instances, firstVertex, firstInstance;
};
static_assert(sizeof(DrawCounts) == 8 && sizeof(DrawArguments) == 16);

JL_COMPONENT_END
