//
//  DesignProgramTests.cpp
//  foo_wave_seekbar_mac
//
//  Every GPU design and every damaged description of one, against
//  fixtures/design-programs.txt: what version 2.3.0 read of them.
//

#include "DesignProgramCases.h"
#include "TestSupport.h"
#include "wave_seekbar/DesignProgram.h"

#include <bit>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <set>

using namespace jl::wave_seekbar;

namespace {

std::string g_out;
template <class... A> void add(const char *format, A... a) {
    if constexpr (sizeof...(a) == 0) {
        g_out += format;
    } else {
        char line[800];
        std::snprintf(line, sizeof line, format, a...);
        g_out += line;
    }
}

const char *name(TextureFormat f) {
    switch (f) {
        case TextureFormat::Rgba16Float: return "rgba16f";
        case TextureFormat::Rgba32Float: return "rgba32f";
        case TextureFormat::R16Float: return "r16f";
        case TextureFormat::R32Float: return "r32f";
        case TextureFormat::Rg16Float: return "rg16f";
        case TextureFormat::Rg32Float: return "rg32f";
        case TextureFormat::Rgba8Unorm: return "rgba8";
        case TextureFormat::R32Uint: return "r32u";
    }
    return "";
}
const char *name(Primitive p) {
    switch (p) {
        case Primitive::Point: return "point";
        case Primitive::Line: return "line";
        case Primitive::LineStrip: return "lineStrip";
        case Primitive::Triangle: return "triangle";
        case Primitive::TriangleStrip: return "triangleStrip";
    }
    return "";
}
const char *name(Blend b) {
    switch (b) {
        case Blend::None: return "none";
        case Blend::Add: return "add";
        case Blend::Alpha: return "alpha";
        case Blend::Premultiplied: return "premul";
    }
    return "";
}
const char *name(PassKind k) {
    switch (k) {
        case PassKind::Compute: return "compute";
        case PassKind::Fragment: return "fragment";
        case PassKind::Draw: return "draw";
        case PassKind::Mipmaps: return "mipmaps";
    }
    return "";
}
std::string name(const DesignProgram &p, const TextureRef &r) {
    return r.index < 0 ? "screen" : p.textures[static_cast<size_t>(r.index)].name + (r.next ? ".next" : "");
}
const std::string &bufferName(const DesignProgram &p, int index) { return p.buffers[static_cast<size_t>(index)].name; }

void write(const DesignProgram &p) {
    for (const TextureSpec &t : p.textures) {
        add("  texture %s %s %s %g x %g least %d x %d%s%s\n", t.name.c_str(), name(t.format), t.fixedSize ? "fixed" : "scaled", t.w, t.h,
            static_cast<int>(t.minW), static_cast<int>(t.minH), t.pingpong ? " pair" : "", t.mip ? " mip" : "");
    }
    for (const BufferSpec &b : p.buffers) add("  buffer %s %d of %d\n", b.name.c_str(), static_cast<int>(b.count), static_cast<int>(b.stride));
    add("  reads%s%s%s\n", p.usesLiveSpec ? " bands" : "", p.usesLiveWave ? " samples" : "", p.usesFineSpec ? " fine" : "");
    for (const PassSpec &s : p.passes) {
        add("  %s", name(s.kind));
        if (s.kind == PassKind::Compute) add(" %s", s.kernel.c_str());
        else if (s.kind != PassKind::Mipmaps) add(" %s %s", s.vertex.c_str(), s.fragment.c_str());
        add(" x%d settles %d tex", s.repeat, s.settles);
        for (const TextureRef &t : s.textures) add(" %s", name(p, t).c_str());
        add(" buf");
        for (int b : s.buffers) add(" %s", bufferName(p, b).c_str());
        add(" swaps");
        for (int t : s.swaps) add(" %s", p.textures[static_cast<size_t>(t)].name.c_str());
        if (s.kind == PassKind::Compute) {
            switch (s.grid) {
                case Grid::Target: add(" on the target"); break;
                case Grid::Fixed: add(" on %d x %d", static_cast<int>(s.threads.width), static_cast<int>(s.threads.height)); break;
                case Grid::Texture: add(" on %s", name(p, s.gridTexture).c_str()); break;
                case Grid::Buffer: add(" on buffer %s", bufferName(p, s.gridBuffer).c_str()); break;
            }
            for (size_t pass : s.limits) add(" counts for %d", static_cast<int>(pass));
        } else if (s.kind != PassKind::Mipmaps) {
            add(" to %s blend %s%s %s %d x %d counts %d", name(p, s.target).c_str(), name(s.blend), s.clear ? " cleared" : "", name(s.primitive),
                static_cast<int>(s.vertices), static_cast<int>(s.instances), s.counts);
        }
        add("\n");
    }
}

const DesignSource *sourceOf(const std::string &slug) {
    for (const DesignSource &s : designSources()) if (slug == s.slug) return &s;
    return nullptr;
}

void testRecorded() {
    TEST_CASE("the designs and the damaged ones, as 2.3.0 read them");
    std::set<int> numbers;
    for (const DesignInfo &d : designInfos()) {
        const DesignSource *source = sourceOf(d.slug);
        std::string error;
        const auto program = source ? readDesignProgram(*source, error) : std::nullopt;
        CHECK(program.has_value(), "it is read");
        CHECK(numbers.insert(d.number).second, "a number of its own");
        CHECK(designInfo(d.slug) == &d, "found by its slug");
        if (!program) continue;
        add("%d %s \"%s\" \"%s\" %s%s\n", d.number, d.slug.c_str(), d.title.c_str(), d.tagline.c_str(), d.category.c_str(), d.nativeResolution ? " native" : "");
        for (const DesignParamInfo &q : d.params) add("  param %s \"%s\" %g to %g, %g\n", q.name.c_str(), q.label.c_str(), q.low, q.high, q.fallback);
        add("  colours %d %d, live %d\n", d.readsWaveColour, d.readsBackground, d.readsLiveData);
        write(*program);
    }
    CHECK(designInfo("none") == nullptr, "no such design");
    int number = 0;
    for (const char *text : designprograms::kCases) {
        std::string json = text;
        if (const size_t at = json.find('$'); at != std::string::npos) json.replace(at, 1, R"({"type":"fragment","fn":"f","target":"screen"})");
        std::string error;
        const auto program = readDesignProgram({ 1, "case", json.c_str(), false, false, false, false, false }, error);
        add("case %d: %s\n", number++, program ? "fine" : error.c_str());
        if (program) write(*program);
    }
    std::ifstream file(JL_FIXTURES "/design-programs.txt", std::ios::binary);
    const std::string was{ std::istreambuf_iterator<char>(file), {} };
    CHECK(was.size() > 10000 && g_out == was, "all lines are the same");
    if (g_out != was) {
        size_t at = 0;
        while (at < was.size() && at < g_out.size() && was[at] == g_out[at]) ++at;
        const size_t from = at ? g_out.rfind('\n', at - 1) + 1 : 0;
        printf("was %s\nis  %s\n", was.substr(from, 300).c_str(), g_out.substr(from, 300).c_str());
    }
}

// What D3D11 has to know of a pass, as nothing may be read and written at once there
void testWrites() {
    TEST_CASE("what the passes write");
    size_t kernels = 0;
    for (const DesignSource &source : designSources()) {
        std::string error;
        const auto program = readDesignProgram(source, error);
        if (!program) continue;
        CHECK(source.writes.size() == program->passes.size(), "told for each pass");
        for (const PassSpec &p : program->passes) {
            const auto [textures, buffers] = p.writes;
            const auto writesTexture = [&](size_t k) { return (textures >> k & 1) != 0; };
            const auto writesBuffer = [&](size_t k) { return (buffers >> k & 1) != 0; };
            if (p.kind != PassKind::Compute) {
                CHECK(textures == 0 && buffers == 0, "only kernels do");
                continue;
            }
            ++kernels;
            const int all = std::popcount(textures) + std::popcount(buffers);
            CHECK(all > 0 && all <= static_cast<int>(d3d::kMaxWritten), "each at least one, and no more than there are registers");
            CHECK(textures >> p.textures.size() == 0 && buffers >> p.buffers.size() == 0, "of its own");
            for (size_t k = 0; k < p.textures.size(); ++k) {
                CHECK(!p.textures[k].next || writesTexture(k), "the next half of a pair is written");
                for (size_t m = 0; m < k; ++m) {
                    CHECK(p.textures[m].index != p.textures[k].index || p.textures[m].next != p.textures[k].next || !(writesTexture(m) || writesTexture(k)), "no texture twice");
                }
            }
            for (size_t k = 0; k < p.buffers.size(); ++k) {
                for (size_t m = 0; m < k; ++m) CHECK(p.buffers[m] != p.buffers[k] || !(writesBuffer(m) || writesBuffer(k)), "no buffer twice");
                for (size_t draw : p.limits) CHECK(program->passes[draw].counts != p.buffers[k] || writesBuffer(k), "the counts are written");
            }
        }
    }
    CHECK(kernels == 119, "all compute passes");

    const DesignSource *ink = sourceOf("raked-ink"), *beam = sourceOf("reference-beam");
    CHECK(ink && ink->writes[1].textures == 0 && ink->writes[1].buffers == 0xf, "four buffers");
    CHECK(beam && beam->writes[3].textures == 0xc && beam->writes[3].buffers == 0, "the third and fourth texture");
    std::string error;
    const PassWrites one[] = { { 1, 2 } };
    const auto fewer = readDesignProgram({ 1, "case", R"({"passes":[{"type":"compute","fn":"k"},{"type":"fragment","fn":"f","target":"screen"}]})",
        false, false, false, false, false, one }, error);
    CHECK(fewer && fewer->passes[0].writes.buffers == 2 && fewer->passes[1].writes.buffers == 0, "a list that is too short");
}

void testInfo() {
    TEST_CASE("what a description leaves out");
    const DesignInfo empty = readDesignInfo({ 7, "bare", "{}", true, false, false, true, true });
    CHECK(empty.title == "bare" && empty.number == 7 && empty.params.empty() && empty.readsWaveColour && !empty.readsBackground && empty.readsLiveData, "bare");
    CHECK(readDesignInfo({ 7, "bare", "no JSON", false, false, false, false, true }).title == "bare", "not JSON");
    const DesignInfo odd = readDesignInfo({ 1, "odd", R"({"title":5,"params":[{"name":"a","min":2,"max":1,"default":7},{"name":"b","label":"B","default":0.5},{},
        {},{},{},{},{},{"name":"ninth"}]})", false, false, true, false, false });
    CHECK(odd.title == "odd" && odd.params.size() == kMaxParams && odd.readsLiveData, "eight params at most");
    CHECK(odd.params[0].label == "a" && odd.params[0].low == 2 && odd.params[0].high == 2 && odd.params[0].fallback == 2, "a range turned round");
    CHECK(odd.params[1].label == "B" && odd.params[1].low == 0 && odd.params[1].high == 1 && odd.params[1].fallback == 0.5f, "the usual range");
    CHECK(readDesignInfo({ 1, "cut", R"({"params":[{"name":"a"},5,{"name":"b"}]})", false, false, false, false, false }).params.size() == 1, "up to what is no param");
}

void testSizes() {
    TEST_CASE("sizes on a target");
    TextureSpec t;
    CHECK((t.sizeFor({ 1200, 160 }) == PixelSize{ 1200, 160 }), "the target's");
    t.w = 0.5; t.h = 0.3; t.minH = 60;
    CHECK((t.sizeFor({ 1201, 160 }) == PixelSize{ 600, 60 }), "a share, with the least");
    CHECK((TextureSpec{ .minW = 4096 }.sizeFor({ 20000, 1 }) == PixelSize{ kMaxTextureSide, 1 }), "the most");
    t.fixedSize = true; t.w = 256.9; t.h = 4;
    CHECK((t.sizeFor({ 10, 10 }) == PixelSize{ 256, 4 }), "a fixed one");
    DesignProgram p;
    p.textures = { t };
    p.buffers = { { "b", 77, 4 } };
    PassSpec pass;
    CHECK((p.threadsOf(pass, { 30, 20 }) == PixelSize{ 30, 20 }), "threads for the target");
    pass.grid = Grid::Fixed; pass.threads = { 5, 6 };
    CHECK((p.threadsOf(pass, { 30, 20 }) == PixelSize{ 5, 6 }), "as given");
    pass.grid = Grid::Texture; pass.gridTexture.index = 0;
    CHECK((p.threadsOf(pass, { 30, 20 }) == PixelSize{ 256, 4 }), "for a texture");
    pass.grid = Grid::Buffer;
    CHECK((p.threadsOf(pass, { 30, 20 }) == PixelSize{ 77, 1 }), "for a buffer");
}

}  // namespace

int main() {
    testRecorded();
    testWrites();
    testInfo();
    testSizes();
    return testsupport::summarize("DesignProgram");
}
