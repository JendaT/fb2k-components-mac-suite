// Writes tests/fixtures/effects.txt (effects-x64.txt with -arch x86_64) and presets.txt: what the component's registered effects make of the cases in
// tests/EffectCases.h, through the foobar2000 SDK's own interface. It takes the presets' bytes
// and GUIDs from fb2k/EffectPresets.h, all else from the registered effects:
//
//   cd extensions/foo_jl_effects_dsp_mac
//   S=../../SDK-2026-10-01
//   clang++ -std=gnu++20 -Os -w -include src/Prefix.pch -I $S -I $S/foobar2000 -I $S/pfc -I src -I ../../core
//     -I ../../core/effects_dsp/third_party ../../core/effects_dsp/tools/record_reference.mm
//     <all .cpp in src/Effects, core/common, core/fb2k and core/effects_dsp but tests>
//     $S/foobar2000/SDK/build/Release/libfoobar2000_SDK.a
//     $S/foobar2000/foobar2000_component_client/build/Release/libfoobar2000_component_client.a
//     $S/foobar2000/shared/build/Release/libshared.a $S/pfc/build/Release/libpfc.a
//     -framework Cocoa -framework Security -framework Accelerate -o <program>
//   <program> ../../core/effects_dsp/tests/fixtures

#include <SDK/foobar2000.h>
#include <csignal>
#include <cstdlib>
#include <sys/wait.h>
#include <unistd.h>
#include "UI/EffectConfigView.h"
#include "effects_dsp/fb2k/EffectPresets.h"
#include "effects_dsp/tests/EffectCases.h"

namespace cases = jl::effects_dsp::cases;

using namespace jl::effects_dsp;

// The settings view isn't linked.
service_ptr jl::effects_dsp::showEffectSettings(const EffectSchema&, dsp_preset_edit_callback_v2::ptr) { return {}; }

namespace {

struct Known { const char* effect; GUID guid; jl::Bytes (*again)(const jl::Bytes&); };

// Reads a preset and writes it again.
template <class Params> jl::Bytes again(const jl::Bytes& in) {
    dsp_preset_impl preset, out;
    preset.set_owner(effectGuid<Params>());
    preset.set_data(in.data(), in.size());
    writePreset(readPreset<Params>(preset), out);
    const auto data = dataOf(out);
    return {data.begin(), data.end()};
}
template <class Params> Known knownAs(const char* effect) { return {effect, effectGuid<Params>(), again<Params>}; }
const Known known[] = {
    knownAs<EchoParams>("echo"), knownAs<TremoloParams>("tremolo"), knownAs<IIRFilterParams>("iir_filter"),
    knownAs<PhaserParams>("phaser"), knownAs<WahWahParams>("wahwah"), knownAs<ReverbParams>("reverb"),
    knownAs<ChorusParams>("chorus"), knownAs<VibratoParams>("vibrato"), knownAs<PitchShiftParams>("pitch_shift"),
    knownAs<TempoShiftParams>("tempo_shift"), knownAs<RateShiftParams>("rate_shift"),
};

GUID guidOf(const std::string& effect) {
    for (const Known& k : known) if (effect == k.effect) return k.guid;
    std::fprintf(stderr, "no effect named %s\n", effect.c_str());
    std::exit(1);
}

dsp_entry::ptr entryOf(const GUID& guid) {
    for (auto* f = service_factory_base::__internal__list; f; f = f->__internal__next) {
        if (f->get_class_guid() != dsp_entry::class_guid) continue;
        service_ptr instance;
        f->instance_create(instance);
        dsp_entry::ptr entry;
        entry.attach(static_cast<dsp_entry*>(instance.detach()));
        if (entry->get_guid() == guid) return entry;
    }
    std::fprintf(stderr, "an effect isn't registered\n");
    std::exit(1);
}

class HostEffect : public cases::Effect {
public:
    explicit HostEffect(const cases::Case& c) {
        const GUID guid = guidOf(c.effect);
        dsp_preset_impl preset;
        preset.set_owner(guid);
        preset.set_data(c.preset.data(), c.preset.size());
        if (!entryOf(guid)->instantiate(dsp_, preset)) std::abort();
    }
    bool chunk(std::vector<double>& data, unsigned channels, unsigned rate) override {
        dsp_chunk_list_impl list;
        list.insert_item(0)->set_data(data.data(), data.size() / channels, channels, rate, (1u << channels) - 1);
        run(list, 0);
        if (list.get_count() == 0) return false;
        const audio_chunk& out = *list.get_item(0);
        if (list.get_count() != 1 || out.get_srate() != rate || out.get_channels() != channels) std::abort();
        data.assign(out.get_data(), out.get_data() + out.get_used_size());
        return true;
    }
    void flush() override { dsp_->flush(); }
    void endOfPlayback() override {
        dsp_chunk_list_impl list;
        run(list, dsp::FLUSH);
        if (list.get_count() != 0) std::abort();
    }
    double latency() override { return dsp_->get_latency(); }
private:
    void run(dsp_chunk_list_impl& list, int flags) {
        abort_callback_dummy abort;
        static_cast<dsp_v2*>(dsp_.get_ptr())->run_v2(&list, metadb_handle_ptr(), flags, abort);
    }
    service_ptr_t<dsp> dsp_;
};

// What a child process that runs the case writes to stderr before it aborts; empty if it doesn't abort.
std::string stopOf(const cases::Case& c) {
    int ends[2];
    if (pipe(ends) != 0) std::abort();
    const pid_t child = fork();
    if (child == 0) {
        dup2(ends[1], 2);
        close(ends[0]);
        std::signal(SIGABRT, [](int) { _exit(42); });   // no crash report
        HostEffect effect(c);
        cases::record(c, effect);
        _exit(0);
    }
    close(ends[1]);
    std::string text;
    char buffer[512];
    for (ssize_t n; (n = read(ends[0], buffer, sizeof buffer)) > 0;) text.append(buffer, static_cast<std::size_t>(n));
    close(ends[0]);
    int status = 0;
    waitpid(child, &status, 0);
    return WIFEXITED(status) && WEXITSTATUS(status) == 42 ? text : "";
}

std::string hexOf(const jl::Bytes& data) { return data.empty() ? "-" : jl::hexLower(data); }

} // namespace

int main(int argc, char** argv) {
    if (argc != 2) { std::fprintf(stderr, "usage: record_reference <folder>\n"); return 2; }
    const std::string folder = argv[1];

    std::ofstream effects(folder + "/" + cases::referenceName(), std::ios::binary);
    int stops = 0, count = 0;
    for (const cases::Case& c : cases::all()) {
        ++count;
        if (cases::stops(c)) {
            ++stops;
            effects.flush();                        // or the child writes it too
            const std::string text = stopOf(c);
            if (text.find(c.stops) != std::string::npos) continue;
            std::fprintf(stderr, "%s %s didn't stop at %s: %s\n", c.effect.c_str(), c.name.c_str(), c.stops.c_str(), text.c_str());
            return 1;
        }
        HostEffect effect(c);
        effects << cases::written(c, cases::record(c, effect));
    }

    // A line an effect: name, GUID, default preset, name in the DSP Manager; then a line for each length of a preset.
    std::ofstream presets(folder + "/presets.txt", std::ios::binary);
    for (const Known& k : known) {
        const auto entry = entryOf(k.guid);
        dsp_preset_impl preset;
        entry->get_default_preset(preset);
        if (preset.get_owner() != k.guid || !entry->have_config_popup()) std::abort();
        pfc::string8 name;
        entry->get_name(name);
        const auto* data = static_cast<const std::uint8_t*>(preset.get_data());
        const jl::Bytes byDefault(data, data + preset.get_data_size());
        presets << "effect " << k.effect << " " << pfc::print_guid(k.guid).c_str() << " " << hexOf(byDefault) << " "
                << name.c_str() << "\n";
        jl::Bytes in;
        for (std::size_t n = 0; n <= byDefault.size() + 5; ++n) {
            presets << "preset " << hexOf(in) << " " << hexOf(k.again(in)) << "\n";
            in.push_back(static_cast<std::uint8_t>(0x11 + 0x0D * n));
        }
    }
    std::printf("%d cases, %d of them stop\n", count, stops);
}
