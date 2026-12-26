//
//  PageCases.h
//
//  What tests/fixtures/preferences.txt was recorded from: the preferences page while the user works with it and disks come
//  and go. A PageSubject takes what the user does and gives what the page shows and what is stored.
//

#pragma once

#include "plorg/PlorgSettings.h"
#include "plorg/tests/TreeCases.h"

#include <array>
#include <cstddef>
#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace page_cases {

namespace keys = jl::plorg::settings;
using tree_cases::Forest;
using tree_cases::Random;
using tree_cases::shown;
using tree_cases::Strings;

inline const std::string kHome = "/Users/me";

struct Disk {
    std::string uuid, name, mount;
};
struct Switch {
    const char *id, *key;
};
// In the order of the page.
inline constexpr std::array kSwitches = {
    Switch{"singleClick", keys::kSingleClickActivate},  Switch{"doubleClick", keys::kDoubleClickPlay},      Switch{"autoReveal", keys::kAutoRevealPlaying},
    Switch{"encodedNames", keys::kPathEncodedNames},    Switch{"icons", keys::kShowIcons},                  Switch{"treeLines", keys::kShowTreeLines},
    Switch{"transparent", keys::kTransparentBackground}, Switch{"traktorEnabled", keys::kTraktorEnabled},   Switch{"traktorWrite", keys::kTraktorWrite},
    Switch{"traktorSuggest", keys::kTraktorSuggest},    Switch{"volumeSync", keys::kAutoVolumeSync},        Switch{"volumeRestart", keys::kAutoRestartAfterVolumeSync},
    Switch{"volumeSelfHeal", keys::kVolumeSelfHeal},    Switch{"checkOnStartup", keys::kCheckCorruptedOnStartup}, Switch{"mirrorEnabled", keys::kMirrorEnabled},
};
inline constexpr std::array kTexts = {keys::kNodeFormat, keys::kMirrorVolumeUUID, keys::kMirrorVolumeName, keys::kMirrorSubfolder, keys::kMirrorShareFolder, keys::kTraktorCollection};

struct World {
    std::map<std::string, int> numbers;           // the settings
    std::map<std::string, std::string> texts;
    std::vector<Disk> disks;
    Strings folders;                              // that are there
    Strings playlists;                            // foobar2000's
    Forest tree;
    int answer = 0;                               // the button for the next question
    std::string log;

    void note(const std::string &line) { log += line + '\n'; }
    void asked(const std::string &title, const std::string &message, const Strings &buttons) { note("ask " + shown(title) + ' ' + shown(message) + ' ' + shown(buttons)); }
    bool isFolder(const std::string &path) const {
        for (const std::string &folder : folders) {
            if (folder == path || folder.starts_with(path + '/')) return true;
        }
        return false;
    }
};

struct PageSubject {
    enum class Field { NodeFormat, Subfolder, ShareFolder, Collection };
    virtual ~PageSubject() = default;
    virtual void open() = 0;
    virtual void tick(const std::string &id) = 0;                   // the other way
    virtual void enter(Field field, const std::string &text) = 0;
    virtual void reset() = 0;
    virtual void disksChanged() = 0;
    virtual void chooseDisk(size_t index) = 0;
    virtual size_t disks() = 0;                                     // in the pop-up, 0 while it is hidden
    virtual void askSubfolder() = 0;                                // notes the question
    virtual void takeSubfolder(const std::string &path) = 0;        // the answer
    virtual std::string screen() = 0;
};

struct Screen {
    std::string text;
    void tick(const std::string &id, bool on) { text += id + (on ? "+ " : "- "); }
    void field(const std::string &name, const std::string &value, const std::string &help, bool refused) {
        text += name + ' ' + shown(value) + ' ' + shown(help) + (refused ? " refused\n" : "\n");
    }
    void choices(const Strings &titles, size_t selected, bool canChoose) {
        for (size_t i = 0; i < titles.size(); i++) text += (i == selected ? " *" : " ") + shown(titles[i]);
        text += canChoose ? " choose\n" : "\n";
    }
};

inline std::vector<Disk> someDisks(Random &r) {
    static const std::vector<Disk> kAll = {{"AAAA-1", "SSD", "/Volumes/SSD"}, {"AAAA-1", "SSD 1", "/Volumes/SSD 1"}, {"BBBB-2", "\u0158eka", "/Volumes/\u0158eka"}, {"CCCC-3", "", "/Volumes/X"}, {"", "No id", "/Volumes/No id"}};
    std::vector<Disk> out;
    for (const Disk &disk : kAll) {
        if (r.oneIn(2)) out.push_back(disk);
    }
    return out;
}

inline std::string run(uint32_t seed, World &world, PageSubject &t) {
    using Field = PageSubject::Field;
    Random r(seed);
    for (const Switch &s : kSwitches) {
        if (r.oneIn(3)) world.numbers[s.key] = static_cast<int>(r.below(2));
    }
    if (r.oneIn(2)) world.texts[keys::kNodeFormat] = r.of(Strings{"", "%node_name% (%count%)"});
    if (r.oneIn(2)) world.texts[keys::kMirrorVolumeUUID] = r.of(Strings{"aaaa-1", "BBBB-2", "DDDD-4", ""});
    if (r.oneIn(2)) world.texts[keys::kMirrorVolumeName] = r.of(Strings{"SSD", "Old", ""});
    if (r.oneIn(2)) world.texts[keys::kMirrorSubfolder] = r.of(Strings{"Music/In", "Music", "../x"});
    if (r.oneIn(2)) world.texts[keys::kMirrorShareFolder] = "~/share";
    world.disks = someDisks(r);
    for (const std::string folder : {"/Volumes/SSD/Music", "/Volumes/SSD/Music/In", "/Volumes/X/Music", "/Volumes/\u0158eka/Music"}) {
        if (r.oneIn(2)) world.folders.push_back(folder);
    }
    // The same name in two folders, or not.
    const bool twice = r.oneIn(2);
    world.tree = {{true, false, "Rock", {{false, false, "80s", {}}, {false, false, "Mine", {}}}}, {true, false, "Jazz", {{false, false, twice ? "80s" : "Other", {}}}}};
    const auto encoded = world.numbers.find(keys::kPathEncodedNames);
    const bool encodes = encoded == world.numbers.end() || encoded->second != 0;
    world.playlists = encodes ? Strings{"Rock \u00BB 80s", "Rock \u00BB Mine", twice ? "Jazz \u00BB 80s" : "Jazz \u00BB Other"} : Strings{"80s", "Mine", twice ? "80s" : "Other"};

    const auto after = [&](const std::string &what) {
        world.note(what + '\n' + t.screen());
        std::string stored = "stored";
        for (const Switch &s : kSwitches) {
            const auto found = world.numbers.find(s.key);
            stored += found == world.numbers.end() ? " ?" : ' ' + std::to_string(found->second);
        }
        for (const char *key : kTexts) {
            const auto found = world.texts.find(key);
            stored += found == world.texts.end() ? " ?" : ' ' + shown(found->second);
        }
        world.note(stored + ' ' + shown(world.playlists));
    };
    t.open();
    after("open");
    const size_t steps = 5 + r.below(20);
    for (size_t step = 0; step < steps; step++) {
        const size_t kind = r.below(20);
        world.answer = static_cast<int>(r.below(2));
        if (kind < 5) {
            t.tick(kSwitches[r.below(kSwitches.size())].id);
        } else if (kind == 5) {
            t.tick("encodedNames");
        } else if (kind == 6) {
            t.tick("mirrorEnabled");
        } else if (kind == 7) {
            t.enter(Field::NodeFormat, r.of(Strings{"", "%count%", "%node_name%", " x "}));
        } else if (kind < 10) {
            t.enter(Field::Subfolder, r.of(Strings{"", "Music", " Music/In/ ", "/Music", "a/../b", "..", "./Music//x", "\u0158eka"}));
        } else if (kind == 10) {
            t.enter(Field::ShareFolder, r.of(Strings{"", "/Volumes/share", " ~/share ", "~", "~me/x", "share", "~/share"}));
        } else if (kind == 11) {
            t.enter(Field::Collection, r.of(Strings{"", "/x/collection.nml", "~/Traktor/collection.nml", "collection.nml", " \n"}));
        } else if (kind == 12) {
            t.reset();
        } else if (kind < 15) {
            world.disks = someDisks(r);
            t.disksChanged();
        } else if (kind < 17) {
            const size_t some = r.below(12);
            const size_t disks = t.disks();
            if (disks == 0) continue;
            t.chooseDisk(some % disks);
        } else {
            const std::string chosen = r.of(Strings{"/Volumes/SSD", "/Volumes/SSD/Music", "/Volumes/SSD 1/Music/In", "/Volumes/SSD1", "/Volumes/X/a/b", "/Volumes/R\u030Ceka/Music", "/Volumes/\u0158eka/R\u030Ceka", "/", "/Users/me"});
            const bool changed = r.oneIn(4);
            const std::vector<Disk> later = someDisks(r);
            if (t.disks() == 0) continue;
            const size_t before = world.log.size();
            t.askSubfolder();
            if (world.log.find("choose ", before) == std::string::npos) continue;
            if (changed) world.disks = later;
            t.takeSubfolder(chosen);
        }
        after("step " + std::to_string(kind));
    }
    return world.log;
}

inline constexpr uint32_t kSeeds = 600;

} // namespace page_cases
