//
//  GpuEngine.mm
//  foo_wave_seekbar_mac
//

#import "GpuEngine.h"

#include <algorithm>
#include <exception>
#include <map>
#include <mutex>
#include <optional>

#include "GpuRendererSources.h"

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

std::string text(NSString* s) { return s.UTF8String ? s.UTF8String : ""; }

std::string describe(NSError* error) {
    return error ? text(error.localizedDescription) : std::string("unknown error");
}

// ---------- core's words in Metal's ----------

MTLPixelFormat pixelFormat(TextureFormat format) {
    switch (format) {
        case TextureFormat::Rgba16Float: return MTLPixelFormatRGBA16Float;
        case TextureFormat::Rgba32Float: return MTLPixelFormatRGBA32Float;
        case TextureFormat::R16Float: return MTLPixelFormatR16Float;
        case TextureFormat::R32Float: return MTLPixelFormatR32Float;
        case TextureFormat::Rg16Float: return MTLPixelFormatRG16Float;
        case TextureFormat::Rg32Float: return MTLPixelFormatRG32Float;
        case TextureFormat::Rgba8Unorm: return MTLPixelFormatRGBA8Unorm;
        case TextureFormat::R32Uint: return MTLPixelFormatR32Uint;
    }
}
MTLPrimitiveType primitiveType(Primitive primitive) {
    switch (primitive) {
        case Primitive::Point: return MTLPrimitiveTypePoint;
        case Primitive::Line: return MTLPrimitiveTypeLine;
        case Primitive::LineStrip: return MTLPrimitiveTypeLineStrip;
        case Primitive::Triangle: return MTLPrimitiveTypeTriangle;
        case Primitive::TriangleStrip: return MTLPrimitiveTypeTriangleStrip;
    }
}
MTLPrimitiveTopologyClass topologyClass(Primitive primitive) {
    switch (primitive) {
        case Primitive::Point: return MTLPrimitiveTopologyClassPoint;
        case Primitive::Line:
        case Primitive::LineStrip: return MTLPrimitiveTopologyClassLine;
        case Primitive::Triangle:
        case Primitive::TriangleStrip: return MTLPrimitiveTopologyClassTriangle;
    }
}

const NSUInteger kLimitSlot = 28;       // above a design's own

// The counts a design wrote become the arguments of its draw here, in a buffer no
// design can reach: whatever it wrote, no more is drawn than approach.json says.
const char* const kLimitCounts = R"(#include <metal_stdlib>
kernel void limitCounts(const device uint* wanted [[buffer(28)]], constant uint* most [[buffer(29)]], device uint* arguments [[buffer(30)]]) {
    arguments[0] = metal::min(wanted[0], most[0]);
    arguments[1] = metal::min(wanted[1], most[1]);
    arguments[2] = 0;
    arguments[3] = 0;
})";
static_assert(sizeof(MTLDrawPrimitivesIndirectArguments) == sizeof(DrawArguments), "limitCounts writes them");

// A design with its pipelines
struct Program final : CompiledDesign {
    struct Pipeline {
        id<MTLComputePipelineState> compute = nil;
        id<MTLRenderPipelineState> render = nil;
    };
    std::vector<Pipeline> pipelines;                    // by pass
    id<MTLComputePipelineState> limitCounts = nil;      // when a pass has counts

    bool build(id<MTLDevice> device, const char* shader, std::string& error);
    bool buildPass(const PassSpec& pass, id<MTLDevice> device, id<MTLLibrary> library, Pipeline& pipeline, std::string& error) const;
};

}  // namespace

// ---------- device ----------

id<MTLDevice> sharedDevice(std::string* reason) {
    struct Shared { id<MTLDevice> device; std::string reason; };
    static const Shared* shared = [] {
        auto* s = new Shared();
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) s->reason = "this Mac has no Metal device";
        else if (![device supportsFamily:MTLGPUFamilyMac2] && ![device supportsFamily:MTLGPUFamilyApple4])
            s->reason = text(device.name) + " is too old for the GPU designs";
        else if (!device.supports32BitFloatFiltering)
            s->reason = text(device.name) + " cannot filter 32-bit float textures";
        else if (device.readWriteTextureSupport == MTLReadWriteTextureTierNone)
            s->reason = text(device.name) + " has no read-write textures";
        else s->device = device;
        return s;
    }();
    if (reason) *reason = shared->reason;
    return shared->device;
}

// ---------- compiling ----------

bool Program::buildPass(const PassSpec& pass, id<MTLDevice> device, id<MTLLibrary> library, Pipeline& pipeline, std::string& error) const {
    const auto function = [&](const std::string& name) -> id<MTLFunction> {
        id<MTLFunction> f = name.empty() ? nil : [library newFunctionWithName:@(name.c_str())];
        if (!f) error = "no function " + name;
        return f;
    };
    NSError* failure = nil;
    if (pass.kind == PassKind::Compute) {
        id<MTLFunction> f = function(pass.kernel);
        if (!f) return false;
        pipeline.compute = [device newComputePipelineStateWithFunction:f error:&failure];
        if (!pipeline.compute) { error = describe(failure); return false; }
    } else if (pass.kind != PassKind::Mipmaps) {
        MTLRenderPipelineDescriptor* descriptor = [[MTLRenderPipelineDescriptor alloc] init];
        descriptor.vertexFunction = function(pass.vertex);
        if (!descriptor.vertexFunction) return false;
        descriptor.fragmentFunction = function(pass.fragment);
        if (!descriptor.fragmentFunction) return false;
        MTLRenderPipelineColorAttachmentDescriptor* color = descriptor.colorAttachments[0];
        color.pixelFormat = pass.target.index < 0 ? kScreenFormat : pixelFormat(design.textures[(size_t)pass.target.index].format);
        if (pass.blend != Blend::None) {
            const MTLBlendFactor rest = pass.blend == Blend::Add ? MTLBlendFactorOne : MTLBlendFactorOneMinusSourceAlpha;
            color.blendingEnabled = YES;
            color.sourceRGBBlendFactor = pass.blend == Blend::Alpha ? MTLBlendFactorSourceAlpha : MTLBlendFactorOne;
            color.destinationRGBBlendFactor = rest;
            color.sourceAlphaBlendFactor = MTLBlendFactorOne;
            color.destinationAlphaBlendFactor = rest;
        }
        descriptor.inputPrimitiveTopology = topologyClass(pass.primitive);
        pipeline.render = [device newRenderPipelineStateWithDescriptor:descriptor error:&failure];
        if (!pipeline.render) { error = describe(failure); return false; }
    }
    return true;
}

bool Program::build(id<MTLDevice> device, const char* shader, std::string& error) {
    NSString* code = [NSString stringWithUTF8String:(std::string(kCommonShaderSource) + "\n#line 1 \"shader.metal\"\n" + shader).c_str()];
    if (!code) { error = "the shader is not UTF-8"; return false; }
    MTLCompileOptions* options = [[MTLCompileOptions alloc] init];
    options.languageVersion = MTLLanguageVersion2_4;    // macOS 12
    NSError* failure = nil;
    id<MTLLibrary> library = [device newLibraryWithSource:code options:options error:&failure];
    if (!library) { error = describe(failure); return false; }

    for (const PassSpec& pass : design.passes) {
        Pipeline pipeline;
        std::string reason;
        if (!buildPass(pass, device, library, pipeline, reason)) {
            error = "pass " + std::to_string(pipelines.size()) + ": " + reason;
            return false;
        }
        if (pass.counts >= 0 && !limitCounts) {
            id<MTLLibrary> own = [device newLibraryWithSource:@(kLimitCounts) options:options error:&failure];
            id<MTLFunction> f = [own newFunctionWithName:@"limitCounts"];
            limitCounts = f ? [device newComputePipelineStateWithFunction:f error:&failure] : nil;
            if (!limitCounts) { error = describe(failure); return false; }
        }
        pipelines.push_back(pipeline);
    }
    return true;
}

namespace {

struct ProgramCache {
    std::mutex mutex;
    std::map<std::string, CompiledDesignPtr> programs;
};
ProgramCache& programCache() {
    static ProgramCache* cache = new ProgramCache();
    return *cache;
}

}  // namespace

CompiledDesignPtr compileProgram(const std::string& slug, std::string& error) {
    ProgramCache& cache = programCache();
    {
        std::lock_guard<std::mutex> lock(cache.mutex);
        const auto found = cache.programs.find(slug);
        if (found != cache.programs.end()) return found->second;
    }
    const auto designs = designSources();
    const auto source = std::ranges::find(designs, slug, [](const DesignSource& d) { return std::string_view(d.slug); });
    const ShaderSource* end = kShaderSources + kShaderSourceCount;
    const ShaderSource* shader = std::find_if(kShaderSources, end, [&](const ShaderSource& s) { return slug == s.slug; });
    if (source == designs.end() || shader == end) { error = "no GPU design named " + slug; return nullptr; }
    id<MTLDevice> device = sharedDevice(&error);
    if (!device) return nullptr;
    try {
        auto program = std::make_shared<Program>();
        std::string reason;
        std::optional<DesignProgram> design = readDesignProgram(*source, reason);
        bool built = design.has_value();
        if (built) {
            program->design = std::move(*design);
            @autoreleasepool { built = program->build(device, shader->shader, reason); }
        }
        if (!built) {
            error = readDesignInfo(*source).title + ": " + reason;
            return nullptr;
        }
        std::lock_guard<std::mutex> lock(cache.mutex);
        return cache.programs.emplace(slug, std::move(program)).first->second;
    } catch (const std::exception& e) {
        error = slug + ": " + e.what();
        return nullptr;
    }
}

void compileProgramAsync(const std::string& slug, std::function<bool()> wanted,
                         std::function<void(CompiledDesignPtr, const std::string&)> done) {
    static dispatch_queue_t queue = dispatch_queue_create("com.foobar2000.foo-jl-wave-seekbar.gpu-compile",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    const std::string name = slug;
    dispatch_async(queue, ^{
        if (wanted && !wanted()) return;
        std::string error;
        CompiledDesignPtr program = compileProgram(name, error);
        dispatch_async(dispatch_get_main_queue(), ^{ done(program, error); });
    });
}

// ---------- drawing ----------

namespace {

// One track's tables on the GPU
struct TrackData {
    FeaturesPtr features;
    id<MTLTexture> textures[textureslot::kTables] = {};
    id<MTLBuffer> fineSpec = nil, fineFeat = nil, segments = nil;

    static id<MTLTexture> table(id<MTLDevice> device, const std::vector<float>& values, size_t w, size_t h, MTLPixelFormat format) {
        MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:w height:h mipmapped:NO];
        d.usage = MTLTextureUsageShaderRead;
        id<MTLTexture> texture = [device newTextureWithDescriptor:d];
        if (!texture) return nil;
        const MTLRegion all = MTLRegionMake2D(0, 0, w, h);
        if (format == MTLPixelFormatRGBA32Float) {
            [texture replaceRegion:all mipmapLevel:0 withBytes:values.data() bytesPerRow:w * 16];
            return texture;
        }
        const std::vector<uint16_t> half = halfFloats(values);
        [texture replaceRegion:all mipmapLevel:0 withBytes:half.data() bytesPerRow:w * sizeof(uint16_t)];
        return texture;
    }

    bool load(id<MTLDevice> device, const FeaturesPtr& from) {
        const TrackFeatures& f = *from;
        features = from;
        fineSpec = nil;
        textures[textureslot::kTrack] = table(device, f.track, kTrackColumns, kTrackRows, MTLPixelFormatRGBA32Float);
        textures[textureslot::kSpec] = table(device, f.spec, kTrackColumns, kSpecBands, MTLPixelFormatR16Float);
        textures[textureslot::kSsm] = table(device, f.ssm, kSsmSize, kSsmSize, MTLPixelFormatR16Float);
        textures[textureslot::kChroma] = table(device, f.chroma, kTrackColumns, kChromaBands, MTLPixelFormatR16Float);
        fineFeat = [device newBufferWithBytes:f.fineFeat.data() length:f.fineFeat.size() * sizeof(float) options:MTLResourceStorageModeShared];
        segments = [device newBufferWithBytes:f.segments.data() length:f.segments.size() * sizeof(float) options:MTLResourceStorageModeShared];
        return std::all_of(std::begin(textures), std::end(textures), [](id<MTLTexture> t) { return t != nil; }) && fineFeat && segments;
    }

    // Up to 7 MB, so only for a design that reads it
    bool loadFineSpec(id<MTLDevice> device) {
        if (!fineSpec) fineSpec = [device newBufferWithBytes:features->fineSpec.data() length:features->fineSpec.size() options:MTLResourceStorageModeShared];
        return fineSpec != nil;
    }
};

// The encoder left open for the next pass. However encoding ends, it is closed:
// Metal aborts the process over one that is not.
struct OpenEncoder {
    id<MTLComputeCommandEncoder> compute = nil;
    id<MTLRenderCommandEncoder> render = nil;
    id<MTLTexture> target = nil;    // of render

    OpenEncoder() = default;
    OpenEncoder(const OpenEncoder&) = delete;
    OpenEncoder& operator=(const OpenEncoder&) = delete;
    ~OpenEncoder() { end(); }
    void end() {
        [compute endEncoding];
        [render endEncoding];
        compute = nil;
        render = nil;
        target = nil;
    }
};

}  // namespace

struct Renderer::Impl {
    struct Pair { id<MTLTexture> current = nil, next = nil; };

    id<MTLDevice> device;
    std::shared_ptr<const Program> program;
    std::unique_ptr<TrackData> track;
    std::vector<Pair> textures;
    std::vector<id<MTLBuffer>> buffers;
    std::vector<id<MTLBuffer>> arguments;   // of the passes with counts, by pass
    id<MTLBuffer> waves[kMaxFramesInFlight] = {};
    PixelSize size;
    DesignFrames frames;
    bool dirty = true;          // state must be cleared before it is used
    uint64_t encoded = 0;       // frames ever; picks the wave, also across a reset

    bool allocate(PixelSize target, std::string& error);
    bool clear(id<MTLCommandBuffer> commands);
    id<MTLTexture> texture(const TextureRef& ref) const {
        const Pair& p = textures[(size_t)ref.index];
        return ref.next ? p.next : p.current;
    }
    bool encodePasses(id<MTLCommandBuffer> commands, id<MTLTexture> target, const Uniforms& u, const FrameInput& in);
};

bool Renderer::Impl::allocate(PixelSize target, std::string& error) {
    textures.clear();
    buffers.clear();
    arguments.assign(program->design.passes.size(), nil);
    for (const TextureSpec& def : program->design.textures) {
        const PixelSize side = def.sizeFor(target);
        MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pixelFormat(def.format)
                                                                                     width:side.width height:side.height mipmapped:def.mip];
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
        d.storageMode = MTLStorageModePrivate;
        Pair pair;
        pair.current = [device newTextureWithDescriptor:d];
        if (def.pingpong) pair.next = [device newTextureWithDescriptor:d];
        if (!pair.current || (def.pingpong && !pair.next)) { error = "not enough graphics memory"; return false; }
        textures.push_back(pair);
    }
    for (const BufferSpec& def : program->design.buffers) {
        id<MTLBuffer> b = [device newBufferWithLength:def.count * def.stride options:MTLResourceStorageModePrivate];
        if (!b) { error = "not enough graphics memory"; return false; }
        buffers.push_back(b);
    }
    for (size_t i = 0; i < arguments.size(); ++i) {
        if (program->design.passes[i].counts < 0) continue;
        arguments[i] = [device newBufferWithLength:sizeof(MTLDrawPrimitivesIndirectArguments) options:MTLResourceStorageModePrivate];
        if (!arguments[i]) { error = "not enough graphics memory"; return false; }
    }
    return true;
}

bool Renderer::Impl::clear(id<MTLCommandBuffer> commands) {
    const auto clearTexture = [&](id<MTLTexture> texture) {
        for (NSUInteger level = 0; level < texture.mipmapLevelCount; ++level) {
            MTLRenderPassDescriptor* pass = [MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture = texture;
            pass.colorAttachments[0].level = level;
            pass.colorAttachments[0].loadAction = MTLLoadActionClear;
            pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
            id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
            if (!encoder) return false;
            [encoder endEncoding];
        }
        return true;
    };
    for (const Pair& pair : textures)
        if (!clearTexture(pair.current) || (pair.next && !clearTexture(pair.next))) return false;
    if (buffers.empty()) return true;
    id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
    if (!blit) return false;
    for (id<MTLBuffer> b : buffers) [blit fillBuffer:b range:NSMakeRange(0, b.length) value:0];
    [blit endEncoding];
    return true;
}

bool Renderer::Impl::encodePasses(id<MTLCommandBuffer> commands, id<MTLTexture> target, const Uniforms& u, const FrameInput& in) {
    const DesignProgram& design = program->design;
    id<MTLBuffer> wave = waves[encoded % kMaxFramesInFlight];
    if (program->design.usesLiveWave) {
        if (in.playing) memcpy(wave.contents, in.liveWave.data(), sizeof(in.liveWave));
        else memset(wave.contents, 0, sizeof(in.liveWave));
    }
    // Compute passes in a row share an encoder, as do draws into one texture:
    // Metal keeps their order, and nothing is stored and loaded again between them
    OpenEncoder open;
    for (size_t index = 0; index < design.passes.size(); ++index) {
        const PassSpec& pass = design.passes[index];
        const Program::Pipeline& pipeline = program->pipelines[index];
        if (!frames.runs(pass)) continue;
        if (pass.kind == PassKind::Mipmaps) {
            id<MTLTexture> t = texture(pass.textures[0]);
            if (t.mipmapLevelCount < 2) continue;
            open.end();
            id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
            if (!blit) return false;
            [blit generateMipmapsForTexture:t];
            [blit endEncoding];
            continue;
        }
        for (int round = 0; round < pass.repeat; ++round) {
            const uint32_t iteration = (uint32_t)round;
            if (pass.kind == PassKind::Compute) {
                if (!open.compute) {
                    open.end();
                    open.compute = [commands computeCommandEncoder];
                    if (!open.compute) return false;
                    id<MTLComputeCommandEncoder> e = open.compute;
                    [e setBytes:&u length:sizeof(u) atIndex:bufferslot::kUniforms];
                    if (program->design.usesLiveSpec) [e setBytes:in.liveSpec.data() length:sizeof(in.liveSpec) atIndex:bufferslot::kLiveSpec];
                    if (program->design.usesLiveWave) [e setBuffer:wave offset:0 atIndex:bufferslot::kLiveWave];
                    if (track->fineSpec) [e setBuffer:track->fineSpec offset:0 atIndex:bufferslot::kFineSpec];
                    [e setBuffer:track->fineFeat offset:0 atIndex:bufferslot::kFineFeat];
                    [e setBuffer:track->segments offset:0 atIndex:bufferslot::kSegments];
                    for (NSUInteger k = 0; k < textureslot::kTables; ++k) [e setTexture:track->textures[k] atIndex:k];
                }
                id<MTLComputeCommandEncoder> e = open.compute;
                [e setComputePipelineState:pipeline.compute];
                [e setBytes:&iteration length:sizeof(iteration) atIndex:bufferslot::kIteration];
                for (size_t k = 0; k < pass.buffers.size(); ++k) [e setBuffer:buffers[(size_t)pass.buffers[k]] offset:0 atIndex:kFirstOwnSlot + k];
                for (size_t k = 0; k < pass.textures.size(); ++k) [e setTexture:texture(pass.textures[k]) atIndex:kFirstOwnSlot + k];
                const PixelSize threads = design.threadsOf(pass, size);
                const MTLSize grid = MTLSizeMake(threads.width, threads.height, 1);
                const NSUInteger wide = pipeline.compute.threadExecutionWidth, most = pipeline.compute.maxTotalThreadsPerThreadgroup;
                [e dispatchThreads:grid threadsPerThreadgroup:grid.height > 1 ? MTLSizeMake(wide, std::max<NSUInteger>(1, most / wide), 1)
                                                                              : MTLSizeMake(std::min<NSUInteger>(most, 256), 1, 1)];
            } else {
                id<MTLTexture> to = pass.target.index < 0 ? target : texture(pass.target);
                const bool goesOn = open.render && open.target == to && pass.kind == PassKind::Draw && !pass.clear &&
                    std::none_of(pass.textures.begin(), pass.textures.end(), [&](const TextureRef& ref) { return texture(ref) == to; });
                if (!goesOn) {
                    open.end();
                    MTLRenderPassDescriptor* d = [MTLRenderPassDescriptor renderPassDescriptor];
                    d.colorAttachments[0].texture = to;
                    d.colorAttachments[0].loadAction = pass.clear ? MTLLoadActionClear : pass.kind == PassKind::Draw ? MTLLoadActionLoad : MTLLoadActionDontCare;
                    d.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
                    d.colorAttachments[0].storeAction = MTLStoreActionStore;
                    open.render = [commands renderCommandEncoderWithDescriptor:d];
                    if (!open.render) return false;
                    open.target = to;
                }
                id<MTLRenderCommandEncoder> e = open.render;
                const auto buffer = [&](id<MTLBuffer> b, NSUInteger slot) {
                    [e setVertexBuffer:b offset:0 atIndex:slot];
                    [e setFragmentBuffer:b offset:0 atIndex:slot];
                };
                const auto bytes = [&](const void* data, NSUInteger length, NSUInteger slot) {
                    [e setVertexBytes:data length:length atIndex:slot];
                    [e setFragmentBytes:data length:length atIndex:slot];
                };
                const auto bind = [&](id<MTLTexture> t, NSUInteger slot) {
                    [e setVertexTexture:t atIndex:slot];
                    [e setFragmentTexture:t atIndex:slot];
                };
                if (!goesOn) {
                    bytes(&u, sizeof(u), bufferslot::kUniforms);
                    if (program->design.usesLiveSpec) bytes(in.liveSpec.data(), sizeof(in.liveSpec), bufferslot::kLiveSpec);
                    if (program->design.usesLiveWave) buffer(wave, bufferslot::kLiveWave);
                    if (track->fineSpec) buffer(track->fineSpec, bufferslot::kFineSpec);
                    buffer(track->fineFeat, bufferslot::kFineFeat);
                    buffer(track->segments, bufferslot::kSegments);
                    for (NSUInteger k = 0; k < textureslot::kTables; ++k) bind(track->textures[k], k);
                }
                [e setRenderPipelineState:pipeline.render];
                bytes(&iteration, sizeof(iteration), bufferslot::kIteration);
                for (size_t k = 0; k < pass.buffers.size(); ++k) buffer(buffers[(size_t)pass.buffers[k]], kFirstOwnSlot + k);
                for (size_t k = 0; k < pass.textures.size(); ++k) bind(texture(pass.textures[k]), kFirstOwnSlot + k);
                if (pass.counts >= 0) [e drawPrimitives:primitiveType(pass.primitive) indirectBuffer:arguments[index] indirectBufferOffset:0];
                else [e drawPrimitives:primitiveType(pass.primitive) vertexStart:0 vertexCount:pass.vertices instanceCount:pass.instances];
            }
            for (int pair : pass.swaps) std::swap(textures[(size_t)pair].current, textures[(size_t)pair].next);
        }
        for (size_t drawn : pass.limits) {
            const PassSpec& draw = design.passes[drawn];
            const DrawCounts most = {(uint32_t)draw.vertices, (uint32_t)draw.instances};
            id<MTLComputeCommandEncoder> e = open.compute;
            [e setComputePipelineState:program->limitCounts];
            [e setBuffer:buffers[(size_t)draw.counts] offset:0 atIndex:kLimitSlot];
            [e setBytes:&most length:sizeof(most) atIndex:kLimitSlot + 1];
            [e setBuffer:arguments[drawn] offset:0 atIndex:kLimitSlot + 2];
            [e dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
            [e setBuffer:nil offset:0 atIndex:kLimitSlot + 2];
        }
    }
    return true;
}

Renderer::Renderer(id<MTLDevice> device) : _impl(new Impl()) { _impl->device = device; }
Renderer::~Renderer() = default;
void Renderer::reset() { _impl->dirty = true; }
void Renderer::ignoreSettles(bool ignore) { _impl->frames.ignoreSettles(ignore); }

bool Renderer::encode(id<MTLCommandBuffer> commands, id<MTLTexture> target, const CompiledDesignPtr& compiled,
                      const FeaturesPtr& features, const FrameInput& input, std::string& error) {
    Impl& s = *_impl;
    const auto program = std::static_pointer_cast<const Program>(compiled);     // compileProgram makes no other
    if (!s.device || !commands || !target || !program) { error = "nothing to draw with"; return false; }
    if (target.pixelFormat != kScreenFormat || target.width > kMaxTextureSide || target.height > kMaxTextureSide) { error = "unusable drawing target"; return false; }
    if (!usableFeatures(features.get())) { error = "the track has no usable analysis"; return false; }
    try {
        for (size_t i = 0; program->design.usesLiveWave && i < (size_t)kMaxFramesInFlight; ++i) {
            if (!s.waves[i]) s.waves[i] = [s.device newBufferWithLength:kLiveSamples * 2 * sizeof(float) options:MTLResourceStorageModeShared];
            if (!s.waves[i]) { error = "not enough graphics memory"; return false; }
        }
        if (!s.track || s.track->features != features) {
            s.dirty = true;
            s.track.reset();
            auto track = std::make_unique<TrackData>();
            if (!track->load(s.device, features)) { error = "not enough graphics memory"; return false; }
            s.track = std::move(track);
        }
        if (!program->design.usesFineSpec) s.track->fineSpec = nil;
        else if (!s.track->loadFineSpec(s.device)) { error = "not enough graphics memory"; return false; }
        const PixelSize size = {target.width, target.height};
        if (s.program != program || s.size != size) {
            s.dirty = true;
            s.program = program;
            s.size = {};                // until the new textures are there
            if (!s.allocate(size, error)) { s.program = nullptr; return false; }
            s.size = size;
        }
        if (s.dirty) {
            if (!s.clear(commands)) { error = "Metal gave no encoder"; return false; }
            s.frames.restart();
        }
        s.dirty = !s.encodePasses(commands, target, s.frames.next(input, *features, program->design.info, size), input);
        if (s.dirty) error = "Metal gave no encoder";
        else ++s.encoded;
        return !s.dirty;
    } catch (const std::exception& e) {
        s.dirty = true;
        error = e.what();
        return false;
    }
}

JL_COMPONENT_END
