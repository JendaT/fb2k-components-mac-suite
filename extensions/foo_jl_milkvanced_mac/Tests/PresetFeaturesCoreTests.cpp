#include "TestHarness.h"
#include "../src/Core/PresetFeaturesCore.h"
#include "../src/Core/PresetCycleCore.h"
#include <algorithm>
#include <cmath>
#include <set>
#include <string>
#include <vector>

static bool near(float a, float b) { return std::fabs(a - b) < 1e-4f; }

// One-dim feature table helper: value per preset.
static std::vector<float> table1(const std::vector<float> &v) { return v; }

int main() {
    using milk::PresetFeatures;

    g_context = "parse-basic";
    {
        std::string t =
            "MILKDROP_PRESET_VERSION=201\r\nPSVERSION=2\r\nPSVERSION_WARP=2\r\nPSVERSION_COMP=0\r\n"
            "[preset00]\r\nfDecay=0.900\r\nzoom=1.25\r\n  rot = -0.5 \r\nwarp=2\r\nnWaveMode=6\r\n"
            "wave_r=1.0\r\nwave_g=0.0\r\nwave_b=0.5\r\nbBrighten=1\r\nbInvert=1\r\n"
            "wavecode_0_enabled=1\r\nwavecode_1_enabled=0\r\nwave_0_per_frame1=zoom=5;\r\n"
            "shapecode_0_enabled=1\r\nshapecode_3_enabled=1\r\nshape_0_per_frame1=rot=9;\r\n"
            "per_frame_1=zoom = 3;\r\n";
        PresetFeatures f = milk::parsePresetFeatures(t);
        CHECK(f.ok, "ok");
        CHECK(near(f.v[0], 0.25f), "zoom deviation (equations ignored)");
        CHECK(near(f.v[1], 0.5f), "|rot| with whitespace and CRLF");
        CHECK(near(f.v[2], 2.f), "warp");
        CHECK(near(f.v[5], 0.9f), "decay");
        CHECK(near(f.v[9], 0.5f) && near(f.v[10], 1.f), "wave brightness/saturation");
        CHECK(near(f.v[11], 1.f) && near(f.v[12], 1.f), "brighten, invert");
        CHECK(f.v[15] == 1 && f.v[13] == 0 && f.v[14] == 0, "wave mode 6 -> line bucket");
        CHECK(near(f.v[19], 2.f), "two shapes enabled");
        CHECK(near(f.v[20], 1.f), "one wave enabled");
        CHECK(f.v[21] == 1 && f.v[22] == 0, "warp shader via header, no comp");
    }

    g_context = "parse-defaults";
    {
        PresetFeatures f = milk::parsePresetFeatures("");
        CHECK(f.ok, "empty text still yields defaults");
        CHECK(near(f.v[0], 0) && near(f.v[2], 1) && near(f.v[5], 0.98f), "defaults");
        CHECK(f.v[13] == 1, "default wave mode 0 -> round");
        CHECK(f.v[19] == 0 && f.v[20] == 0 && f.v[21] == 0 && f.v[22] == 0, "no structure");
    }

    g_context = "parse-garbage";
    {
        PresetFeatures f = milk::parsePresetFeatures(
            "zoom=abc\nrot=1.5x\nwarp=\nfDecay=nan\nsx=1e400\ndx=-.5\ndy=+2.5e-1\nfGammaAdj=3,0\nnoequals line\n=5\n");
        CHECK(near(f.v[0], 0), "garbage zoom -> default");
        CHECK(near(f.v[1], 0), "trailing junk -> default");
        CHECK(near(f.v[2], 1), "empty -> default");
        CHECK(near(f.v[5], 0.98f), "nan -> default");
        CHECK(near(f.v[4], 0), "overflow -> default");
        CHECK(near(f.v[3], 0.75f), "-.5 and +2.5e-1 parse");
        CHECK(near(f.v[8], 2), "comma decimal -> default");
        for (float x : f.v) CHECK(std::isfinite(x), "finite");
    }

    g_context = "parse-shader-lines";
    {
        PresetFeatures f = milk::parsePresetFeatures("[preset00]\nwarp_1=`shader_body\ncomp_1=`shader_body\n");
        CHECK(f.v[21] == 1 && f.v[22] == 1, "shader lines without header");
        PresetFeatures g = milk::parsePresetFeatures("PSVERSION_WARP=0\nPSVERSION_COMP=3\n");
        CHECK(g.v[21] == 0 && g.v[22] == 1, "header versions");
    }

    g_context = "parse-borders-mv";
    {
        PresetFeatures f = milk::parsePresetFeatures("ob_size=0.01\nob_a=1\nmv_a=0\n");
        CHECK(f.v[24] == 1 && f.v[23] == 0, "border on, motion vectors hidden");
        PresetFeatures g = milk::parsePresetFeatures("ob_size=0\nob_a=1\nib_size=0.05\nib_a=0\nmv_a=0.5\nnMotionVectorsX=16\nnMotionVectorsY=12\n");
        CHECK(g.v[24] == 0 && g.v[23] == 1, "borders invisible, motion vectors on");
    }

    g_context = "normalise";
    {
        std::vector<PresetFeatures> all(5);
        for (int i = 0; i < 5; i++) { all[i].ok = true; all[i].v[0] = (float)i; }   // 0..4: median 2, IQR 2
        all[4].v[0] = 1000;                                                    // outlier
        PresetFeatures bad;                                                    // unreadable
        all.push_back(bad);
        auto t = milk::normalizePresetFeatures(all);
        const size_t d = milk::kFeatureCount;
        CHECK_EQ(t.size(), all.size() * d, "table size");
        float sw = std::sqrt(milk::presetFeatureWeights()[0]);
        CHECK(near(t[2 * d], 0), "median -> 0");
        CHECK(near(t[0 * d], -1 * sw), "(0-2)/2 weighted");
        CHECK(near(t[4 * d], 3 * sw), "outlier clamped to +3");
        for (size_t k = 0; k < d; k++) CHECK(t[5 * d + k] == 0, "unreadable row neutral");
        for (size_t k = 1; k < d; k++) CHECK(std::isfinite(t[k]), "constant columns finite");
        CHECK(near(milk::featureDistance(&t[0], &t[2 * d]), sw * sw), "weighted squared distance");
    }

    // Settings mode: 1-dim features. Folders: 0-2 A/x, 3-4 A/y, 5-6 B/z.
    const std::vector<std::string> pack = {
        "P/A/x/1.milk","P/A/x/2.milk","P/A/x/3.milk",
        "P/A/y/1.milk","P/A/y/2.milk",
        "P/B/z/1.milk","P/B/z/2.milk"};
    //                             0    1    2    3    4    5    6
    const std::vector<float> vals = {0.f, 9.f, 8.f, 1.f, 3.f, 2.f, 7.f};
    auto nearestFirst = [](size_t) { return (size_t)0; };

    g_context = "settings-nearest";
    {
        milk::PresetCycle q(pack, 1);
        q.setSimilar(true);
        q.setSimilarBySettings(true);
        CHECK(q.setFeatures(table1(vals), 1), "features accepted");
        q.setCandidateChooser(nearestFirst);
        q.setCurrent(0);
        // From 0: distances 1->81-0.5, 2->64-0.5, 3->1, 4->9, 5->4, 6->49: nearest 3.
        CHECK_EQ(q.next(), 3, "closest unshown");
        // From 3 (A/y): 4 same folder (4-0.5), 5 (1), 1 (64), 2 (49), 6 (36): nearest 5.
        CHECK_EQ(q.next(), 5, "then closest unshown again");
        CHECK_EQ(q.next(), 4, "0 and 3 already shown");
    }

    g_context = "settings-no-repeats-reset";
    for (uint32_t seed = 1; seed <= 20; seed++) {
        milk::PresetCycle q(pack, seed);
        q.setShuffle(true);
        q.setSimilar(true);
        q.setSimilarBySettings(true);
        q.setFeatures(table1(vals), 1);
        q.setCurrent(0);
        std::set<int> seen = {0};
        for (int i = 0; i < 6; i++) seen.insert(q.next());
        CHECK_EQ(seen.size(), 7, "every preset once per run");
        int last = q.current();
        int after = q.next();
        CHECK(after >= 0 && after != last, "reset after exhaustion continues");
    }

    g_context = "settings-random-among-5";
    {
        milk::PresetCycle q(pack, 1);
        q.setSimilar(true);
        q.setSimilarBySettings(true);
        q.setFeatures(table1(vals), 1);
        size_t seenN = 0;
        q.setCandidateChooser([&](size_t n) { seenN = n; return n - 1; });
        q.setCurrent(0);
        // Ranking from 0: 3(1), 5(4), 4(9), 6(49), 2(63.5), 1(80.5) -> 5th is 2.
        CHECK_EQ(q.random(), 2, "chooser index maps into nearest five");
        CHECK_EQ(seenN, 5, "five candidates offered");
    }

    g_context = "settings-failed";
    {
        milk::PresetCycle q(pack, 1);
        q.setSimilar(true);
        q.setSimilarBySettings(true);
        q.setFeatures(table1(vals), 1);
        q.setCandidateChooser(nearestFirst);
        q.skipFailed(3);
        q.setCurrent(0);
        CHECK_EQ(q.next(), 5, "failed nearest skipped");
        for (int i = 0; i < 20; i++) CHECK(q.next() != 3, "failed never chosen");
    }

    g_context = "settings-folder-bonus";
    {
        // 0 and 1 share a folder; 2 is elsewhere. From 0: 1 at 1.2, 2 at 1.0.
        milk::PresetCycle q({"P/a/1.milk","P/a/2.milk","P/b/1.milk"}, 1);
        q.setSimilar(true);
        q.setSimilarBySettings(true);
        q.setFeatures({0.f, std::sqrt(1.2f), 1.f}, 1);
        q.setCandidateChooser(nearestFirst);
        q.setCurrent(0);
        CHECK_EQ(q.next(), 1, "same folder wins a close call");
        milk::PresetCycle r({"P/a/1.milk","P/a/2.milk","P/b/1.milk"}, 1);
        r.setSimilar(true);
        r.setSimilarBySettings(true);
        r.setFeatures({0.f, 2.f, 1.f}, 1);
        r.setCandidateChooser(nearestFirst);
        r.setCurrent(0);
        CHECK_EQ(r.next(), 2, "but not a clear one");
    }

    g_context = "settings-fallback";
    {
        milk::PresetCycle q(pack, 1);
        q.setSimilar(true);
        q.setSimilarBySettings(true);
        q.setCandidateChooser(nearestFirst);
        CHECK(!q.hasFeatures(), "no features yet");
        CHECK(!q.setFeatures({1.f, 2.f}, 1), "size mismatch rejected");
        q.setCurrent(1);
        std::vector<int> seq;
        for (int i = 0; i < 3; i++) seq.push_back(q.next());
        CHECK(seq == std::vector<int>({2, 0, 3}), "folder order until features load");
        q.setFeatures(table1(vals), 1);
        CHECK_EQ(q.next(), 5, "settings once loaded: 5 (1) beats same-folder 4 (3.5)");
    }

    g_context = "folder-mode-unaffected";
    {
        milk::PresetCycle q(pack, 1);
        q.setSimilar(true);
        q.setFeatures(table1(vals), 1);   // loaded, but by-settings off
        q.setCandidateChooser(nearestFirst);
        q.setCurrent(1);
        std::vector<int> seq;
        for (int i = 0; i < 6; i++) seq.push_back(q.next());
        CHECK(seq == std::vector<int>({2,0,3,4,5,6}), "folder mode order");
        milk::PresetCycle o({"a","b","c"}, 1);
        o.setSimilarBySettings(true);      // similar off: plain order
        o.setFeatures({0.f, 5.f, 1.f}, 1);
        CHECK_EQ(o.next(), 1, "similar off ignores settings");
    }

    TEST_MAIN_END();
}
