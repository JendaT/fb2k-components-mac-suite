#if DEBUG

#include "album_art/fb2k/MatchTrial.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

// {A9BB7489-3722-4B8C-86D5-CC067474846D}
constexpr GUID kTrialGuid = {0xa9bb7489, 0x3722, 0x4b8c, {0x86, 0xd5, 0xcc, 0x06, 0x74, 0x74, 0x84, 0x6d}};

class album_art_trial_menu : public contextmenu_item_simple {
public:
    unsigned get_num_items() override { return 1; }
    void get_item_name(unsigned, pfc::string_base& out) override { out = "Album Art: Try Matching"; }
    GUID get_item_guid(unsigned) override { return kTrialGuid; }
    bool get_item_description(unsigned, pfc::string_base& out) override {
        out = "Looks for covers of the selected tracks' albums and writes a report. Saves no cover.";
        return true;
    }
    GUID get_parent() override { return contextmenu_groups::root; }
    void context_command(unsigned, metadb_handle_list_cref tracks, const GUID&) override {
        static auto* const one = new trial::MatchTrial(trialParts());   // never destroyed: an answer may come while the process exits
        one->start(tracks);
    }
};
FB2K_SERVICE_FACTORY(album_art_trial_menu);

}  // namespace

JL_COMPONENT_END

#endif
