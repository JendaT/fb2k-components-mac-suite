#include "playback_controls/BuiltIns.h"
#include <cassert>

JL_COMPONENT_BEGIN(playback_controls)

namespace {
struct Source { const char *id, *name, *settings, *content; };

constexpr const char* kClassicSettings = R"("spacing":4,"margins":true)";
constexpr const char* kBarSettings = R"("spacing":6,"margins":false,"rowGap":4)";

constexpr Source kSources[] = {
    {kClassicId, "Classic", kClassicSettings, R"("rows":[{"left":[
        {"type":"previous"},{"type":"stop"},{"type":"play-pause"},{"type":"next"},{"type":"volume"},
        {"type":"text","top":"%artist% - %title%","bottom":"%playback_time% / %length%"}]}])"},
    {kCompactId, "Compact", kClassicSettings, R"("rows":[{"left":[
        {"type":"previous"},{"type":"play-pause"},{"type":"next"},{"type":"volume","width":60}]}])"},
    {kPlayerBarId, "Player Bar", kBarSettings, R"("rows":[
        {"left":[{"type":"text","top":"%artist% - %title%"}]},
        {"left":[{"type":"previous"},{"type":"stop"},{"type":"play-pause","size":"large","disc":true},{"type":"next"},
                 {"type":"space"},{"type":"time","show":"custom","format":"%playback_time% / %length%"}],
         "right":[{"type":"volume","width":80}]}])"},
    {"builtin.player-bar-plus", "Player Bar Plus", kBarSettings, R"("rows":[
        {"left":[{"type":"text","top":"%artist% - %title%"}],
         "right":[{"type":"order","size":"small"},{"type":"stop-after-current","size":"small"}]},
        {"left":[{"type":"previous"},{"type":"stop"},{"type":"play-pause","size":"large","disc":true},{"type":"next"},
                 {"type":"space"},{"type":"time","show":"custom","format":"%playback_time% / %length%"}],
         "right":[{"type":"volume","width":80}]}])"},
    {"builtin.artwork", "With Artwork", kBarSettings, R"("lead":[{"type":"art"}],"rows":[
        {"left":[{"type":"text","top":"%artist% - %title%"}]},
        {"left":[{"type":"previous"},{"type":"play-pause","size":"large","disc":true},{"type":"next"}],
         "right":[{"type":"order"},{"type":"volume","width":80}]}])"},
    {"builtin.full", "Everything", kBarSettings, R"("rows":[
        {"left":[{"type":"text","top":"%artist% - %title%"}]},
        {"left":[{"type":"time","show":"elapsed"},{"type":"seek"},{"type":"time","show":"remaining"}]},
        {"left":[{"type":"random"},{"type":"previous"},{"type":"jump-back"},{"type":"play-pause","size":"large","disc":true},
                 {"type":"jump-forward"},{"type":"next"},{"type":"stop"}],
         "right":[{"type":"order"},{"type":"stop-after-current"},{"type":"volume"}]}])"},
};

std::vector<Arrangement> readAll() {
    std::vector<Arrangement> all;
    for (const Source& s : kSources) {
        const Result<Arrangement> read = readArrangement(std::string(R"({"format":"jl.playback-controls.arrangement","version":1,"id":")")
            + s.id + R"(","name":")" + s.name + "\"," + s.settings + "," + s.content + "}");
        assert(read);
        all.push_back(read.value());
    }
    return all;
}
}

std::span<const Arrangement> builtIns() {
    static const std::vector<Arrangement> all = readAll();
    return all;
}

const Arrangement* builtIn(std::string_view id) {
    for (const Arrangement& a : builtIns()) {
        if (a.id == id) return &a;
    }
    return nullptr;
}

const Arrangement& defaultFor(HostSlot slot) {
    return *builtIn(slot == HostSlot::Bar || slot == HostSlot::Top ? kPlayerBarId : kClassicId);
}

JL_COMPONENT_END
