//
//  GpuEngine.mm
//  foo_wave_seekbar_mac
//

#import "GpuEngine.h"

#import <Accelerate/Accelerate.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <exception>
#include <map>
#include <mutex>

#include "GpuRendererSources.h"

namespace waveseek::gpu {

namespace {

// ---------- approach.json ----------

NSDictionary* asDictionary(id value) { return [value isKindOfClass:[NSDictionary class]] ? value : nil; }
NSArray* asArray(id value) { return [value isKindOfClass:[NSArray class]] ? value : nil; }
NSString* asString(id value) { return [value isKindOfClass:[NSString class]] ? value : nil; }
NSNumber* asNumber(id value) { return [value isKindOfClass:[NSNumber class]] ? value : nil; }
std::string text(NSString* s) { return s.UTF8String ? s.UTF8String : ""; }
bool isBoolean(id value) { return value && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID(); }
bool flag(NSDictionary* d, NSString* key) { return asNumber(d[key]).boolValue; }
float number(NSDictionary* d, NSString* key, float fallback) {
    NSNumber* n = asNumber(d[key]);
    return n ? n.floatValue : fallback;
}

NSDictionary* parseJson(const char* json) {
    NSData* data = [NSData dataWithBytes:json length:strlen(json)];
    return asDictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
}

const RendererSource* findSource(const std::string& slug) {
    for (size_t i = 0; i < kRendererSourceCount; ++i)
        if (slug == kRendererSources[i].slug) return &kRendererSources[i];
    return nullptr;
}

std::string describe(NSError* error) {
    return error ? text(error.localizedDescription) : std::string("unknown error");
}

// ---------- a design's parts, by index ----------

struct TextureDef {
    std::string name;
    bool fixedSize = false;
    double w = 1, h = 1;            // pixels, or shares of the target
    NSUInteger minW = 1, minH = 1;  // smallest size of a scaled one
    MTLPixelFormat format = MTLPixelFormatRGBA16Float;
    bool pingpong = false, mip = false;
};
struct BufferDef {
    std::string name;
    NSUInteger count = 0, stride = 0;
};
struct TextureRef {
    int index = -1;                 // of the definitions; -1 is the screen
    bool next = false;              // the half that becomes current after the pass
};

enum class PassKind { Compute, Fragment, Draw, Mipmaps };
enum class Grid { Target, Fixed, Texture, Buffer };

struct Pass {
    PassKind kind = PassKind::Compute;
    id<MTLComputePipelineState> compute = nil;
    id<MTLRenderPipelineState> render = nil;
    int repeat = 1;
    int settles = 0;                // runs this many frames after a change, then its result stands; 0: always
    std::vector<TextureRef> textures;
    std::vector<int> buffers;
    std::vector<int> swaps;         // ping-pong pairs written by the pass
    Grid grid = Grid::Target;       // compute
    MTLSize threads = MTLSizeMake(1, 1, 1);
    TextureRef gridTexture;
    int gridBuffer = 0;
    TextureRef target;              // fragment and draw
    bool clear = false;
    MTLPrimitiveType primitive = MTLPrimitiveTypeTriangle;
    NSUInteger vertices = 3, instances = 1;
    int counts = -1;                // buffer with the counts to draw, those above at most
    std::vector<size_t> limits;     // compute: the later passes whose counts it wrote
};

const NSUInteger kFirstOwnSlot = 8;     // of textures and buffers; the lower ones are common
const NSUInteger kMaxOwnSlots = 16;
const NSUInteger kMaxTextureSide = 16384;
const NSUInteger kMaxBufferBytes = 64u << 20;
const int kMaxSettles = 600;
const NSUInteger kCountsBytes = 2 * sizeof(uint32_t);   // vertices, instances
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
static_assert(sizeof(MTLDrawPrimitivesIndirectArguments) == 4 * sizeof(uint32_t), "limitCounts writes four uints");
const double kMaxBeats = 1 << 22;       // from the anchor; up to there a float still counts half beats one by one

struct FormatName { const char* name; MTLPixelFormat format; };
const FormatName kFormats[] = {
    {"rgba16f", MTLPixelFormatRGBA16Float}, {"rgba32f", MTLPixelFormatRGBA32Float},
    {"r16f", MTLPixelFormatR16Float},       {"r32f", MTLPixelFormatR32Float},
    {"rg16f", MTLPixelFormatRG16Float},     {"rg32f", MTLPixelFormatRG32Float},
    {"rgba8", MTLPixelFormatRGBA8Unorm},    {"r32u", MTLPixelFormatR32Uint},
};

// The shaders' struct U: all floats, in common.metal's order
struct Uniforms {
    float w, h, scale;
    float time, dt, frame;
    float t, dur, pos;
    float playing;
    float mouseX, mouseY, hover;
    float sinceSeek, seekFrom;
    float bpm, beat;
    float cols, fineCount, fineRate, segCount;
    float bass, mid, high, onset, loud;
    float dark;
    float bg[3], accent[3], hot[3];
    float centroid, correlation;
    float params[kMaxParams];
};
static_assert(sizeof(Uniforms) == 46 * sizeof(float), "must match struct U in common.metal");

}  // namespace

class Program {
public:
    const Design* design = nullptr;
    std::vector<TextureDef> textures;
    std::vector<BufferDef> buffers;
    std::vector<Pass> passes;
    id<MTLComputePipelineState> limitCounts = nil;      // when a pass has counts
    bool usesLiveSpec = false, usesLiveWave = false, usesFineSpec = false;

    bool build(id<MTLDevice> device, const RendererSource& source, std::string& error);

private:
    int findTexture(const std::string& name) const {
        for (size_t i = 0; i < textures.size(); ++i) if (textures[i].name == name) return (int)i;
        return -1;
    }
    int findBuffer(const std::string& name) const {
        for (size_t i = 0; i < buffers.size(); ++i) if (buffers[i].name == name) return (int)i;
        return -1;
    }
    bool resolve(std::string name, TextureRef& ref) const {
        const std::string suffix = ".next";
        ref.next = name.size() > suffix.size() && name.compare(name.size() - suffix.size(), suffix.size(), suffix) == 0;
        if (ref.next) name.resize(name.size() - suffix.size());
        ref.index = findTexture(name);
        return ref.index >= 0 && (!ref.next || textures[(size_t)ref.index].pingpong);
    }
    bool readDefinitions(NSDictionary* json, std::string& error);
    bool readPass(NSDictionary* json, id<MTLDevice> device, id<MTLLibrary> library, Pass& pass, std::string& error);
};

// ---------- designs ----------

const std::vector<Design>& designs() {
    // Never destroyed: a render or compile queue may still read it while the app exits
    static const std::vector<Design>* list = [] {
        auto* all = new std::vector<Design>();
        @autoreleasepool {
            for (size_t i = 0; i < kRendererSourceCount; ++i) {
                const RendererSource& source = kRendererSources[i];
                NSDictionary* json = parseJson(source.json);
                Design d;
                d.slug = source.slug;
                d.number = source.number;
                d.title = text(asString(json[@"title"]));
                if (d.title.empty()) d.title = d.slug;
                d.tagline = text(asString(json[@"tagline"]));
                d.category = text(asString(json[@"category"]));
                d.nativeResolution = flag(json, @"nativeResolution");
                for (id entry in asArray(json[@"params"])) {
                    NSDictionary* p = asDictionary(entry);
                    if (!p || d.params.size() == kMaxParams) break;
                    DesignParam param;
                    param.name = text(asString(p[@"name"]));
                    param.label = text(asString(p[@"label"]));
                    if (param.label.empty()) param.label = param.name;
                    param.minValue = number(p, @"min", 0);
                    param.maxValue = std::max(number(p, @"max", 1), param.minValue);
                    param.defaultValue = std::clamp(number(p, @"default", 0), param.minValue, param.maxValue);
                    d.params.push_back(std::move(param));
                }
                all->push_back(std::move(d));
            }
        }
        std::sort(all->begin(), all->end(), [](const Design& a, const Design& b) { return a.number < b.number; });
        return all;
    }();
    return *list;
}

const Design* findDesign(const std::string& slug) {
    for (const Design& d : designs()) if (d.slug == slug) return &d;
    return nullptr;
}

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

bool Program::readDefinitions(NSDictionary* json, std::string& error) {
    for (id entry in asArray(json[@"textures"])) {
        NSDictionary* d = asDictionary(entry);
        TextureDef t;
        t.name = text(asString(d[@"name"]));
        const std::string format = asString(d[@"format"]) ? text(d[@"format"]) : "rgba16f";
        const FormatName* found = std::find_if(std::begin(kFormats), std::end(kFormats),
                                               [&](const FormatName& f) { return format == f.name; });
        NSArray* size = asArray(d[@"size"]);
        NSArray* dims = size ?: asArray(d[@"scale"]);
        NSArray* least = asArray(d[@"min"]);
        if (t.name.empty() || found == std::end(kFormats)) { error = "bad texture " + t.name; return false; }
        t.format = found->format;
        t.fixedSize = size != nil;
        if (dims) {
            if (dims.count != 2 || !asNumber(dims[0]) || !asNumber(dims[1])) { error = "bad size of texture " + t.name; return false; }
            t.w = [dims[0] doubleValue];
            t.h = [dims[1] doubleValue];
        }
        if (least) {
            if (least.count != 2 || !asNumber(least[0]) || !asNumber(least[1])) { error = "bad size of texture " + t.name; return false; }
            t.minW = std::clamp<NSUInteger>([least[0] unsignedIntegerValue], 1, 4096);
            t.minH = std::clamp<NSUInteger>([least[1] unsignedIntegerValue], 1, 4096);
        }
        const double most = t.fixedSize ? (double)kMaxTextureSide : 1.0;
        if (!(t.w > 0 && t.w <= most && t.h > 0 && t.h <= most)) { error = "bad size of texture " + t.name; return false; }
        t.pingpong = flag(d, @"pingpong");
        t.mip = flag(d, @"mip");
        textures.push_back(std::move(t));
    }
    for (id entry in asArray(json[@"buffers"])) {
        NSDictionary* d = asDictionary(entry);
        BufferDef b;
        b.name = text(asString(d[@"name"]));
        b.count = asNumber(d[@"count"]).unsignedIntegerValue;
        b.stride = asNumber(d[@"stride"]).unsignedIntegerValue;
        if (b.name.empty() || b.count == 0 || b.stride == 0 || b.count > kMaxBufferBytes || b.stride > kMaxBufferBytes / b.count) {
            error = "bad buffer " + b.name;
            return false;
        }
        buffers.push_back(std::move(b));
    }
    return true;
}

bool Program::readPass(NSDictionary* json, id<MTLDevice> device, id<MTLLibrary> library, Pass& pass, std::string& error) {
    const std::string type = text(asString(json[@"type"]));
    if (id settles = json[@"settles"]) {
        const double n = isBoolean(settles) ? 0 : asNumber(settles).doubleValue;
        if (!(n >= 1 && n <= kMaxSettles && n == std::floor(n))) { error = "bad settles"; return false; }
        pass.settles = (int)n;
    }
    if (type == "mipmaps") {
        pass.kind = PassKind::Mipmaps;
        TextureRef ref;
        if (!resolve(text(asString(json[@"tex"])), ref) || !textures[(size_t)ref.index].mip) { error = "mipmaps of an unknown texture"; return false; }
        pass.textures.push_back(ref);
        return true;
    }
    if (type == "compute") pass.kind = PassKind::Compute;
    else if (type == "fragment") pass.kind = PassKind::Fragment;
    else if (type == "draw") pass.kind = PassKind::Draw;
    else { error = "unknown type \"" + type + "\""; return false; }

    if (json[@"counts"] && pass.kind != PassKind::Draw) { error = "counts are for draws"; return false; }
    pass.repeat = std::clamp((int)number(json, @"repeat", 1), 1, 64);
    for (id name in asArray(json[@"tex"])) {
        TextureRef ref;
        if (!resolve(text(asString(name)), ref)) { error = "no texture " + text(asString(name)); return false; }
        pass.textures.push_back(ref);
    }
    for (id name in asArray(json[@"buf"])) {
        const int index = findBuffer(text(asString(name)));
        if (index < 0) { error = "no buffer " + text(asString(name)); return false; }
        pass.buffers.push_back(index);
    }
    if (pass.textures.size() > kMaxOwnSlots || pass.buffers.size() > kMaxOwnSlots) { error = "too many textures or buffers"; return false; }

    const auto function = [&](NSString* name) -> id<MTLFunction> {
        id<MTLFunction> f = name ? [library newFunctionWithName:name] : nil;
        if (!f) error = "no function " + text(name);
        return f;
    };
    NSError* failure = nil;
    if (pass.kind == PassKind::Compute) {
        id<MTLFunction> f = function(asString(json[@"fn"]));
        if (!f) return false;
        pass.compute = [device newComputePipelineStateWithFunction:f error:&failure];
        if (!pass.compute) { error = describe(failure); return false; }
        id threads = json[@"threads"];
        if (NSArray* fixed = asArray(threads)) {
            if (fixed.count < 1 || !asNumber(fixed[0]) || (fixed.count > 1 && !asNumber(fixed[1]))) { error = "bad threads"; return false; }
            pass.grid = Grid::Fixed;
            pass.threads = MTLSizeMake([fixed[0] unsignedIntegerValue], fixed.count > 1 ? [fixed[1] unsignedIntegerValue] : 1, 1);
            if (pass.threads.width < 1 || pass.threads.height < 1 || pass.threads.width > (1u << 24) || pass.threads.height > (1u << 16)) { error = "bad threads"; return false; }
        } else if (NSString* named = asString(threads)) {
            const std::string s = text(named);
            if (s.compare(0, 4, "tex:") == 0 && resolve(s.substr(4), pass.gridTexture)) pass.grid = Grid::Texture;
            else if (s.compare(0, 7, "buffer:") == 0 && (pass.gridBuffer = findBuffer(s.substr(7))) >= 0) pass.grid = Grid::Buffer;
            else { error = "bad threads " + s; return false; }
        }
    } else {
        const bool draw = pass.kind == PassKind::Draw;
        MTLRenderPipelineDescriptor* descriptor = [[MTLRenderPipelineDescriptor alloc] init];
        descriptor.vertexFunction = function(draw ? asString(json[@"vs"]) : @"fullscreen");
        if (!descriptor.vertexFunction) return false;
        descriptor.fragmentFunction = function(asString(draw ? json[@"fs"] : json[@"fn"]));
        if (!descriptor.fragmentFunction) return false;
        const std::string target = text(asString(json[@"target"]));
        if (target != "screen" && !resolve(target, pass.target)) { error = "unknown target " + target; return false; }
        if (pass.settles && pass.target.index < 0) { error = "a pass to the screen cannot settle"; return false; }
        MTLRenderPipelineColorAttachmentDescriptor* color = descriptor.colorAttachments[0];
        color.pixelFormat = pass.target.index < 0 ? kScreenFormat : textures[(size_t)pass.target.index].format;
        const std::string blend = asString(json[@"blend"]) ? text(json[@"blend"]) : "none";
        if (blend == "add" || blend == "alpha" || blend == "premul") {
            const MTLBlendFactor rest = blend == "add" ? MTLBlendFactorOne : MTLBlendFactorOneMinusSourceAlpha;
            color.blendingEnabled = YES;
            color.sourceRGBBlendFactor = blend == "alpha" ? MTLBlendFactorSourceAlpha : MTLBlendFactorOne;
            color.destinationRGBBlendFactor = rest;
            color.sourceAlphaBlendFactor = MTLBlendFactorOne;
            color.destinationAlphaBlendFactor = rest;
        } else if (blend != "none") { error = "unknown blend " + blend; return false; }
        if (flag(json, @"depth")) { error = "depth is not supported"; return false; }
        pass.clear = flag(json, @"clear");
        if (draw) {
            static const std::map<std::string, MTLPrimitiveType>* kinds = new std::map<std::string, MTLPrimitiveType>{
                {"point", MTLPrimitiveTypePoint}, {"line", MTLPrimitiveTypeLine}, {"lineStrip", MTLPrimitiveTypeLineStrip},
                {"triangle", MTLPrimitiveTypeTriangle}, {"triangleStrip", MTLPrimitiveTypeTriangleStrip}};
            const auto kind = kinds->find(asString(json[@"prim"]) ? text(json[@"prim"]) : "triangle");
            if (kind == kinds->end()) { error = "unknown prim"; return false; }
            pass.primitive = kind->second;
            const float vertices = number(json, @"count", 3), instances = number(json, @"instances", 1);
            if (!(vertices >= 1 && vertices <= 1e7f && instances >= 1 && instances <= 1e7f)) { error = "bad count"; return false; }
            pass.vertices = (NSUInteger)vertices;
            pass.instances = (NSUInteger)instances;
            if (id counts = json[@"counts"]) {
                pass.counts = findBuffer(text(asString(counts)));
                if (pass.counts < 0) { error = "no buffer for the counts"; return false; }
                const BufferDef& b = buffers[(size_t)pass.counts];
                if (b.count * b.stride < kCountsBytes) { error = "the buffer " + b.name + " is too small for counts"; return false; }
            }
        }
        descriptor.inputPrimitiveTopology = pass.primitive == MTLPrimitiveTypePoint ? MTLPrimitiveTopologyClassPoint
            : (pass.primitive == MTLPrimitiveTypeLine || pass.primitive == MTLPrimitiveTypeLineStrip) ? MTLPrimitiveTopologyClassLine
            : MTLPrimitiveTopologyClassTriangle;
        pass.render = [device newRenderPipelineStateWithDescriptor:descriptor error:&failure];
        if (!pass.render) { error = describe(failure); return false; }
    }
    // A pass that touched the other half of a pair makes it the current one
    const auto swap = [&](const TextureRef& ref) {
        if (ref.next && std::find(pass.swaps.begin(), pass.swaps.end(), ref.index) == pass.swaps.end()) pass.swaps.push_back(ref.index);
    };
    for (const TextureRef& ref : pass.textures) swap(ref);
    swap(pass.target);
    return true;
}

bool Program::build(id<MTLDevice> device, const RendererSource& source, std::string& error) {
    NSDictionary* json = parseJson(source.json);
    if (!json) { error = "approach.json is not an object"; return false; }
    if (json[@"nativeResolution"] && !isBoolean(json[@"nativeResolution"])) { error = "bad nativeResolution"; return false; }
    if (!readDefinitions(json, error)) return false;

    const std::string shader = source.shader;
    usesLiveSpec = shader.find("[[buffer(1)]]") != std::string::npos;
    usesLiveWave = shader.find("[[buffer(2)]]") != std::string::npos;
    usesFineSpec = shader.find("[[buffer(3)]]") != std::string::npos;
    NSString* code = [NSString stringWithUTF8String:(std::string(kCommonShaderSource) + "\n#line 1 \"shader.metal\"\n" + shader).c_str()];
    if (!code) { error = "the shader is not UTF-8"; return false; }
    MTLCompileOptions* options = [[MTLCompileOptions alloc] init];
    options.languageVersion = MTLLanguageVersion2_4;    // macOS 12
    NSError* failure = nil;
    id<MTLLibrary> library = [device newLibraryWithSource:code options:options error:&failure];
    if (!library) { error = describe(failure); return false; }

    int index = 0;
    for (id entry in asArray(json[@"passes"])) {
        Pass pass;
        std::string reason;
        if (!readPass(asDictionary(entry), device, library, pass, reason)) {
            error = "pass " + std::to_string(index) + ": " + reason;
            return false;
        }
        if (pass.counts >= 0) {
            // The last kernel before it that has the buffer
            const auto writer = std::find_if(passes.rbegin(), passes.rend(), [&](const Pass& p) {
                return p.kind == PassKind::Compute && std::find(p.buffers.begin(), p.buffers.end(), pass.counts) != p.buffers.end(); });
            if (writer == passes.rend()) { error = "pass " + std::to_string(index) + ": no kernel before it writes the counts"; return false; }
            writer->limits.push_back(passes.size());
        }
        if (pass.counts >= 0 && !limitCounts) {
            id<MTLLibrary> own = [device newLibraryWithSource:@(kLimitCounts) options:options error:&failure];
            id<MTLFunction> f = [own newFunctionWithName:@"limitCounts"];
            limitCounts = f ? [device newComputePipelineStateWithFunction:f error:&failure] : nil;
            if (!limitCounts) { error = describe(failure); return false; }
        }
        passes.push_back(std::move(pass));
        ++index;
    }
    if (passes.empty() || (passes.back().kind != PassKind::Fragment && passes.back().kind != PassKind::Draw) || passes.back().target.index >= 0) {
        error = "the last pass must draw to the screen";
        return false;
    }
    return true;
}

namespace {

struct ProgramCache {
    std::mutex mutex;
    std::map<std::string, ProgramPtr> programs;
};
ProgramCache& programCache() {
    static ProgramCache* cache = new ProgramCache();
    return *cache;
}

}  // namespace

ProgramPtr compileProgram(const std::string& slug, std::string& error) {
    ProgramCache& cache = programCache();
    {
        std::lock_guard<std::mutex> lock(cache.mutex);
        const auto found = cache.programs.find(slug);
        if (found != cache.programs.end()) return found->second;
    }
    const RendererSource* source = findSource(slug);
    if (!source) { error = "no GPU design named " + slug; return nullptr; }
    id<MTLDevice> device = sharedDevice(&error);
    if (!device) return nullptr;
    try {
        auto program = std::make_shared<Program>();
        program->design = findDesign(slug);
        std::string reason;
        bool built;
        @autoreleasepool { built = program->build(device, *source, reason); }
        if (!built || !program->design) {
            error = program->design ? program->design->title + ": " + reason : reason;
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
                         std::function<void(ProgramPtr, const std::string&)> done) {
    static dispatch_queue_t queue = dispatch_queue_create("com.foobar2000.foo-jl-wave-seekbar.gpu-compile",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    const std::string name = slug;
    dispatch_async(queue, ^{
        if (wanted && !wanted()) return;
        std::string error;
        ProgramPtr program = compileProgram(name, error);
        dispatch_async(dispatch_get_main_queue(), ^{ done(program, error); });
    });
}

// ---------- drawing ----------

namespace {

// One track's tables on the GPU
struct TrackData {
    std::shared_ptr<const TrackFeatures> features;
    id<MTLTexture> textures[4] = {nil, nil, nil, nil};   // track, spec, ssm, chroma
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
        std::vector<uint16_t> half(w * h);
        vImage_Buffer from = {const_cast<float*>(values.data()), h, w, w * sizeof(float)};
        vImage_Buffer to = {half.data(), h, w, w * sizeof(uint16_t)};
        if (vImageConvert_PlanarFtoPlanar16F(&from, &to, kvImageNoFlags) != kvImageNoError) return nil;
        [texture replaceRegion:all mipmapLevel:0 withBytes:half.data() bytesPerRow:w * sizeof(uint16_t)];
        return texture;
    }

    bool load(id<MTLDevice> device, const std::shared_ptr<const TrackFeatures>& from) {
        const TrackFeatures& f = *from;
        features = from;
        fineSpec = nil;
        textures[0] = table(device, f.track, kTrackColumns, kTrackRows, MTLPixelFormatRGBA32Float);
        textures[1] = table(device, f.spec, kTrackColumns, kSpecBands, MTLPixelFormatR16Float);
        textures[2] = table(device, f.ssm, kSsmSize, kSsmSize, MTLPixelFormatR16Float);
        textures[3] = table(device, f.chroma, kTrackColumns, kChromaBands, MTLPixelFormatR16Float);
        fineFeat = [device newBufferWithBytes:f.fineFeat.data() length:f.fineFeat.size() * sizeof(float) options:MTLResourceStorageModeShared];
        segments = [device newBufferWithBytes:f.segments.data() length:f.segments.size() * sizeof(float) options:MTLResourceStorageModeShared];
        return textures[0] && textures[1] && textures[2] && textures[3] && fineFeat && segments;
    }

    // Up to 7 MB, so only for a design that reads it
    bool loadFineSpec(id<MTLDevice> device) {
        if (!fineSpec) fineSpec = [device newBufferWithBytes:features->fineSpec.data() length:features->fineSpec.size() options:MTLResourceStorageModeShared];
        return fineSpec != nil;
    }
};

// The shaders' "now" values
float fineValue(const TrackFeatures& f, double t, size_t k) {
    const double x = std::clamp(t * f.fineRate, 0.0, (double)(f.fineCount - 1));
    const size_t i = (size_t)x, j = std::min(i + 1, f.fineCount - 1);
    const float r = (float)(x - (double)i);
    return f.fineFeat[i * 4 + k] * (1 - r) + f.fineFeat[j * 4 + k] * r;
}
float columnValue(const TrackFeatures& f, double pos, size_t row, size_t k) {
    const size_t c = (size_t)std::clamp(pos * (double)kTrackColumns, 0.0, (double)(kTrackColumns - 1));
    return f.track[(row * kTrackColumns + c) * 4 + k];
}
double finite(double v, double fallback) { return std::isfinite(v) ? v : fallback; }

// What a pass that settles may depend on: all but the values of the moment
Uniforms settledPart(Uniforms u) {
    u.time = u.dt = u.frame = u.t = u.pos = u.playing = u.beat = 0;
    u.mouseX = u.mouseY = u.hover = u.sinceSeek = u.seekFrom = 0;
    u.bass = u.mid = u.high = u.onset = u.loud = u.centroid = u.correlation = 0;
    return u;
}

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
    ProgramPtr program;
    std::unique_ptr<TrackData> track;
    std::vector<Pair> textures;
    std::vector<id<MTLBuffer>> buffers;
    std::vector<id<MTLBuffer>> arguments;   // of the passes with counts, by pass
    id<MTLBuffer> waves[kMaxFramesInFlight] = {};
    size_t width = 0, height = 0;
    double time = 0;
    uint64_t frame = 0;
    bool dirty = true;          // state must be cleared before it is used
    uint64_t encoded = 0;       // frames ever; picks the wave, also across a reset
    Uniforms settledFor = {};   // what the settled passes were made for
    int settledFrames = 0;      // since then
    bool ignoreSettles = false;

    bool allocate(size_t w, size_t h, std::string& error);
    bool clear(id<MTLCommandBuffer> commands);
    Uniforms uniforms(const FrameInput& in) const;
    id<MTLTexture> texture(const TextureRef& ref) const {
        const Pair& p = textures[(size_t)ref.index];
        return ref.next ? p.next : p.current;
    }
    bool encodePasses(id<MTLCommandBuffer> commands, id<MTLTexture> target, const Uniforms& u, const FrameInput& in);
};

bool Renderer::Impl::allocate(size_t w, size_t h, std::string& error) {
    textures.clear();
    buffers.clear();
    arguments.assign(program->passes.size(), nil);
    for (const TextureDef& def : program->textures) {
        const auto side = [](double share, size_t of, NSUInteger least) {
            return std::min(std::max((NSUInteger)(share * (double)of), least), kMaxTextureSide);
        };
        const NSUInteger tw = def.fixedSize ? (NSUInteger)def.w : side(def.w, w, def.minW);
        const NSUInteger th = def.fixedSize ? (NSUInteger)def.h : side(def.h, h, def.minH);
        MTLTextureDescriptor* d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:def.format width:tw height:th mipmapped:def.mip];
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
        d.storageMode = MTLStorageModePrivate;
        Pair pair;
        pair.current = [device newTextureWithDescriptor:d];
        if (def.pingpong) pair.next = [device newTextureWithDescriptor:d];
        if (!pair.current || (def.pingpong && !pair.next)) { error = "not enough graphics memory"; return false; }
        textures.push_back(pair);
    }
    for (const BufferDef& def : program->buffers) {
        id<MTLBuffer> b = [device newBufferWithLength:def.count * def.stride options:MTLResourceStorageModePrivate];
        if (!b) { error = "not enough graphics memory"; return false; }
        buffers.push_back(b);
    }
    for (size_t i = 0; i < arguments.size(); ++i) {
        if (program->passes[i].counts < 0) continue;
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

Uniforms Renderer::Impl::uniforms(const FrameInput& in) const {
    const TrackFeatures& f = *track->features;
    const double t = std::clamp(finite(in.position, 0), 0.0, f.duration);
    // Where the owner's cursor is, also when the file's stated length is off
    const double length = std::isfinite(in.duration) && in.duration > 0 ? in.duration : f.duration;
    const double pos = std::clamp(finite(in.position, 0) / length, 0.0, 1.0);
    // A grid from far outside the track is damaged, and its beats too large to be counted in floats
    const auto countable = [&](double tempo, double from) {
        return std::max(std::fabs(from), std::fabs(f.duration - from)) * std::clamp(tempo, 20.0, 1000.0) / 60 <= kMaxBeats;
    };
    const bool ownGrid = in.bpm > 0 && std::isfinite(in.bpm) && std::isfinite(in.beatAnchor) && countable(in.bpm, in.beatAnchor);
    double bpm = ownGrid ? in.bpm : f.bpm;
    double anchor = ownGrid ? in.beatAnchor : finite(f.beatOffset, 0);
    if (!(bpm >= 20 && bpm <= 1000)) bpm = 120;
    if (!countable(bpm, anchor)) anchor = 0;
    const float playing = in.playing ? 1.0f : 0.0f;

    Uniforms u = {};
    u.w = (float)width; u.h = (float)height; u.scale = in.scale > 0 ? in.scale : 1;
    u.time = (float)time; u.dt = (float)std::clamp(finite(in.dt, 0), 0.0, 0.1); u.frame = (float)frame;
    u.t = (float)t; u.dur = (float)f.duration; u.pos = (float)pos;
    u.playing = playing;
    u.mouseX = in.mouseX; u.mouseY = in.mouseY; u.hover = std::clamp(in.hover, 0.0f, 1.0f);
    u.sinceSeek = (float)std::clamp(finite(in.sinceSeek, 1000), 0.0, 1000.0);
    u.seekFrom = (float)std::clamp(finite(in.seekFrom, 0), 0.0, 1.0);
    u.bpm = (float)bpm; u.beat = (float)((t - anchor) * bpm / 60.0);
    u.cols = (float)kTrackColumns; u.fineCount = (float)f.fineCount; u.fineRate = (float)f.fineRate; u.segCount = (float)f.segmentCount;
    u.bass = fineValue(f, t, 0) * playing; u.mid = fineValue(f, t, 1) * playing;
    u.high = fineValue(f, t, 2) * playing; u.onset = fineValue(f, t, 3) * playing;
    u.loud = columnValue(f, pos, 2, 3) * playing;
    u.dark = in.dark ? 1 : 0;
    std::copy(in.background.begin(), in.background.end(), u.bg);
    std::copy(in.accent.begin(), in.accent.end(), u.accent);
    std::copy(in.hot.begin(), in.hot.end(), u.hot);
    u.centroid = columnValue(f, pos, 3, 1);
    u.correlation = columnValue(f, pos, 1, 3);
    const std::vector<DesignParam>& params = program->design->params;
    for (size_t i = 0; i < params.size(); ++i)
        u.params[i] = std::clamp((float)finite(in.params[i], params[i].defaultValue), params[i].minValue, params[i].maxValue);
    return u;
}

bool Renderer::Impl::encodePasses(id<MTLCommandBuffer> commands, id<MTLTexture> target, const Uniforms& u, const FrameInput& in) {
    id<MTLBuffer> wave = waves[encoded % kMaxFramesInFlight];
    if (program->usesLiveWave) {
        if (in.playing) memcpy(wave.contents, in.liveWave.data(), sizeof(in.liveWave));
        else memset(wave.contents, 0, sizeof(in.liveWave));
    }
    const Uniforms now = settledPart(u);
    if (frame == 1 || memcmp(&now, &settledFor, sizeof(now)) != 0) { settledFor = now; settledFrames = 0; }
    settledFrames = std::min(settledFrames + 1, kMaxSettles + 1);

    // Compute passes in a row share an encoder, as do draws into one texture:
    // Metal keeps their order, and nothing is stored and loaded again between them
    OpenEncoder open;
    for (size_t index = 0; index < program->passes.size(); ++index) {
        const Pass& pass = program->passes[index];
        if (pass.settles && settledFrames > pass.settles && !ignoreSettles) continue;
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
                    [e setBytes:&u length:sizeof(u) atIndex:0];
                    if (program->usesLiveSpec) [e setBytes:in.liveSpec.data() length:sizeof(in.liveSpec) atIndex:1];
                    if (program->usesLiveWave) [e setBuffer:wave offset:0 atIndex:2];
                    if (track->fineSpec) [e setBuffer:track->fineSpec offset:0 atIndex:3];
                    [e setBuffer:track->fineFeat offset:0 atIndex:4];
                    [e setBuffer:track->segments offset:0 atIndex:5];
                    for (NSUInteger k = 0; k < 4; ++k) [e setTexture:track->textures[k] atIndex:k];
                }
                id<MTLComputeCommandEncoder> e = open.compute;
                [e setComputePipelineState:pass.compute];
                [e setBytes:&iteration length:sizeof(iteration) atIndex:7];
                for (size_t k = 0; k < pass.buffers.size(); ++k) [e setBuffer:buffers[(size_t)pass.buffers[k]] offset:0 atIndex:kFirstOwnSlot + k];
                for (size_t k = 0; k < pass.textures.size(); ++k) [e setTexture:texture(pass.textures[k]) atIndex:kFirstOwnSlot + k];
                MTLSize grid = pass.threads;
                if (pass.grid == Grid::Target) grid = MTLSizeMake(target.width, target.height, 1);
                else if (pass.grid == Grid::Texture) { id<MTLTexture> t = texture(pass.gridTexture); grid = MTLSizeMake(t.width, t.height, 1); }
                else if (pass.grid == Grid::Buffer) grid = MTLSizeMake(program->buffers[(size_t)pass.gridBuffer].count, 1, 1);
                const NSUInteger wide = pass.compute.threadExecutionWidth, most = pass.compute.maxTotalThreadsPerThreadgroup;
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
                    bytes(&u, sizeof(u), 0);
                    if (program->usesLiveSpec) bytes(in.liveSpec.data(), sizeof(in.liveSpec), 1);
                    if (program->usesLiveWave) buffer(wave, 2);
                    if (track->fineSpec) buffer(track->fineSpec, 3);
                    buffer(track->fineFeat, 4);
                    buffer(track->segments, 5);
                    for (NSUInteger k = 0; k < 4; ++k) bind(track->textures[k], k);
                }
                [e setRenderPipelineState:pass.render];
                bytes(&iteration, sizeof(iteration), 7);
                for (size_t k = 0; k < pass.buffers.size(); ++k) buffer(buffers[(size_t)pass.buffers[k]], kFirstOwnSlot + k);
                for (size_t k = 0; k < pass.textures.size(); ++k) bind(texture(pass.textures[k]), kFirstOwnSlot + k);
                if (pass.counts >= 0) [e drawPrimitives:pass.primitive indirectBuffer:arguments[index] indirectBufferOffset:0];
                else [e drawPrimitives:pass.primitive vertexStart:0 vertexCount:pass.vertices instanceCount:pass.instances];
            }
            for (int pair : pass.swaps) std::swap(textures[(size_t)pair].current, textures[(size_t)pair].next);
        }
        for (size_t drawn : pass.limits) {
            const Pass& draw = program->passes[drawn];
            const uint32_t most[2] = {(uint32_t)draw.vertices, (uint32_t)draw.instances};
            id<MTLComputeCommandEncoder> e = open.compute;
            [e setComputePipelineState:program->limitCounts];
            [e setBuffer:buffers[(size_t)draw.counts] offset:0 atIndex:kLimitSlot];
            [e setBytes:most length:sizeof(most) atIndex:kLimitSlot + 1];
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
void Renderer::ignoreSettles(bool ignore) { _impl->ignoreSettles = ignore; }

bool Renderer::encode(id<MTLCommandBuffer> commands, id<MTLTexture> target, const ProgramPtr& program,
                      const std::shared_ptr<const TrackFeatures>& features, const FrameInput& input, std::string& error) {
    Impl& s = *_impl;
    if (!s.device || !commands || !target || !program) { error = "nothing to draw with"; return false; }
    if (target.pixelFormat != kScreenFormat || target.width > kMaxTextureSide || target.height > kMaxTextureSide) { error = "unusable drawing target"; return false; }
    // The shaders read a few frames around a time without looking at the ends
    if (!features || !features->isValid() || features->fineCount < 16) { error = "the track has no usable analysis"; return false; }
    try {
        for (size_t i = 0; program->usesLiveWave && i < (size_t)kMaxFramesInFlight; ++i) {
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
        if (!program->usesFineSpec) s.track->fineSpec = nil;
        else if (!s.track->loadFineSpec(s.device)) { error = "not enough graphics memory"; return false; }
        if (s.program != program || s.width != target.width || s.height != target.height) {
            s.dirty = true;
            s.program = program;
            s.width = s.height = 0;     // until the new textures are there
            if (!s.allocate(target.width, target.height, error)) { s.program = nullptr; return false; }
            s.width = target.width;
            s.height = target.height;
        }
        if (s.dirty) {
            if (!s.clear(commands)) { error = "Metal gave no encoder"; return false; }
            s.time = 0;
            s.frame = 0;
        }
        s.time += std::clamp(finite(input.dt, 0), 0.0, 0.1);
        s.frame += 1;
        s.dirty = !s.encodePasses(commands, target, s.uniforms(input), input);
        if (s.dirty) error = "Metal gave no encoder";
        else ++s.encoded;
        return !s.dirty;
    } catch (const std::exception& e) {
        s.dirty = true;
        error = e.what();
        return false;
    }
}

// ---------- errors ----------

uint64_t ErrorLimit::start() const {
    std::lock_guard<std::mutex> lock(_mutex);
    return _start;
}

void ErrorLimit::succeeded(uint64_t start) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (start == _start && ++_good >= kGoodFrames) _errors = 0;
}

bool ErrorLimit::failed(uint64_t start, bool certain) {
    std::lock_guard<std::mutex> lock(_mutex);
    if (start == _start) {          // the frames behind the first bad one fail with it
        ++_start;
        ++_errors;
        _good = 0;
    }
    return certain || _errors >= kMaxErrors;
}

void ErrorLimit::clear() {
    std::lock_guard<std::mutex> lock(_mutex);
    ++_start;
    _errors = _good = 0;
}

}  // namespace waveseek::gpu
