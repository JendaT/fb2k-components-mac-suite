//
//  TidalSaveMenu.cpp
//
//  Playlist context-menu commands "Save to library (music.hq)", "Save to
//  folder..." and "Save to intake folder". Personal feature: hidden unless
//  the tidal.TI_download_on gate is set in the fb2k config store and the
//  selection contains at least one tidal:// track. The library command also
//  needs a library root configured in preferences and the intake command an
//  income folder; the folder command asks for a destination instead, for when
//  the music.hq layout is not where the album belongs.
//
//  "Save to intake folder" also points the playlist rows at the saved files
//  as each one is ready, so the playlist plays the local copy and intake
//  colours it after the next intake scan.
//

#include "tidal/fb2k/TidalSaveMenu.h"

#include "tidal/MenuText.h"
#include "tidal/fb2k/TidalConfig.h"
#include "tidal/fb2k/TidalMenuActions.h"
#include "tidal/fb2k/TidalSavedFiles.h"
#include "tidal/fb2k/TidalSaver.h"

using namespace jl;

namespace {

// {D4B7A1C2-9E35-4F6B-8A21-3C5D7E90F412}
static const GUID g_saveToLibraryGUID =
    { 0xd4b7a1c2, 0x9e35, 0x4f6b, { 0x8a, 0x21, 0x3c, 0x5d, 0x7e, 0x90, 0xf4, 0x12 } };
// {6E2F9B14-7C3A-4D85-B1E0-5A8C2F4D9E37}
static const GUID g_saveToFolderGUID =
    { 0x6e2f9b14, 0x7c3a, 0x4d85, { 0xb1, 0xe0, 0x5a, 0x8c, 0x2f, 0x4d, 0x9e, 0x37 } };
// {4B497995-B558-450C-8013-94AA7F70F6B1}
static const GUID g_saveToIntakeGUID =
    { 0x4b497995, 0xb558, 0x450c, { 0x80, 0x13, 0x94, 0xaa, 0x7f, 0x70, 0xf6, 0xb1 } };

using tidal::SaveTarget;
using tidal::TidalConfig;

static SaveTarget targetOf(unsigned index) {
    return index == 1 ? SaveTarget::Folder : index == 2 ? SaveTarget::Intake : SaveTarget::Library;
}

/// Opens at the last folder used, else the library root. Nothing when
/// cancelled.
static std::optional<std::string> chooseFolder(std::size_t count, bool &isFlat) {
    std::string start = TidalConfig::getLastSaveFolder();
    if (start.empty()) start = TidalConfig::getLibraryRoot();
    const tidal::FolderPick pick = tidal::pickSaveFolder(count, TidalConfig::isSaveFlat(), start);
    // Remembered even when the panel is cancelled: a deliberate click on the
    // box is a preference either way.
    TidalConfig::setSaveFlat(pick.isFlat);
    isFlat = pick.isFlat;
    if (!pick.folder || pick.folder->empty()) return std::nullopt;
    TidalConfig::setLastSaveFolder(*pick.folder);
    return pick.folder;
}

class SaveMenu : public contextmenu_item_simple {
public:
    explicit SaveMenu(std::function<tidal::LibrarySaver &()> saver) : saver_(std::move(saver)) {}

    unsigned get_num_items() override { return 3; }

    void get_item_name(unsigned p_index, pfc::string_base &out) override { out = tidal::saveCommandName(targetOf(p_index), 1).c_str(); }

    GUID get_item_guid(unsigned p_index) override {
        switch (targetOf(p_index)) {
            case SaveTarget::Folder: return g_saveToFolderGUID;
            case SaveTarget::Intake: return g_saveToIntakeGUID;
            case SaveTarget::Library: break;
        }
        return g_saveToLibraryGUID;
    }

    bool get_item_description(unsigned p_index, pfc::string_base &out) override {
        out = tidal::saveCommandDescription(targetOf(p_index));
        return true;
    }

    GUID get_parent() override { return contextmenu_groups::root; }

    bool context_get_display(unsigned p_index, metadb_handle_list_cref p_data, pfc::string_base &p_out, unsigned &,
                             const GUID &) override {
        const SaveTarget target = targetOf(p_index);
        if (!TidalConfig::isDownloadFeatureEnabled()) return false;
        // The library and intake commands need their folder; the folder command
        // asks.
        if (target == SaveTarget::Library && TidalConfig::getLibraryRoot().empty()) return false;
        if (target == SaveTarget::Intake && TidalConfig::getIncomeFolder().empty()) return false;
        const std::size_t count = tidal::saveKeysOf(p_data).size();
        if (count == 0) return false;
        p_out = tidal::saveCommandName(target, count).c_str();
        return true;
    }

    void context_command(unsigned p_index, metadb_handle_list_cref p_data, const GUID &) override {
        std::vector<std::string> keys = tidal::saveKeysOf(p_data);
        if (keys.empty()) return;
        tidal::SaveOptions options{.target = targetOf(p_index)};
        std::string folder;
        switch (options.target) {
            case SaveTarget::Library: break;
            case SaveTarget::Folder: {
                const auto chosen = chooseFolder(keys.size(), options.isFlat);
                if (!chosen) return;
                folder = *chosen;
                break;
            }
            case SaveTarget::Intake:
                folder = TidalConfig::getIncomeFolder();
                if (folder.empty()) return;
                // Captured now, while the selection and the active playlist are
                // the ones the user acted on.
                options.swap = tidal::swapContextOf(p_data);
        }
        saver_().save(std::move(keys), folder, std::move(options));
    }

private:
    const std::function<tidal::LibrarySaver &()> saver_;
};

class TidalSaveMenu : public SaveMenu {
public:
    TidalSaveMenu() : SaveMenu(tidal::librarySaver) {}
};

FB2K_SERVICE_FACTORY(TidalSaveMenu);

}

JL_COMPONENT_BEGIN(tidal)

service_ptr_t<contextmenu_item> makeSaveMenu(LibrarySaver &saver) {
    return new service_impl_t<SaveMenu>([&saver]() -> LibrarySaver & { return saver; });
}

JL_COMPONENT_END
