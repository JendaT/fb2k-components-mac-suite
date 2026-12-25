//
//  DesignProgram.cpp
//  foo_wave_seekbar_mac
//

#include "wave_seekbar/DesignProgram.h"

#include "common/Json.h"

#include <algorithm>
#include <cmath>
#include <iterator>
#include <string_view>
#include <utility>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

// ---------- JSON, where what is missing or of another type reads as nothing ----------

const std::string *textAt(const Json &object, std::string_view key) {
    const Json *v = object.find(key);
    return v ? v->asString() : nullptr;
}
std::string textOr(const Json &object, std::string_view key, const char *fallback = "") {
    const std::string *s = textAt(object, key);
    return s ? *s : fallback;
}
std::span<const Json> arrayAt(const Json &object, std::string_view key) {
    const Json *v = object.find(key);
    const Json::Array *a = v ? v->asArray() : nullptr;
    return a ? std::span<const Json>(*a) : std::span<const Json>();
}
std::string textOf(const Json &value) {
    const std::string *s = value.asString();
    return s ? *s : std::string();
}
// true counts as 1
float numberAt(const Json &object, std::string_view key, float fallback) {
    const Json *v = object.find(key);
    const std::optional<double> n = v ? v->numberAsDouble() : std::nullopt;
    return n ? static_cast<float>(*n) : fallback;
}
bool flagAt(const Json &object, std::string_view key) {
    const Json *v = object.find(key);
    return v && v->numberAsDouble().value_or(0) != 0;
}
// A negative one is larger than any limit
size_t countOf(const Json &value) { return static_cast<size_t>(value.numberAsInt().value_or(0)); }
size_t countAt(const Json &object, std::string_view key) {
    const Json *v = object.find(key);
    return v ? countOf(*v) : 0;
}

struct FormatName {
    std::string_view name;
    TextureFormat format;
};
constexpr FormatName kFormats[] = {
    { "rgba16f", TextureFormat::Rgba16Float }, { "rgba32f", TextureFormat::Rgba32Float },
    { "r16f", TextureFormat::R16Float },       { "r32f", TextureFormat::R32Float },
    { "rg16f", TextureFormat::Rg16Float },     { "rg32f", TextureFormat::Rg32Float },
    { "rgba8", TextureFormat::Rgba8Unorm },    { "r32u", TextureFormat::R32Uint },
};
constexpr std::pair<std::string_view, Primitive> kPrimitives[] = {
    { "point", Primitive::Point },       { "line", Primitive::Line },
    { "lineStrip", Primitive::LineStrip }, { "triangle", Primitive::Triangle },
    { "triangleStrip", Primitive::TriangleStrip },
};
constexpr std::pair<std::string_view, Blend> kBlends[] = {
    { "none", Blend::None }, { "add", Blend::Add }, { "alpha", Blend::Alpha }, { "premul", Blend::Premultiplied },
};

template <class T> int indexOf(const std::vector<T> &all, std::string_view name) {
    const auto found = std::ranges::find(all, name, &T::name);
    return found == all.end() ? -1 : static_cast<int>(found - all.begin());
}

// ---------- the parts ----------

bool readTexture(const Json &json, TextureSpec &t, std::string &error) {
    t.name = textOr(json, "name");
    const std::string format = textOr(json, "format", "rgba16f");
    const auto found = std::ranges::find(kFormats, std::string_view(format), &FormatName::name);
    if (t.name.empty() || found == std::end(kFormats)) {
        error = "bad texture " + t.name;
        return false;
    }
    t.format = found->format;
    const auto isPair = [](const Json *v) { return v->asArray()->size() == 2 && (*v->asArray())[0].numberAsDouble() && (*v->asArray())[1].numberAsDouble(); };
    const auto listAt = [&](std::string_view key) { const Json *v = json.find(key); return v && v->asArray() ? v : nullptr; };
    const Json *size = listAt("size"), *sides = size ? size : listAt("scale"), *least = listAt("min");
    t.fixedSize = size != nullptr;
    const bool pairs = (!sides || isPair(sides)) && (!least || isPair(least));
    if (pairs && sides) {
        t.w = *(*sides->asArray())[0].numberAsDouble();
        t.h = *(*sides->asArray())[1].numberAsDouble();
    }
    if (pairs && least) {
        t.minW = std::clamp<size_t>(countOf((*least->asArray())[0]), 1, 4096);
        t.minH = std::clamp<size_t>(countOf((*least->asArray())[1]), 1, 4096);
    }
    const double most = t.fixedSize ? static_cast<double>(kMaxTextureSide) : 1.0;
    if (!pairs || !(t.w > 0 && t.w <= most && t.h > 0 && t.h <= most)) {
        error = "bad size of texture " + t.name;
        return false;
    }
    t.pingpong = flagAt(json, "pingpong");
    t.mip = flagAt(json, "mip");
    return true;
}

bool readBuffer(const Json &json, BufferSpec &b, std::string &error) {
    b.name = textOr(json, "name");
    b.count = countAt(json, "count");
    b.stride = countAt(json, "stride");
    if (b.name.empty() || b.count == 0 || b.stride == 0 || b.count > kMaxBufferBytes || b.stride > kMaxBufferBytes / b.count) {
        error = "bad buffer " + b.name;
        return false;
    }
    return true;
}

bool resolve(const DesignProgram &program, std::string_view name, TextureRef &ref) {
    constexpr std::string_view kNext = ".next";
    ref.next = name.size() > kNext.size() && name.ends_with(kNext);
    if (ref.next) name.remove_suffix(kNext.size());
    ref.index = indexOf(program.textures, name);
    return ref.index >= 0 && (!ref.next || program.textures[static_cast<size_t>(ref.index)].pingpong);
}

bool readThreads(const Json &json, const DesignProgram &program, PassSpec &pass, std::string &error) {
    const Json *threads = json.find("threads");
    if (!threads) return true;
    if (const Json::Array *fixed = threads->asArray()) {
        const auto side = [&](size_t i) { return (*fixed)[i].numberAsDouble() ? countOf((*fixed)[i]) : 0; };
        pass.grid = Grid::Fixed;
        pass.threads = { fixed->empty() ? 0 : side(0), fixed->size() > 1 ? side(1) : 1 };
        if (pass.threads.width < 1 || pass.threads.height < 1 || pass.threads.width > (1u << 24) || pass.threads.height > (1u << 16)) {
            error = "bad threads";
            return false;
        }
    } else if (const std::string *named = threads->asString()) {
        const std::string_view s = *named;
        if (s.starts_with("tex:") && resolve(program, s.substr(4), pass.gridTexture)) {
            pass.grid = Grid::Texture;
        } else if (s.starts_with("buffer:") && (pass.gridBuffer = indexOf(program.buffers, s.substr(7))) >= 0) {
            pass.grid = Grid::Buffer;
        } else {
            error = "bad threads " + *named;
            return false;
        }
    }
    return true;
}

bool readDraw(const Json &json, const DesignProgram &program, PassSpec &pass, std::string &error) {
    const std::string primitive = textOr(json, "prim", "triangle");
    const auto kind = std::ranges::find(kPrimitives, std::string_view(primitive), &std::pair<std::string_view, Primitive>::first);
    if (kind == std::end(kPrimitives)) {
        error = "unknown prim";
        return false;
    }
    pass.primitive = kind->second;
    const float vertices = numberAt(json, "count", 3), instances = numberAt(json, "instances", 1);
    if (!(vertices >= 1 && vertices <= 1e7f && instances >= 1 && instances <= 1e7f)) {
        error = "bad count";
        return false;
    }
    pass.vertices = static_cast<size_t>(vertices);
    pass.instances = static_cast<size_t>(instances);
    if (!json.find("counts")) return true;
    pass.counts = indexOf(program.buffers, textOr(json, "counts"));
    if (pass.counts < 0) {
        error = "no buffer for the counts";
        return false;
    }
    const BufferSpec &b = program.buffers[static_cast<size_t>(pass.counts)];
    if (b.count * b.stride < sizeof(DrawCounts)) {
        error = "the buffer " + b.name + " is too small for counts";
        return false;
    }
    return true;
}

bool readPass(const Json &json, const DesignProgram &program, PassSpec &pass, std::string &error) {
    const std::string type = textOr(json, "type");
    if (const Json *settles = json.find("settles")) {
        const double n = settles->isNumber() ? *settles->numberAsDouble() : 0;
        if (!(n >= 1 && n <= kMaxSettles && n == std::floor(n))) {
            error = "bad settles";
            return false;
        }
        pass.settles = static_cast<int>(n);
    }
    if (type == "mipmaps") {
        pass.kind = PassKind::Mipmaps;
        TextureRef ref;
        if (!resolve(program, textOr(json, "tex"), ref) || !program.textures[static_cast<size_t>(ref.index)].mip) {
            error = "mipmaps of an unknown texture";
            return false;
        }
        pass.textures.push_back(ref);
        return true;
    }
    if (type == "compute") {
        pass.kind = PassKind::Compute;
    } else if (type == "fragment") {
        pass.kind = PassKind::Fragment;
    } else if (type == "draw") {
        pass.kind = PassKind::Draw;
    } else {
        error = "unknown type \"" + type + "\"";
        return false;
    }

    if (json.find("counts") && pass.kind != PassKind::Draw) {
        error = "counts are for draws";
        return false;
    }
    pass.repeat = static_cast<int>(std::clamp(numberAt(json, "repeat", 1), 1.0f, 64.0f));
    for (const Json &name : arrayAt(json, "tex")) {
        TextureRef ref;
        if (!resolve(program, textOf(name), ref)) {
            error = "no texture " + textOf(name);
            return false;
        }
        pass.textures.push_back(ref);
    }
    for (const Json &name : arrayAt(json, "buf")) {
        const int index = indexOf(program.buffers, textOf(name));
        if (index < 0) {
            error = "no buffer " + textOf(name);
            return false;
        }
        pass.buffers.push_back(index);
    }
    if (pass.textures.size() > kMaxOwnSlots || pass.buffers.size() > kMaxOwnSlots) {
        error = "too many textures or buffers";
        return false;
    }

    if (pass.kind == PassKind::Compute) {
        pass.kernel = textOr(json, "fn");
        if (!readThreads(json, program, pass, error)) return false;
    } else {
        const bool draw = pass.kind == PassKind::Draw;
        pass.vertex = draw ? textOr(json, "vs") : "fullscreen";
        pass.fragment = textOr(json, draw ? "fs" : "fn");
        const std::string target = textOr(json, "target");
        if (target != "screen" && !resolve(program, target, pass.target)) {
            error = "unknown target " + target;
            return false;
        }
        if (pass.settles && pass.target.index < 0) {
            error = "a pass to the screen cannot settle";
            return false;
        }
        const std::string blend = textOr(json, "blend", "none");
        const auto mode = std::ranges::find(kBlends, std::string_view(blend), &std::pair<std::string_view, Blend>::first);
        if (mode == std::end(kBlends)) {
            error = "unknown blend " + blend;
            return false;
        }
        pass.blend = mode->second;
        if (flagAt(json, "depth")) {
            error = "depth is not supported";
            return false;
        }
        pass.clear = flagAt(json, "clear");
        if (draw && !readDraw(json, program, pass, error)) return false;
    }
    // A pass that touched the other half of a pair makes it the current one
    const auto swap = [&](const TextureRef &ref) {
        if (ref.next && std::ranges::find(pass.swaps, ref.index) == pass.swaps.end()) pass.swaps.push_back(ref.index);
    };
    for (const TextureRef &ref : pass.textures) swap(ref);
    swap(pass.target);
    return true;
}

}  // namespace

// ---------- the list ----------

DesignInfo readDesignInfo(const DesignSource &source) {
    DesignInfo d;
    d.slug = source.slug;
    d.number = source.number;
    d.readsWaveColour = source.readsWaveColour;
    d.readsBackground = source.readsBackground;
    d.readsLiveData = source.readsLiveSpec || source.readsLiveWave;
    const Result<Json> parsed = parseJson(source.json);
    const Json json = parsed ? parsed.value() : Json();
    d.title = textOr(json, "title");
    if (d.title.empty()) d.title = d.slug;
    d.tagline = textOr(json, "tagline");
    d.category = textOr(json, "category");
    d.nativeResolution = flagAt(json, "nativeResolution");
    for (const Json &p : arrayAt(json, "params")) {
        if (!p.asObject() || d.params.size() == kMaxParams) break;
        DesignParamInfo param;
        param.name = textOr(p, "name");
        param.label = textOr(p, "label");
        if (param.label.empty()) param.label = param.name;
        param.low = numberAt(p, "min", 0);
        param.high = std::max(numberAt(p, "max", 1), param.low);
        param.fallback = std::clamp(numberAt(p, "default", 0), param.low, param.high);
        d.params.push_back(std::move(param));
    }
    return d;
}

const std::vector<DesignInfo> &designInfos() {
    static const std::vector<DesignInfo> &all = *[] {
        auto *infos = new std::vector<DesignInfo>;
        for (const DesignSource &source : designSources()) infos->push_back(readDesignInfo(source));
        std::ranges::sort(*infos, {}, &DesignInfo::number);
        return infos;
    }();
    return all;
}

const DesignInfo *designInfo(const std::string &slug) {
    const auto found = std::ranges::find(designInfos(), slug, &DesignInfo::slug);
    return found != designInfos().end() ? &*found : nullptr;
}

// ---------- a program ----------

PixelSize TextureSpec::sizeFor(PixelSize target) const {
    if (fixedSize) return { static_cast<size_t>(w), static_cast<size_t>(h) };
    const auto side = [](double share, size_t of, size_t least) {
        return std::min(std::max(static_cast<size_t>(share * static_cast<double>(of)), least), kMaxTextureSide);
    };
    return { side(w, target.width, minW), side(h, target.height, minH) };
}

PixelSize DesignProgram::threadsOf(const PassSpec &pass, PixelSize target) const {
    switch (pass.grid) {
        case Grid::Target: return target;
        case Grid::Fixed: return pass.threads;
        case Grid::Texture: return textures[static_cast<size_t>(pass.gridTexture.index)].sizeFor(target);
        case Grid::Buffer: return { buffers[static_cast<size_t>(pass.gridBuffer)].count, 1 };
    }
    return target;
}

std::optional<DesignProgram> readDesignProgram(const DesignSource &source, std::string &error) {
    const Result<Json> parsed = parseJson(source.json);
    if (!parsed || !parsed.value().asObject()) {
        error = "approach.json is not an object";
        return std::nullopt;
    }
    const Json &json = parsed.value();
    if (const Json *native = json.find("nativeResolution"); native && !native->asBool()) {
        error = "bad nativeResolution";
        return std::nullopt;
    }
    DesignProgram program;
    program.info = readDesignInfo(source);
    program.usesLiveSpec = source.readsLiveSpec;
    program.usesLiveWave = source.readsLiveWave;
    program.usesFineSpec = source.readsFineSpec;
    for (const Json &entry : arrayAt(json, "textures")) {
        TextureSpec t;
        if (!readTexture(entry, t, error)) return std::nullopt;
        program.textures.push_back(std::move(t));
    }
    for (const Json &entry : arrayAt(json, "buffers")) {
        BufferSpec b;
        if (!readBuffer(entry, b, error)) return std::nullopt;
        program.buffers.push_back(std::move(b));
    }

    std::vector<PassSpec> &passes = program.passes;
    for (const Json &entry : arrayAt(json, "passes")) {
        const std::string which = "pass " + std::to_string(passes.size()) + ": ";
        PassSpec pass;
        if (passes.size() < source.writes.size()) pass.writes = source.writes[passes.size()];
        std::string reason;
        if (!readPass(entry, program, pass, reason)) {
            error = which + reason;
            return std::nullopt;
        }
        if (pass.counts >= 0) {
            // The last kernel before it that has the buffer
            const auto writer = std::find_if(passes.rbegin(), passes.rend(), [&](const PassSpec &p) {
                return p.kind == PassKind::Compute && std::ranges::find(p.buffers, pass.counts) != p.buffers.end();
            });
            if (writer == passes.rend()) {
                error = which + "no kernel before it writes the counts";
                return std::nullopt;
            }
            writer->limits.push_back(passes.size());
        }
        passes.push_back(std::move(pass));
    }
    const auto toScreen = [](const PassSpec &p) { return (p.kind == PassKind::Fragment || p.kind == PassKind::Draw) && p.target.index < 0; };
    if (passes.empty() || !toScreen(passes.back())) {
        error = "the last pass must draw to the screen";
        return std::nullopt;
    }
    return program;
}

JL_COMPONENT_END
