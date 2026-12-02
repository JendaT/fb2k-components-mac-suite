#include "TestHarness.h"
#include "../src/Core/TextureCheckCore.h"
#include "../src/Core/PresetCycleCore.h"
#include <string>
#include <vector>

static milk::TextureIndex index(const std::vector<std::string> &names) {
    milk::TextureIndex t;
    for (const auto &n : names) t.add(n);
    return t;
}

static std::string preset(const std::string &warp, const std::string &comp = "") {
    std::string s = "MILKDROP_PRESET_VERSION=201\r\nPSVERSION_WARP=2\r\n[preset00]\r\nzoom=1\r\n";
    if (!warp.empty()) s += "warp_1=`shader_body\r\nwarp_2=`" + warp + "\r\n";
    if (!comp.empty()) s += "comp_1=`" + comp + "\r\n";
    return s;
}

int main() {
    using milk::samplerAvailable;
    const auto none = index({});
    const auto pack = index({"clouds", "seaweed", "smalltiled_a", "fieldsofgold"});

    g_context = "basename";
    CHECK(milk::textureBaseName("/x/Y/Clouds.JPG") == "clouds", "lower-case stem");
    CHECK(milk::textureBaseName("a.b.png") == "a.b", "last dot");
    CHECK(milk::textureBaseName("x.milk").empty() && milk::textureBaseName("noext").empty(), "not images");
    CHECK(milk::textureBaseName("t.dib") == "t" && milk::textureBaseName("t.jpeg") == "t", "all extensions");

    g_context = "builtins";
    for (const char *n : {"main", "fw_main", "PC_main", "blur1", "fc_blur3", "noise_lq", "noise_lq_lite", "pw_noise_mq",
                          "noise_hq", "noisevol_lq", "fw_noisevol_hq", "Noise_HQ"})
        CHECK(samplerAvailable(n, none), n);
    CHECK(!samplerAvailable("noise_xq", none), "not a built-in");

    g_context = "user textures";
    CHECK(samplerAvailable("clouds", pack), "plain");
    CHECK(samplerAvailable("Clouds", pack), "case-insensitive");
    CHECK(samplerAvailable("fc_clouds", pack) && samplerAvailable("wp_seaweed", pack), "filter/wrap prefixes stripped");
    CHECK(samplerAvailable("xy_clouds", pack), "any XY_ prefix stripped like projectM");
    CHECK(!samplerAvailable("pic", pack) && !samplerAvailable("fw_rose", pack), "missing");
    CHECK(!samplerAvailable("clouds", none), "no textures at all");

    g_context = "rand";
    CHECK(samplerAvailable("rand00", pack) && samplerAvailable("RAND15", pack), "any texture satisfies randNN");
    CHECK(!samplerAvailable("rand03", none), "randNN without any texture");
    CHECK(samplerAvailable("rand01_smalltiled", pack), "prefix matches a basename start");
    CHECK(samplerAvailable("fw_rand02_Field", pack), "XY_ prefix + case on rand prefix");
    CHECK(!samplerAvailable("rand01_portal", pack), "prefix with no match");
    CHECK(!samplerAvailable("rand16", none), "rand16 is an ordinary name");

    g_context = "extract";
    {
        auto n = milk::shaderSamplerNames(
            "sampler sampler_pic;\nsampler2D sampler_fw_Rose ;\nret = tex2D(sampler_main, uv);\n"
            "sampler_state x;\n// sampler_commented;\n/* sampler_block; */\nsampler sampler_sampler_pw_noise_lq;\n"
            "ret += tex2D(sampler_pic,uv);\n");
        std::vector<std::string> expect = {"pic", "fw_Rose", "main", "pw_noise_lq"};
        CHECK(n == expect, "names, dedup, comments and sampler_state skipped");
    }

    g_context = "preset";
    {
        CHECK(!milk::presetNeedsMissingTexture(preset(""), none), "no shaders");
        CHECK(!milk::presetNeedsMissingTexture(preset("ret = tex2D(sampler_noise_lq, uv);"), none), "built-ins only");
        CHECK(milk::presetNeedsMissingTexture(preset("ret = tex2D(sampler_pic, uv);"), pack), "warp needs pic");
        CHECK(milk::presetNeedsMissingTexture(preset("x;", "ret = tex2D(sampler_rose, uv);"), pack), "comp needs rose");
        CHECK(!milk::presetNeedsMissingTexture(preset("ret = tex2D(sampler_fc_clouds, uv);", "ret = tex2D(sampler_rand00, uv);"), pack), "covered");
        CHECK(!milk::presetNeedsMissingTexture("per_frame_1=sampler_pic = 1;\n", pack), "only shader lines count");
        auto m = milk::presetMissingTextures(preset("tex2D(sampler_pic,uv); tex2D(sampler_clouds,uv); tex2D(sampler_rand05_zz,uv)"), pack);
        CHECK(m == std::vector<std::string>({"pic", "rand05_zz"}), "missing list");
    }

    g_context = "cycle-excluded";
    const std::vector<std::string> list = {
        "P/A/x/1.milk","P/A/x/2.milk","P/A/x/3.milk",
        "P/A/y/1.milk","P/A/y/2.milk",
        "P/B/z/1.milk","P/B/z/2.milk"};
    const std::vector<bool> ex = {true, false, true, false, true, false, false};
    for (int mode = 0; mode < 4; mode++) {
        milk::PresetCycle q(list, 11 + mode);
        q.setShuffle(mode & 1);
        q.setSimilar(mode & 2);
        CHECK_EQ(q.setExcluded(ex), 3, "three excluded");
        CHECK(q.current() == 1, "current moved off excluded 0");
        CHECK(q.isExcluded(2) && !q.isExcluded(1), "isExcluded");
        CHECK(!q.setCurrent(4), "excluded not selectable");
        for (int i = 0; i < 40; i++) {
            int a = q.next(), b = q.random(), c = q.previous();
            CHECK(!ex[a] && !ex[b] && !ex[c], "never picks excluded");
        }
        CHECK_EQ(q.skipFailed(4), 5, "restored excluded -> next usable");
    }

    g_context = "cycle-excluded-fallback";
    {
        milk::PresetCycle q({"a", "b"}, 1);
        CHECK_EQ(q.setExcluded({true, true}), 0, "all excluded -> nothing excluded");
        CHECK(!q.isExcluded(0) && q.next() == 1, "everything still playable");
        CHECK_EQ(q.setExcluded({true}), 0, "size mismatch ignored");
        CHECK_EQ(q.setExcluded({false, false}), 0, "none to exclude");
        milk::PresetCycle f({"a", "b", "c"}, 1);
        f.skipFailed(1);
        CHECK_EQ(f.setExcluded({true, false, true}), 0, "excluded + failed leave nothing -> ignored");
    }

    TEST_MAIN_END();
}
