//
//  OrganizerPage.cpp
//  foo_plorg
//

#include "plorg/OrganizerPage.h"

#include "common/LinkPaths.h"
#include "common/Text.h"
#include "plorg/PlorgSettings.h"

#include <algorithm>
#include <iterator>

JL_COMPONENT_BEGIN(plorg)

namespace {

using Kind = SettingRow::Kind;

// The switches that are stored together, and that Reset sets.
struct Switch {
    const char *id, *key;
    bool fallback;
};
constexpr Switch kSwitches[] = {
    {"singleClick", settings::kSingleClickActivate, settings::kDefaultSingleClickActivate},
    {"doubleClick", settings::kDoubleClickPlay, settings::kDefaultDoubleClickPlay},
    {"autoReveal", settings::kAutoRevealPlaying, settings::kDefaultAutoRevealPlaying},
    {"icons", settings::kShowIcons, settings::kDefaultShowIcons},
    {"treeLines", settings::kShowTreeLines, settings::kDefaultShowTreeLines},
    {"transparent", settings::kTransparentBackground, settings::kDefaultTransparentBackground},
    {"checkOnStartup", settings::kCheckCorruptedOnStartup, settings::kDefaultCheckCorruptedOnStartup},
    {"volumeSync", settings::kAutoVolumeSync, settings::kDefaultAutoVolumeSync},
    {"volumeRestart", settings::kAutoRestartAfterVolumeSync, settings::kDefaultAutoRestartAfterVolumeSync},
    {"volumeSelfHeal", settings::kVolumeSelfHeal, settings::kDefaultVolumeSelfHeal},
};
constexpr Switch kTraktorSwitches[] = {
    {page::kTraktorEnabled, settings::kTraktorEnabled, settings::kDefaultTraktorEnabled},
    {page::kTraktorWrite, settings::kTraktorWrite, settings::kDefaultTraktorWrite},
    {page::kTraktorSuggest, settings::kTraktorSuggest, settings::kDefaultTraktorSuggest},
};

const char *keyOf(const std::string &id) {
    if (id == page::kMirrorSubfolder) return settings::kMirrorSubfolder;
    return id == page::kMirrorShareFolder ? settings::kMirrorShareFolder : settings::kTraktorCollection;
}

// --- Rows ---

class Rows {
public:
    void card(const std::string &title, int column) {
        PageRow &row = add(Kind::Heading, title, title);
        row.row.column = column;
        shownBy_.clear();
    }
    // Of the rows from here to the end of the card.
    void onlyWith(const std::string &toggle) { shownBy_ = toggle; }
    PageRow &add(Kind kind, const std::string &id, const std::string &label, const std::string &help = "") {
        PageRow row;
        row.row.kind = kind;
        row.row.id = id;
        row.row.label = label;
        row.row.help = help;
        row.shownBy = shownBy_;
        out.push_back(std::move(row));
        return out.back();
    }
    PageRow &toggle(const std::string &id, const std::string &label, const std::string &help = "") { return add(Kind::Toggle, id, label, help); }
    PageRow &field(const std::string &id, const std::string &label, const std::string &empty, const std::string &help = "") {
        PageRow &row = add(Kind::Text, id, label, help);
        row.row.prompt = empty;
        return row;
    }
    void chooser(const std::string &id, const std::string &spokenName, const std::string &spokenHelp = "") {
        PageRow &row = add(Kind::Button, id, "Choose...");
        row.row.sameLine = true;
        row.row.spokenName = spokenName;
        row.spokenHelp = spokenHelp;
    }
    std::vector<PageRow> out;

private:
    std::string shownBy_;
};

void addTraktor(Rows &rows, bool mac) {
    rows.card("Traktor", 0);
    rows.toggle(page::kTraktorEnabled, "Link playlists with Traktor", mac ? "macOS may ask whether foobar2000 may read your Documents folder." : "");
    rows.onlyWith(page::kTraktorEnabled);
    rows.field(page::kTraktorCollection, "Collection", "Found automatically", "Traktor's collection.nml. Empty = found automatically.");
    rows.chooser(page::kTraktorChoose, "Choose Traktor's collection");
    rows.add(Kind::Note, page::kTraktorStatus, "");
    rows.toggle(page::kTraktorWrite, "Let plorg change Traktor's collection", "Only while Traktor is closed. A backup is kept.");
    rows.toggle(page::kTraktorSuggest, "Suggest updates when Traktor quits");
    rows.add(Kind::Button, page::kTraktorFolders, "Folders...").spokenHelp = "Where foobar2000 finds the files on Traktor's disks.";
}

// The texts are the same in every JL component. Every row is always shown: the folder and the sync matter before the
// option is ticked.
void addLinkPaths(Rows &rows) {
    namespace texts = link_paths::texts;
    static constexpr const char *kFolderHelp = "Usually the same folder as the Mirror SSD share folder.";
    rows.card(std::string(texts::kCardTitle), 1);
    rows.toggle(page::kLinkPathsEnabled, std::string(texts::kOptionTitle), std::string(texts::kOptionHint));
    // No Choose...: a folder chooser follows the link to the share.
    rows.field(page::kLinkPathsFolder, std::string(texts::kFolderHeading), std::string(texts::kFolderPlaceholder)).spokenHelp = kFolderHelp;
    rows.add(Kind::Note, page::kLinkPathsStatus, "", kFolderHelp);
    rows.toggle(page::kLinkPathsSync, std::string(texts::kSyncTitle), std::string(texts::kSyncHint));
}

void addMirror(Rows &rows, bool mac) {
    static constexpr const char *kSubfolderHelp = "The folder on the SSD that holds the same files as the share folder. Empty = the SSD's top level.";
    rows.card("Mirror SSD", 1);
    rows.toggle(page::kMirrorEnabled, "Show which tracks are on a mirror SSD",
                "Adds %plorg_mirror_status%: whether a track under a share folder is also on an external SSD.");
    rows.onlyWith(page::kMirrorEnabled);
    rows.add(Kind::Choice, page::kMirrorDisk, "SSD");
    rows.field(page::kMirrorSubfolder, "Folder on the SSD", "The SSD's top level", kSubfolderHelp);
    rows.chooser(page::kMirrorChoose, "Choose folder on the SSD", kSubfolderHelp);
    rows.field(page::kMirrorShareFolder, "Share folder", "Not set",
               mac ? "The folder foobar2000's track paths start with, usually the share's link (the link folder under Adding files)."
                   : "The folder foobar2000's track paths start with, such as Z:\\Music or \\\\server\\share.");
    rows.add(Kind::Note, page::kMirrorStatus, "");
    rows.add(Kind::Button, page::kMirrorRescan, "Rescan now");
    rows.add(Kind::Note, "mirrorField", "Title formatting field: %plorg_mirror_status%");
}

// --- Layout ---

constexpr double kPageWidth = 660, kMargin = 20, kColumnGap = 16;
constexpr double kColumnWidth = (kPageWidth - 2 * kMargin - kColumnGap) / 2;
constexpr double kCardGap = 16, kCardPad = 14, kRowGap = 12, kTitleGap = 10;
constexpr double kHintIndent = 20;                // under a checkbox's title
constexpr double kTitleY = 20, kTop = 52;         // the first card, below the title
constexpr double kInnerWidth = kColumnWidth - 2 * kCardPad;

// The path's folders, without the root.
std::vector<std::string_view> namesIn(std::string_view path, path::Style style) {
    std::vector<std::string_view> out = path::components(path, style);
    if (!out.empty() && path::isAbsolute(path, style)) out.erase(out.begin());
    return out;
}

const std::string &nameOf(const MirrorVolume &disk, const std::string &other) {
    return disk.name.empty() ? other : disk.name;
}

} // namespace

std::vector<PageRow> organizerPageRows(path::Style platform) {
    const bool mac = platform == path::Style::Posix;
    Rows rows;
    rows.card("Behavior", 0);
    rows.toggle("singleClick", "Activate playlist on single click");
    rows.toggle("doubleClick", "Play next track on double-click");
    rows.toggle("autoReveal", "Auto-reveal currently playing playlist");
    rows.toggle(page::kEncodedNames, "Encode folder path in playlist names", "e.g. \"Rock \u00BB 80s \u00BB My Playlist\" in foobar2000.");

    rows.card("Appearance", 0);
    rows.toggle("icons", "Show folder/playlist icons");
    rows.toggle("treeLines", "Show tree connection lines", "Best with one nesting level.");
    rows.toggle("transparent", "Transparent background (glass effect)", "Takes effect after a restart.");
    rows.field(page::kNodeFormat, "Node format", settings::kDefaultNodeFormat, "Variables: %node_name%, %is_folder%, %count%");
    addTraktor(rows, mac);

    if (mac) {
        rows.card("Network volumes", 1);
        rows.toggle("volumeSync", "Auto-repair volume UUIDs on startup", "Fixes playlists when SMB shares remount with a new UUID.");
        rows.toggle("volumeRestart", "Prompt to restart after repairs");
        rows.toggle("volumeSelfHeal", "Self-register mounted volumes", "Only volumes that have no working bookmark.");
    }
    rows.card("Diagnostics", 1);
    rows.toggle("checkOnStartup", "Check for corrupted playlists on startup");
    rows.add(Kind::Button, page::kCheckNow, "Check Now...");
    if (mac) addLinkPaths(rows);
    addMirror(rows, mac);
    return std::move(rows.out);
}

PageLayout layoutPage(std::span<const PageRow> rows, const std::function<bool(const std::string &id)> &ticked, const PageMeasure &measure) {
    PageLayout out;
    out.title = {kMargin, kTitleY};
    out.rows.resize(rows.size());
    double bottoms[2] = {kTop, kTop};
    size_t card = rows.size();
    double x = 0, y = 0;
    const auto endCard = [&] {
        if (card == rows.size()) return;
        Rect &box = out.rows[card].control;
        box.h = y - kRowGap + kCardPad - box.y;  // the last row's gap becomes the card's padding
        bottoms[rows[card].row.column] = box.bottom() + kCardGap;
    };
    const auto help = [&](size_t i, double indent, double gap) {
        if (rows[i].row.help.empty()) return;
        const double width = kInnerWidth - indent;
        out.rows[i].help = {x + indent, y + gap, width, measure.help(i, width)};
        y = out.rows[i].help.bottom();
    };
    const auto label = [&](size_t i) {
        out.rows[i].label = {x, y, kInnerWidth, 17};
        y += 21;
    };

    for (size_t i = 0; i < rows.size(); i++) {
        const SettingRow &row = rows[i].row;
        RowBoxes &boxes = out.rows[i];
        if (row.kind == Kind::Heading) {
            endCard();
            card = i;
            const double left = kMargin + row.column * (kColumnWidth + kColumnGap), top = bottoms[row.column];
            x = left + kCardPad;
            y = top + kCardPad;
            boxes.control = {left, top, kColumnWidth, 0};
            boxes.label = {x, y, 0, measure.title(i)};
            y += boxes.label.h + kTitleGap;
            continue;
        }
        boxes.shown = rows[i].shownBy.empty() || ticked(rows[i].shownBy);
        if (!boxes.shown || row.sameLine) continue;
        switch (row.kind) {
            case Kind::Toggle:
                boxes.control = {x, y, kInnerWidth, 18};
                y += 21;
                help(i, kHintIndent, 0);
                break;
            case Kind::Choice:
                label(i);
                boxes.control = {x - 2, y, kInnerWidth + 4, 26};
                y += 30;
                help(i, 0, 0);
                break;
            case Kind::Text: {
                label(i);
                const double height = std::max(22.0, measure.field(i));
                double width = kInnerWidth, line = height;
                if (i + 1 < rows.size() && rows[i + 1].row.sameLine) {
                    const Size button = measure.button(i + 1);
                    width -= button.w + 8;
                    line = std::max(height, button.h);
                    out.rows[i + 1].control = {x + kInnerWidth - button.w, y + (line - button.h) / 2, button.w, button.h};
                }
                boxes.control = {x, y + (line - height) / 2, width, height};
                y += line + 4;
                help(i, 0, 0);
                break;
            }
            case Kind::Button: {
                const Size button = measure.button(i);
                boxes.control = {x, y, button.w, button.h};
                y += button.h;
                help(i, 0, 4);
                break;
            }
            default:
                boxes.control = {x, y, kInnerWidth, measure.label(i, kInnerWidth)};
                y += boxes.control.h;
                help(i, 0, 2);
                break;
        }
        y += kRowGap;
    }
    endCard();
    out.reset = {kMargin, std::max(bottoms[0], bottoms[1]), measure.reset.w, measure.reset.h};
    out.size = {kPageWidth, out.reset.bottom() + std::max(0.0, measure.resetOverhang) + kMargin};
    return out;
}

OrganizerPage::OrganizerPage(Services services, View view) : services_(std::move(services)), view_(std::move(view)) {}

void OrganizerPage::load() {
    SettingsStore &store = *services_.settings;
    for (const Switch &s : kSwitches) ticks_[s.id] = store.getBool(s.key, s.fallback);
    for (const Switch &s : kTraktorSwitches) ticks_[s.id] = store.getBool(s.key, s.fallback);
    ticks_[page::kEncodedNames] = store.getBool(settings::kPathEncodedNames, settings::kDefaultPathEncodedNames);
    ticks_[page::kMirrorEnabled] = mirrorEnabled(store);
    nodeFormat_ = textSetting(store, settings::kNodeFormat, settings::kDefaultNodeFormat);
}

bool OrganizerPage::ticked(const std::string &id) const {
    const auto found = ticks_.find(id);
    return found != ticks_.end() && found->second;
}

void OrganizerPage::setTicked(const std::string &id, bool on) {
    ticks_[id] = on;
    if (id == page::kEncodedNames) return setEncodedNames(on);
    if (id == page::kMirrorEnabled) {
        services_.settings->setInt(settings::kMirrorEnabled, on ? 1 : 0);
        return view_.mirrorChanged();
    }
    const auto traktor = std::ranges::find_if(kTraktorSwitches, [&](const Switch &s) { return id == s.id; });
    if (traktor == std::end(kTraktorSwitches)) return save();
    services_.settings->setBool(traktor->key, on);
    view_.traktorChanged();
}

void OrganizerPage::save() {
    for (const Switch &s : kSwitches) services_.settings->setBool(s.key, ticks_[s.id]);
    if (!nodeFormat_.empty()) {
        services_.settings->setString(settings::kNodeFormat, nodeFormat_);
        services_.tree.nodeFormat = nodeFormat_;
    }
    view_.settingsChanged();
}

void OrganizerPage::reset() {
    for (const Switch &s : kSwitches) ticks_[s.id] = s.fallback;
    nodeFormat_ = settings::kDefaultNodeFormat;
    save();
    // By itself, as it renames the playlists.
    if (ticks_[page::kEncodedNames]) {
        ticks_[page::kEncodedNames] = false;
        setEncodedNames(false);
    }
    view_.refresh();
}

void OrganizerPage::setEncodedNames(bool on) {
    if (on == services_.settings->getBool(settings::kPathEncodedNames, settings::kDefaultPathEncodedNames)) return;
    if (on) {
        services_.tree.migrateToEncodedNames();
        services_.settings->setBool(settings::kPathEncodedNames, true);
        services_.log->line("Path-encoded names enabled");
        return view_.settingsChanged();
    }
    const int64_t collisions = services_.tree.countCollisions();
    if (collisions <= 0) return leaveEncodedNames();
    services_.prompts->ask({.title = "Name collisions detected",
                            .message = std::to_string(collisions) + " playlists share the same name across different folders. "
                                                                    "Disabling path encoding will add suffixes to resolve conflicts.",
                            .buttons = {"Proceed", "Cancel"},
                            .cancel = 1,
                            .warning = true},
                           life_.guard([this](int button) {
                               // The switch may have been clicked again before the question was there.
                               const bool stay = button != 0;
                               if (!stay && services_.settings->getBool(settings::kPathEncodedNames, settings::kDefaultPathEncodedNames)) leaveEncodedNames();
                               if (std::exchange(ticks_[page::kEncodedNames], stay) != stay) view_.refresh();
                           }));
}

void OrganizerPage::leaveEncodedNames() {
    services_.tree.migrateFromEncodedNames();
    services_.settings->setBool(settings::kPathEncodedNames, false);
    services_.tree.save();  // names that were changed to be different
    services_.log->line("Path-encoded names disabled");
    view_.settingsChanged();
}

// --- Paths ---

std::string OrganizerPage::text(const std::string &id) const {
    return textSetting(*services_.settings, keyOf(id));
}

OrganizerPage::Entry OrganizerPage::storeSubfolder(const std::string &value) {
    if (value == text(page::kMirrorSubfolder)) return {.text = value, .refusal = {}, .stored = false};
    services_.settings->setString(settings::kMirrorSubfolder, value);
    view_.mirrorChanged();
    return {.text = value, .refusal = {}, .stored = true};
}

OrganizerPage::Entry OrganizerPage::enterSubfolder(const std::string &typed) {
    std::string value;
    if (normalizeSubfolder(typed, value, services_.style)) return storeSubfolder(value);
    const char *refusal = services_.style == path::Style::Windows ? "Refused: enter a folder on the SSD, without the drive, \"..\" or a leading \"\\\"."
                                                                  : "Refused: the folder on the SSD takes no \"..\" and no leading \"/\".";
    return {.text = text(page::kMirrorSubfolder), .refusal = refusal, .stored = false};
}

OrganizerPage::Entry OrganizerPage::enterPath(const std::string &id, const std::string &typed, const char *refusal, const std::function<void()> &changed) {
    const std::string value(text::trim(typed)), saved = text(id);
    if (!isValidShareFolder(value, services_.home, services_.style)) return {.text = saved, .refusal = refusal, .stored = false};
    if (value == saved) return {.text = value, .refusal = {}, .stored = false};
    services_.settings->setString(keyOf(id), value);
    changed();
    return {.text = value, .refusal = {}, .stored = true};
}

OrganizerPage::Entry OrganizerPage::enterShareFolder(const std::string &typed) {
    return enterPath(page::kMirrorShareFolder, typed, "Refused: the share folder must be absolute or start with ~/.", view_.mirrorChanged);
}

OrganizerPage::Entry OrganizerPage::enterCollection(const std::string &typed) {
    return enterPath(page::kTraktorCollection, typed, "Refused: the collection must be absolute or start with ~/.", view_.traktorChanged);
}

OrganizerPage::Entry OrganizerPage::enterLinkFolder(const std::string &typed, const std::string &saved) const {
    const std::string value = link_paths::normalizeFolderSetting(typed, services_.home);
    if (value.empty() && !text::trim(typed).empty()) {
        return {.text = saved, .refusal = "Refused: the link folder must be absolute or start with ~/.", .stored = false};
    }
    return {.text = value, .refusal = {}, .stored = value != saved};
}

// --- The mirror's disk ---

OrganizerPage::DiskChoices OrganizerPage::disks() {
    const std::string uuid = text::upper(textSetting(*services_.settings, settings::kMirrorVolumeUUID));
    const std::string name = textSetting(*services_.settings, settings::kMirrorVolumeName);
    DiskChoices out;
    out.choices.push_back({"None", {}});
    for (MirrorVolume &disk : services_.disks()) {
        if (!uuid.empty() && disk.uuid == uuid) out.selected = out.choices.size();
        std::string title = disk.name + " (" + disk.mountPath + ')';
        out.choices.push_back({std::move(title), std::move(disk)});
    }
    if (!uuid.empty() && out.selected == 0) {
        out.selected = out.choices.size();
        const MirrorVolume saved{.uuid = uuid, .name = name, .mountPath = {}, .device = {}};
        out.choices.push_back({nameOf(saved, uuid) + " (not connected)", saved});
    }
    out.connected = !out.choices[out.selected].second.mountPath.empty();
    return out;
}

bool OrganizerPage::chooseDisk(const MirrorVolume &disk) {
    if (disk.uuid == text::upper(textSetting(*services_.settings, settings::kMirrorVolumeUUID))) return false;
    services_.settings->setString(settings::kMirrorVolumeUUID, disk.uuid);
    services_.settings->setString(settings::kMirrorVolumeName, disk.name);
    view_.mirrorChanged();
    return true;
}

// At the current folder, or its nearest parent that is there.
std::optional<OrganizerPage::FolderQuestion> OrganizerPage::askSubfolder(const MirrorVolume &disk) {
    if (disk.mountPath.empty() || disk.uuid.empty()) return std::nullopt;
    FolderQuestion out{.disk = disk, .message = {}, .start = disk.mountPath};
    out.disk.name = nameOf(disk, std::string(path::fileName(disk.mountPath, services_.style)));
    out.message = "Choose the folder on " + out.disk.name + " that holds the same files as the share folder.";
    std::string below;
    if (!normalizeSubfolder(text(page::kMirrorSubfolder), below, services_.style) || below.empty()) return out;
    for (std::string folder = path::join(disk.mountPath, below, services_.style); folder.size() > disk.mountPath.size();
         folder = path::parent(folder, services_.style)) {
        const auto info = services_.files->stat(folder);
        if (!info || info.value().type != FileInfo::Type::Folder) continue;
        out.start = folder;
        break;
    }
    return out;
}

OrganizerPage::Entry OrganizerPage::takeSubfolder(const MirrorVolume &asked, const std::string &chosen) {
    const auto refused = [&](const std::string &why) { return Entry{.text = text(page::kMirrorSubfolder), .refusal = why, .stored = false}; };
    // It may have been unplugged, or mounted elsewhere, meanwhile.
    const std::vector<MirrorVolume> disks = services_.disks();
    const auto disk = std::ranges::find(disks, asked.uuid, &MirrorVolume::uuid);
    if (disk == disks.end()) return refused(asked.name + " is not connected.");
    const std::string otherDisk = "Choose a folder on " + nameOf(*disk, asked.name) + '.';

    // The mount table and a folder chooser may write one name in two ways.
    const auto composed = [](const std::string &path) { return text::normalize(path, text::Form::Composed); };
    if (chosen.empty() || !pathIsAtOrBelow(composed(chosen), composed(disk->mountPath), services_.style)) return refused(otherDisk);

    // What is below the mount keeps the spelling it has on the disk.
    const auto names = namesIn(chosen, services_.style);
    std::string below, value;
    for (size_t i = namesIn(disk->mountPath, services_.style).size(); i < names.size(); i++) {
        below = below.empty() ? std::string(names[i]) : path::join(below, names[i], services_.style);
    }
    if (!normalizeSubfolder(below, value, services_.style)) return refused(otherDisk);
    return storeSubfolder(value);
}

std::string mirrorCountText(const std::string &number) {
    return number + " playlist tracks under the share folder";
}

JL_COMPONENT_END
