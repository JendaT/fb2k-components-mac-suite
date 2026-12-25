#pragma once
#include "common/Codec.h"
#include "common/Executor.h"
#include "common/Observers.h"

JL_COMPONENT_BEGIN(playback_controls)

struct SelectorState {
    std::string name;
    std::vector<std::string> values;
    std::optional<std::size_t> selected;
};
// ReplayGain and DSP end with "Configure...", which opens a page and is never what is selected.
bool isCommand(const SelectorState& state, std::size_t index);

// The lists that foobar2000 offers for toolbars: output device, ReplayGain, DSP preset and so on. Main thread. Nothing
// throws: what fails is on the console.
struct Selectors {
    static constexpr Millis kWait{100};                        // foobar2000 reports some changes several times

    virtual ~Selectors() = default;
    virtual std::vector<std::pair<Uuid, std::string>> list() = 0;   // with their names
    virtual std::optional<SelectorState> state(const Uuid& id) = 0;   // nothing: there is no such list
    virtual void opens(const Uuid& id) = 0;                    // its values are about to be shown, so that it can renew them
    virtual void select(const Uuid& id, std::size_t index) = 0;
    // Of any list whose state was asked for, together a moment later and never inside select.
    virtual ObserverList<>& changed() = 0;
};
// "Output Switcher" is Output here. If there is no long name, the other one.
std::string selectorName(std::string_view longName, std::string_view shortName);

JL_COMPONENT_END
