#pragma once
//
//  SaveScenarios.h
//
//  Tracks being saved, from the menu or the call to the files on the disk:
//  names, files that exist, everything that can stop halfway, tags, rows that
//  change to the saved files, questions, and what observers are told. The text
//  is compared with ../../tests/fixtures/save_scenarios.txt, recorded from the
//  Mac code before it came to core. The saver writes into the user's library,
//  so each scenario ends with all that is on the disk.
//

#include "FakeSave.h"

JL_COMPONENT_BEGIN(tidal)
namespace saving {

enum class Into { Library, Folder, Flat, Intake };

/// Rows to replace: the playlist, and by save key the paths.
struct Swap {
    int playlist = 1;  // its number
    std::map<std::string, std::vector<std::string>> paths;
};
struct Order {
    std::vector<std::string> keys;
    Into into = Into::Folder;
    std::optional<std::string> folder = {};  // nothing: the usual one of `into`
    std::optional<Swap> swap = {};
};

/// What each platform's test gives.
struct Rig {
    virtual ~Rig() = default;
    /// A saver that has just been made, with an observer, on the current executor.
    virtual void restart() = 0;
    virtual void save(const Order &order, const std::string &folder) = 0;
    virtual void cancelAll() = 0;
    virtual void shutdown() = 0;
    virtual void stopListening() = 0;
    /// Whether anything can be made, renamed or removed right in this folder.
    virtual void setWritable(const std::string &folder, bool isWritable) = 0;
    /// The menu's commands.
    virtual contextmenu_item_simple &menu() = 0;
};

// MARK: The user

struct Answered {
    enum Button { Save, Skip, CancelRemaining } button = Save;
    std::optional<std::string> value = {};  // typed over what is there
};
struct Picked {
    int clicks = 0;                       // on the box
    std::optional<std::string> folder = {};  // nothing: cancelled
};
struct User {
    std::deque<Answered> answers;
    std::function<void()> whileAsked;  // once
    Picked picks;
};
inline User &user() {
    static User &u = *new User;
    return u;
}

/// Called by the rigs when the question about the collection is shown.
inline Answered ask(const std::string &title, const std::string &details, const std::vector<std::string> &buttons, const std::vector<std::string> &choices,
                    const std::string &filled) {
    note("asks " + inQuotes(title) + " | " + details + " | " + text::join(buttons, ", ") + " | " + text::join(choices, ", ") + " | " + inQuotes(filled));
    if (user().whileAsked) std::exchange(user().whileAsked, nullptr)();
    Answered answer;
    if (!user().answers.empty()) {
        answer = user().answers.front();
        user().answers.pop_front();
    }
    note("answered " + buttons.at(answer.button) + (answer.value ? " " + inQuotes(*answer.value) : ""));
    return answer;
}
/// Called by the rigs when the panel for the folder is shown. `click` clicks the box and gives the new message.
inline std::optional<std::string> pick(const std::string &message, const std::string &button, const std::string &box, bool isOn, const std::string &start,
                                       const std::function<std::string()> &click) {
    note("panel " + inQuotes(message) + " | " + button + " | [" + (isOn ? "x" : " ") + "] " + box + " | in " + inQuotes(start));
    for (int i = 0; i < user().picks.clicks; ++i) note("click: " + inQuotes(click()));
    note(user().picks.folder ? "picked " + *user().picks.folder : "cancelled");
    return user().picks.folder;
}

// MARK: What observers are told, called by the rigs

inline const char *outcomeName(int outcome) { return std::array{"saved", "skipped", "failed", "cancelled"}[static_cast<std::size_t>(outcome)]; }
inline std::string because(const std::optional<std::string> &reason) { return reason ? " (" + *reason + ")" : ""; }
inline void toldQueued(std::uint64_t batch, std::size_t count) { note("#" + std::to_string(batch) + " queued, " + std::to_string(count)); }
inline void toldStarted(std::uint64_t batch, const std::string &destination) { note("#" + std::to_string(batch) + " starts into " + destination); }
inline void toldTrack(std::uint64_t batch, std::size_t index, const std::string &name) {
    note("#" + std::to_string(batch) + "." + std::to_string(index) + " " + name);
}
inline void toldTrackEnd(std::uint64_t batch, std::size_t index, const std::string &name, int outcome, const std::optional<std::string> &reason) {
    note("#" + std::to_string(batch) + "." + std::to_string(index) + " " + outcomeName(outcome) + because(reason) + ": " + name);
}
inline void toldEnd(std::uint64_t batch, std::size_t unprocessed, int outcome, const std::optional<std::string> &reason) {
    note("#" + std::to_string(batch) + " ends, " + std::to_string(unprocessed) + " never started, " + outcomeName(outcome) + because(reason));
}

// MARK: What a scenario says

class Saving {
public:
    explicit Saving(Rig &r) : rig(r) {
        executor() = std::make_shared<ManualExecutor>();
        shop() = Shop();
        ffmpeg() = Ffmpeg();
        ffmpegRun() = nullptr;
        tagWriter() = TagWriter();
        timers().clear();
        user() = User();
        local() = syncing::LocalState();
        world().stored.clear();
        world().hasNoPaths = false;
        world().onTags = writeTags;
        debugLoggingCacheRef() = true;
        for (const std::string &folder : {disk().root, disk().temporary}) {
            (void)disk().files->removeTree(folder);
            (void)disk().files->makeFolder(folder, true);
        }
        for (const char *folder : {"library", "intake", "picked"}) (void)disk().files->makeFolder(inRoot(folder), true);
        turnDownloads(true);
        TidalConfig::setLibraryRoot(inRoot("library"));
        TidalConfig::setIncomeFolder(inRoot("intake"));
        TidalConfig::setLastSaveFolder("");
        TidalConfig::setSaveFlat(false);
        TidalConfig::setGenreMapJSON("");
        TidalConfig::setPreferredQuality(Quality::HiResLossless);
        TidalConfig::setDASHEnabled(true);
        record({});
        rig.restart();
        workerLines().clear();
        world().written.clear();
    }
    Saving(const Saving &) = delete;
    Saving &operator=(const Saving &) = delete;

    Rig &rig;

    // MARK: Setting up

    void turnDownloads(bool isOn) { fb2k::configStore::get()->setConfigBool("tidal.TI_download_on", isOn); }
    void song(Song s) { shop().songs[s.id] = std::move(s); }
    void songs(const std::vector<std::string> &ids) {
        int number = 0;
        for (const std::string &id : ids) song({.id = id, .title = "Song " + id, .number = ++number});
    }
    void record(Record r) { shop().records[r.id] = std::move(r); }
    void never(const std::string &key) { shop().instead[key] = std::nullopt; }
    void instead(const std::string &key, syncing::Answer answer) { shop().instead[key] = std::move(answer); }
    /// While the answer to this is awaited.
    void during(const std::string &key, std::function<void()> action) {
        never(key);
        shop().whenAsked[key] = std::move(action);
    }
    auto cancelling() {
        return [this] {
            note("> cancel");
            rig.cancelAll();
        };
    }
    auto quitting() {
        return [this] {
            note("> quit");
            rig.shutdown();
        };
    }
    static std::string stream(const std::string &id) { return "/v1/tracks/" + id + "/playbackinfopostpaywall HI_RES_LOSSLESS"; }
    static std::string audio(const std::string &id) { return cdnUrl(id, "a.flac"); }
    static std::string cover(const std::string &size, const std::string &album = "70") {
        return "https://resources.tidal.com/images/c0/" + album + "/" + size + "x" + size + ".jpg";
    }

    void list(const std::string &name, std::vector<std::string> rows) {
        local().lists.push_back({++local().lastNumber, name, std::move(rows)});
        local().active = local().lists.size() - 1;
    }

    // MARK: Going on

    void queue(const Order &order) {
        const char *const usual = order.into == Into::Library ? "" : order.into == Into::Intake ? "intake" : "picked";
        rig.save(order, order.folder ? *order.folder : *usual ? inRoot(usual) : "");
    }
    void run() {
        do executor()->runAll();
        while (answerNext() || (ffmpegRun() && advanceFfmpeg()));
    }
    void save(const Order &order) {
        queue(order);
        run();
    }
    /// One line for the next batch in both parts.
    void say(const std::string &s) {
        workerLines() += "> " + s + "\n";
        world().written += "> " + s + "\n";
    }

    /// The menu over a selection.
    void menuOver(const std::vector<std::string> &paths) {
        say("menu over " + text::join(paths, ", "));
        const metadb_handle_list items = handles(paths);
        for (unsigned i = 0; i < rig.menu().get_num_items(); ++i) {
            pfc::string8 name;
            unsigned flags = 0;
            if (rig.menu().context_get_display(i, items, name, flags, pfc::guid_null)) note(std::to_string(i) + " " + name.c_str() + (flags ? ", flags" : ""));
        }
    }
    void choose(unsigned item, const std::vector<std::string> &paths) {
        say("command " + std::to_string(item) + " on " + text::join(paths, ", "));
        rig.menu().context_command(item, handles(paths), pfc::guid_null);
        run();
    }

    std::string written() const {
        std::string out = "worker:\n" + workerLines() + "main:\n" + world().written;
        for (const syncing::LocalList &l : local().lists) out += "playlist " + inQuotes(l.name) + ": " + text::join(l.rows, ", ") + "\n";
        out += "disk:\n";
        for (const std::string &file : everythingIn(disk().root)) {
            const bool isAsMade = std::ranges::any_of(std::array{"library", "intake", "picked"}, [&](const char *name) { return file == inRoot(name) + ": empty"; });
            if (!isAsMade) out += "  " + file + "\n";
        }
        for (const std::string &file : everythingIn(disk().temporary)) out += "!! left: " + file + "\n";
        const auto genres = parseJson(TidalConfig::getGenreMapJSON());
        if (genres) out += "genres: " + writeJson(genres.value(), {.keys = JsonWriteOptions::Keys::Bytes, .escapeSlashes = false}) + "\n";
        return shown(out);
    }

private:
    static metadb_handle_list handles(const std::vector<std::string> &paths) {
        metadb_handle_list out;
        for (const std::string &path : paths) out.add_item(player::handleOf(path));
        return out;
    }
};

struct Scenario {
    const char *name;
    void (*run)(Saving &s);
};

inline void beginLog() {
    setLogBackend([](LogLevel level, const char *message) {
        std::string s = message;
        if (s.starts_with("[Tidal] ")) s.erase(0, 8);
        if (!s.starts_with("Library save: ")) return;
        // Why the system refused is said in the platform's words.
        for (const auto &[start, end] : {std::pair{"cannot create ", ": "}, {"could not rename the finished file to ", ": "}, {"write failed: ", " ("}, {"ffmpeg launch failed", ": "}}) {
            const std::size_t length = 14 + std::string_view(start).size();
            if (std::string_view(s).substr(14).starts_with(start)) s = s.substr(0, s.find(end, length)) + " WHY";
        }
        note(std::string("log ") + (level == LogLevel::Error ? "E " : "") + s.substr(14));
    });
}
/// Before the SDK starts.
inline void beginSaving() {
    player::Program &p = player::program();
    p.add(playlist_manager::class_guid, new syncing::SyncPlaylistsService());
    p.add(main_thread_callback_manager::class_guid, new service_impl_t<syncing::MainThread>());
    p.add(metadb::class_guid, new service_impl_t<player::Library>());
    p.add(metadb_io::class_guid, new service_impl_t<player::LibraryIo>());
    p.add(filesystem::class_guid, new service_impl_t<player::Network>());
    p.add(fb2k::configStore::class_guid, new service_impl_t<player::Settings>());
    beginLog();
}
inline std::string outcome(Rig &rig, const Scenario &scenario) {
    Saving saving(rig);
    scenario.run(saving);
    saving.run();
    return saving.written();
}

// MARK: Beside the recording

inline std::string linesWith(const std::string &all, std::string_view part) {
    std::string out;
    for (const std::string_view line : text::split(all, "\n")) {
        if (line.find(part) != std::string_view::npos) out += std::string(text::trim(line, text::TrimSet::Whitespace)) + "\n";
    }
    return out;
}

struct Check {
    const char *name;
    std::string (*got)(Rig &rig);
    std::string wanted;
};
inline const std::vector<Check> &checks() {
    static const std::vector<Check> all = {
        {"TIDAL doesn't answer: the audio",
         [](Rig &rig) {
             Saving s(rig);
             s.songs({"1"});
             s.never(Saving::audio("1"));
             const double before = now();
             s.save({.keys = {"1"}});
             return linesWith(workerLines(), "log E") + "after " + num::fixed(now() - before, 0) + " s";
         },
         "log E download failed: Ada - Song 1\nafter 300 s"},
        {"an old part is gone before ffmpeg starts",
         [](Rig &rig) {
             Saving s(rig);
             s.songs({"1"});
             static std::string found;
             put(inRoot("picked/Ada [2021] Lamps/.01 - Song 1.part.flac"), "old");
             ffmpeg().whileRunning = [] { found = contentOf(inRoot("picked/Ada [2021] Lamps/.01 - Song 1.part.flac")); };
             s.save({.keys = {"1"}});
             return found;
         },
         "(nothing)"},
    };
    return all;
}

/// What names with accents become: the files on the disk, the tags for ffmpeg,
/// and the rows, which have the paths that foobar2000 is given.
inline std::string accents(Rig &rig) {
    Saving s(rig);
    s.record({.title = "\u00e9t\u00e9", .artist = "Bj\u00f6rk"});
    s.song({.id = "1", .title = "Caf\u00e9", .artist = "Bj\u00f6rk"});
    s.song({.id = "2", .title = "Na\u00efve", .artist = "Bj\u00f6rk", .number = 2});
    const auto swap = [](const std::string &id) { return Swap{1, {{id, {"tidal://track/" + id}}}}; };
    s.list("Mine", {"tidal://track/1", "tidal://track/2"});
    s.save({.keys = {"1"}, .into = Into::Intake, .swap = swap("1")});
    std::string out;
    const std::string ran = linesWith(workerLines(), "runs ");
    for (const std::string_view argument : text::split(ran, " | ")) {
        for (const char *tag : {"title=", "artist=", "album=", "album_artist="}) {
            if (argument.starts_with(tag)) out += std::string(argument) + "\n";
        }
    }
    s.rig.restart();
    ffmpeg().installed.clear();
    s.save({.keys = {"2"}, .into = Into::Intake, .swap = swap("2")});
    for (const std::string &file : everythingIn(inRoot("intake"))) out += file + "\n";
    for (const std::string &row : local().lists[0].rows) out += row + "\n";
    return shown(out);
}
/// The accented letters of names and tags as the platform writes them, composed
/// or not. The paths that foobar2000 is given are always as TIDAL has them.
inline std::string wantedAccents(const std::string &e, const std::string &i, const std::string &o) {
    const std::string folder = "ROOT/intake/Bj" + o + "rk [2021] " + e + "t" + e + "/";
    const std::string row = "file://ROOT/intake/Bj\u00f6rk [2021] \u00e9t\u00e9/";
    return "album=" + e + "t" + e + "\nalbum_artist=Bj" + o + "rk\nartist=Bj" + o + "rk\ntitle=Caf" + e + "\n" +
           folder + "01 - Caf" + e + ".flac: remuxed <1/a.flac>\n" + folder + "02 - Na" + i + "ve.flac: <2/a.flac>\n" +
           folder + "cover.jpg: <images/c0/70/1280x1280.jpg>\n" + row + "01 - Caf\u00e9.flac\n" + row + "02 - Na\u00efve.flac\n";
}

// MARK: The scenarios

inline std::string tidalPath(const std::string &id) { return "tidal://track/" + id; }

inline const std::vector<Scenario> &nameScenarios() {
    static const std::vector<Scenario> all = {
        {"an album into a folder",
         [](Saving &s) {
             s.songs({"1", "2"});
             s.save({.keys = {"1", "2"}});
         }},
        {"every tag",
         [](Saving &s) {
             s.song({.id = "1", .title = "First Light", .artist = "Béla", .number = 3, .disc = 2,
                     .more = R"(,"version":"Long Mix","isrc":"QZAB12400001","bpm":123.5,"copyright":"(P) Invented")"});
             s.save({.keys = {"1"}});
         }},
        {"tags that are missing",
         [](Saving &s) {
             s.record({.id = "70", .date = ""});
             s.song({.id = "1", .artist = "", .number = 0, .disc = 0, .more = R"(,"releaseDate":"2019-07-08")"});
             s.save({.keys = {"1"}});
             s.song({.id = "2", .title = "", .number = 5, .disc = 0});
             s.save({.keys = {"2"}});
         }},
        {"names that no disk takes",
         [](Saving &s) {
             s.record({.title = "A/B: C?", .artist = "../Up"});
             s.song({.id = "1", .title = "..", .artist = "x\\y"});
             s.song({.id = "2", .title = "What? \"When\" <now>|*.", .artist = "a/b"});
             s.save({.keys = {"1", "2"}});
             s.say("flat");
             s.save({.keys = {"1", "2"}, .into = Into::Flat});
         }},
        {"straight into the folder",
         [](Saving &s) {
             s.songs({"1", "2"});
             s.song({.id = "3", .title = "Song", .artist = "", .album = "71"});
             s.record({.id = "71", .title = "Other", .artist = "Various Artists"});
             s.save({.keys = {"2", "1", "3"}, .into = Into::Flat});
         }},
        {"a compilation into a folder",
         [](Saving &s) {
             s.record({.artist = "Various Artists"});
             s.songs({"1"});
             s.save({.keys = {"1"}});
         }},
        {"the library, an artist with a folder in a collection",
         [](Saving &s) {
             (void)disk().files->makeFolder(inRoot("library/[Ambient]"), true);
             (void)disk().files->makeFolder(inRoot("library/[Rock]/ADA"), true);
             (void)disk().files->makeFolder(inRoot("library/Other/Ada"), true);
             s.songs({"1", "2"});
             s.save({.keys = {"1", "2"}, .into = Into::Library});
         }},
        {"the library, a remembered collection",
         [](Saving &s) {
             TidalConfig::setGenreMapJSON(R"({"ada":"[Techno]","bob":"plain","eve":"[../../Up]","num":7,"empty":"[]"})");
             s.songs({"1"});
             s.save({.keys = {"1"}, .into = Into::Library});
             s.record({.id = "71", .artist = "Bob"});
             s.record({.id = "72", .artist = "Eve"});
             s.record({.id = "73", .artist = "Num"});
             s.record({.id = "74", .artist = "Empty"});
             for (const char *album : {"71", "72", "73", "74"}) s.song({.id = album, .album = album});
             s.save({.keys = {"71", "72", "73", "74"}, .into = Into::Library});
         }},
        {"the library, a setting that is no map",
         [](Saving &s) {
             TidalConfig::setGenreMapJSON("[1,");
             s.songs({"1"});
             s.save({.keys = {"1"}, .into = Into::Library});
         }},
        {"the library asks once for an artist",
         [](Saving &s) {
             (void)disk().files->makeFolder(inRoot("library/[Techno]"), true);
             (void)disk().files->makeFolder(inRoot("library/[ambient]"), true);
             (void)disk().files->makeFolder(inRoot("library/[Releases]"), true);
             s.songs({"1", "2"});
             s.save({.keys = {"1", "2"}, .into = Into::Library});
             s.say("again, with a file gone");
             s.save({.keys = {"2"}, .into = Into::Library});
         }},
        {"the library, answers that are typed",
         [](Saving &s) {
             int number = 80;
             for (const char *typed : {"  Drum & Bass ", "[House]", "a/../b", "   ", "", "[]", "[[Deep]]"}) {
                 const std::string id = std::to_string(++number);
                 s.record({.id = id, .artist = "Artist " + id});
                 s.song({.id = id, .album = id});
                 user().answers.push_back({.value = typed});
                 s.save({.keys = {id}, .into = Into::Library});
             }
         }},
        {"the library, a compilation",
         [](Saving &s) {
             (void)disk().files->makeFolder(inRoot("library/[Ambient]/Various Artists"), true);
             s.record({.title = "Night \"Two\"", .artist = "VA"});
             s.songs({"1", "2"});
             s.save({.keys = {"1", "2"}, .into = Into::Library});
         }},
        {"the library, Skip",
         [](Saving &s) {
             s.songs({"1", "2"});
             user().answers = {{.button = Answered::Skip}, {.button = Answered::Save, .value = "Rock"}};
             s.save({.keys = {"1", "2"}, .into = Into::Library});
         }},
        {"the library, Cancel Remaining",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             user().answers = {{.button = Answered::CancelRemaining}};
             s.queue({.keys = {"1", "2"}, .into = Into::Library});
             s.queue({.keys = {"3"}});
             s.run();
             s.say("after it");
             s.save({.keys = {"3"}});
         }},
        {"the library, cancelled while it asks",
         [](Saving &s) {
             s.songs({"1", "2"});
             user().whileAsked = s.cancelling();
             user().answers = {{.value = "Rock"}};
             s.save({.keys = {"1", "2"}, .into = Into::Library});
         }},
        {"a pinned quality",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             s.save({.keys = {"1|HIGH", "2|LOSSLESS", "3|NONSENSE"}});
         }},
        {"albums with one name, and a pin that lands on the same file",
         [](Saving &s) {
             s.record({.id = "71"});
             s.song({.id = "1"});
             s.song({.id = "2", .album = "71"});
             s.save({.keys = {"1", "2", "1|LOSSLESS"}});
         }},
    };
    return all;
}

inline const std::vector<Scenario> &fileScenarios() {
    static const std::vector<Scenario> all = {
        {"a file that exists",
         [](Saving &s) {
             s.songs({"1", "2"});
             put(inRoot("picked/Ada [2021] Lamps/01 - Song 1.flac"), "the user's");
             s.save({.keys = {"1", "2"}});
         }},
        {"a folder in place of the file",
         [](Saving &s) {
             s.songs({"1"});
             (void)disk().files->makeFolder(inRoot("picked/Ada [2021] Lamps/01 - Song 1.flac"), true);
             s.save({.keys = {"1"}});
         }},
        {"a part that an earlier run left",
         [](Saving &s) {
             s.songs({"1", "2"});
             put(inRoot("picked/Ada [2021] Lamps/.01 - Song 1.part.flac"), "old");
             s.save({.keys = {"1"}});
             s.say("without ffmpeg");
             s.rig.restart();
             ffmpeg().installed.clear();
             put(inRoot("picked/Ada [2021] Lamps/.02 - Song 2.part.flac"), "old");
             s.save({.keys = {"2"}});
         }},
        {"a file that appears meanwhile",
         [](Saving &s) {
             s.songs({"1", "2"});
             ffmpeg().whileRunning = [] { put(inRoot("picked/Ada [2021] Lamps/01 - Song 1.flac"), "the user's"); };
             s.save({.keys = {"1", "2"}});
         }},
        {"AAC, with ffmpeg",
         [](Saving &s) {
             s.song({.id = "1", .sound = Sound::Aac, .more = R"(,"isrc":"QZAB12400001")"});
             s.save({.keys = {"1"}});
             s.say("again");
             s.save({.keys = {"1"}});
         }},
        {"segments, with ffmpeg",
         [](Saving &s) {
             s.song({.id = "1", .sound = Sound::Dash});
             s.save({.keys = {"1"}});
         }},
        {"no ffmpeg",
         [](Saving &s) {
             ffmpeg().installed.clear();
             s.songs({"1"});
             s.song({.id = "2", .title = "Two", .number = 2, .sound = Sound::Aac});
             s.song({.id = "3", .title = "Three", .number = 3, .sound = Sound::Dash});
             s.save({.keys = {"1", "2", "3"}});
             s.say("again");
             s.save({.keys = {"1", "2", "3"}});
         }},
        {"ffmpeg in another place, looked for once",
         [](Saving &s) {
             s.songs({"1", "2"});
             ffmpeg().installed = {"/usr/bin/ffmpeg", "/usr/local/bin/ffmpeg"};
             s.save({.keys = {"1"}});
             ffmpeg().installed = {"/opt/homebrew/bin/ffmpeg"};
             s.save({.keys = {"2"}});
         }},
        {"ffmpeg fails",
         [](Saving &s) {
             ffmpeg().exitCode = 187;
             ffmpeg().errors = "Invalid data\nsecond line";
             s.songs({"1"});
             s.song({.id = "2", .title = "Two", .number = 2, .sound = Sound::Aac});
             s.song({.id = "3", .title = "Three", .number = 3, .sound = Sound::Dash});
             s.save({.keys = {"1", "2", "3"}});
         }},
        {"ffmpeg fails, and says much",
         [](Saving &s) {
             ffmpeg().exitCode = 1;
             for (int i = 0; i < 80; ++i) ffmpeg().errors += "příliš " + std::to_string(i) + " ";
             s.songs({"1"});
             s.save({.keys = {"1"}});
         }},
        {"ffmpeg fails, and the raw file exists",
         [](Saving &s) {
             ffmpeg().exitCode = 1;
             put(inRoot("picked/Ada [2021] Lamps/01 - First Light.m4a"), "the user's");
             s.song({.id = "1", .sound = Sound::Dash});
             s.save({.keys = {"1"}});
         }},
        {"ffmpeg doesn't start",
         [](Saving &s) {
             ffmpeg().failsToStart = true;
             s.songs({"1"});
             s.save({.keys = {"1"}});
         }},
        {"no temporary folder",
         [](Saving &s) {
             (void)disk().files->removeTree(disk().temporary);
             s.songs({"1"});
             s.save({.keys = {"1"}});
         }},
        {"the album's folder can't be made",
         [](Saving &s) {
             put(inRoot("picked/Ada [2021] Lamps"), "a file");
             s.songs({"1"});
             s.save({.keys = {"1"}});
         }},
        {"the album's folder can't be written",
         [](Saving &s) {
             ffmpeg().installed.clear();
             const std::string folder = inRoot("picked/Ada [2021] Lamps");
             (void)disk().files->makeFolder(folder, true);
             s.rig.setWritable(folder, false);
             s.songs({"1"});
             s.save({.keys = {"1"}});
             s.rig.setWritable(folder, true);
         }},
        {"covers",
         [](Saving &s) {
             s.songs({"1"});
             s.instead(Saving::cover("1280"), {.status = 404});
             s.save({.keys = {"1"}});
             s.say("neither");
             s.record({.id = "71", .title = "Other"});
             s.song({.id = "2", .album = "71"});
             s.instead(Saving::cover("1280", "71"), {.networkError = "lost"});
             s.instead(Saving::cover("640", "71"), {.body = ""});
             s.save({.keys = {"2"}});
             s.say("one that is there");
             put(inRoot("picked/Ada [2021] Third/cover.jpg"), "the user's");
             s.record({.id = "72", .title = "Third"});
             s.song({.id = "3", .album = "72"});
             s.save({.keys = {"3"}});
         }},
        {"no cover in the track",
         [](Saving &s) {
             s.songs({"1"});
             s.instead("/v1/tracks/1", {.body = R"({"id":1,"title":"T","artist":{"name":"Ada"},"album":{"id":70,"title":"A"}})"});
             s.save({.keys = {"1"}});
         }},
    };
    return all;
}

inline const std::vector<Scenario> &failureScenarios() {
    static const std::vector<Scenario> all = {
        {"tracks that TIDAL doesn't give",
         [](Saving &s) {
             s.songs({"1", "3", "4"});
             s.song({.id = "2", .sound = Sound::None});
             s.instead(Saving::audio("3"), {.status = 403});
             s.instead(Saving::audio("4"), {.networkError = "lost"});
             s.save({.keys = {"9", "2", "3", "4", "1"}});
         }},
        {"an empty download",
         [](Saving &s) {
             s.songs({"1"});
             s.instead(Saving::audio("1"), {.body = ""});
             s.save({.keys = {"1"}});
         }},
        {"segments that fail",
         [](Saving &s) {
             s.song({.id = "1", .sound = Sound::Dash});
             s.instead(cdnUrl("1", "1.mp4"), {.status = 403});
             s.save({.keys = {"1"}});
         }},
        {"an album that isn't found, asked for once",
         [](Saving &s) {
             shop().records.clear();
             s.songs({"1", "2"});
             s.save({.keys = {"1", "2"}});
             s.say("the next batch asks again");
             s.record({});
             s.save({.keys = {"1"}});
         }},
        {"an album without an artist, a track without an album",
         [](Saving &s) {
             s.record({.artist = ""});
             s.songs({"1"});
             s.song({.id = "2", .album = ""});
             s.save({.keys = {"1", "2"}});
         }},
        {"an album without a title",
         [](Saving &s) {
             s.instead("/v1/albums/70", {.body = R"({"id":70,"title":"","artist":{"name":"Ada"}})"});
             s.songs({"1"});
             s.save({.keys = {"1"}});
         }},
        {"an answer that is no track",
         [](Saving &s) {
             s.instead("/v1/tracks/1", {.body = "{}"});
             s.save({.keys = {"1"}});
         }},
        {"TIDAL doesn't answer: the track",
         [](Saving &s) {
             s.never("/v1/tracks/1");
             const double before = now();
             s.save({.keys = {"1"}});
             note("after " + num::fixed(now() - before, 0) + " s");
         }},
        {"TIDAL doesn't answer: the album",
         [](Saving &s) {
             s.songs({"1", "2"});
             s.never("/v1/albums/70");
             const double before = now();
             s.save({.keys = {"1", "2"}});
             note("after " + num::fixed(now() - before, 0) + " s");
         }},
        {"TIDAL doesn't answer: the stream",
         [](Saving &s) {
             s.songs({"1"});
             s.never(Saving::stream("1"));
             const double before = now();
             s.save({.keys = {"1"}});
             note("after " + num::fixed(now() - before, 0) + " s");
         }},
        {"downloads are off",
         [](Saving &s) {
             s.turnDownloads(false);
             s.save({.keys = {"1", "2"}});
             s.save({.keys = {"1"}, .into = Into::Library});
         }},
        {"no library folder",
         [](Saving &s) {
             TidalConfig::setLibraryRoot("");
             s.save({.keys = {"1"}, .into = Into::Library});
         }},
        {"folders that aren't there",
         [](Saving &s) {
             TidalConfig::setLibraryRoot(inRoot("gone"));
             s.save({.keys = {"1"}, .into = Into::Library});
             put(inRoot("file"), "a file");
             s.save({.keys = {"1", "2"}, .folder = inRoot("file")});
             s.save({.keys = {"1"}, .into = Into::Intake, .folder = inRoot("gone too")});
         }},
        {"nothing to save",
         [](Saving &s) {
             s.save({});
             s.save({.into = Into::Library});
             s.save({.keys = {"1"}, .folder = ""});
             s.save({.keys = {"1"}, .into = Into::Intake, .folder = ""});
         }},
    };
    return all;
}

/// Stops in the middle of the first of two tracks, with a batch behind them.
inline void stopped(Saving &s) {
    s.queue({.keys = {"1", "2"}});
    s.queue({.keys = {"3"}});
    s.run();
    s.say("later");
    shop().instead.clear();
    ffmpeg() = Ffmpeg();
    s.save({.keys = {"1"}});
}

inline const std::vector<Scenario> &stopScenarios() {
    static const std::vector<Scenario> all = {
        {"cancelled before it starts",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             s.queue({.keys = {"1", "2"}});
             s.queue({.keys = {"3"}});
             s.cancelling()();
             s.queue({.keys = {"3"}});
             s.run();
         }},
        {"cancelled while it asks for the track",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             shop().whenAsked["/v1/tracks/1"] = s.cancelling();
             stopped(s);
         }},
        {"cancelled while a track that isn't found is asked for",
         [](Saving &s) {
             s.songs({"2", "3"});
             shop().whenAsked["/v1/tracks/1"] = s.cancelling();
             stopped(s);
         }},
        {"cancelled while it asks for the album",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             s.during("/v1/albums/70", s.cancelling());
             stopped(s);
         }},
        {"cancelled while it asks for the stream",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             shop().whenAsked[Saving::stream("1")] = s.cancelling();
             s.never(Saving::audio("1"));
             stopped(s);
         }},
        {"cancelled while the stream is refused",
         [](Saving &s) {
             s.songs({"2", "3"});
             s.song({.id = "1", .sound = Sound::None});
             shop().whenAsked[Saving::stream("1")] = s.cancelling();
             stopped(s);
         }},
        {"cancelled while it downloads",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             s.during(Saving::audio("1"), s.cancelling());
             stopped(s);
         }},
        {"cancelled while segments come",
         [](Saving &s) {
             s.songs({"2", "3"});
             s.song({.id = "1", .sound = Sound::Dash});
             s.during(cdnUrl("1", "1.mp4"), s.cancelling());
             stopped(s);
         }},
        {"cancelled while ffmpeg runs",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             ffmpeg().hangs = true;
             ffmpeg().whileRunning = s.cancelling();
             stopped(s);
         }},
        {"cancelled while ffmpeg runs, which doesn't care",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             ffmpeg().hangs = ffmpeg().ignoresStop = true;
             ffmpeg().whileRunning = s.cancelling();
             stopped(s);
         }},
        {"cancelled while the cover comes",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             s.during(Saving::cover("1280"), s.cancelling());
             stopped(s);
         }},
        {"cancelled while tags are written",
         [](Saving &s) {
             s.songs({"2", "3"});
             s.song({.id = "1", .sound = Sound::Aac});
             tagWriter().takes = 3;
             tagWriter().meanwhile = s.cancelling();
             s.list("Mine", {tidalPath("1")});
             s.save({.keys = {"1", "2"}, .into = Into::Intake, .swap = Swap{1, {{"1", {tidalPath("1")}}}}});
         }},
        {"quit while it downloads",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             s.during(Saving::audio("1"), s.quitting());
             stopped(s);
         }},
        {"quit while ffmpeg runs",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             ffmpeg().hangs = true;
             ffmpeg().whileRunning = s.quitting();
             stopped(s);
         }},
        {"quit while tags are written",
         [](Saving &s) {
             s.song({.id = "1", .sound = Sound::Aac});
             tagWriter().way = TagWriter::Never;
             tagWriter().meanwhile = s.quitting();
             s.list("Mine", {tidalPath("1")});
             s.save({.keys = {"1"}, .into = Into::Intake, .swap = Swap{1, {{"1", {tidalPath("1")}}}}});
         }},
        {"quit while it asks",
         [](Saving &s) {
             s.songs({"1", "2"});
             user().whileAsked = s.quitting();
             user().answers = {{.value = "Rock"}};
             s.save({.keys = {"1", "2"}, .into = Into::Library});
         }},
        {"nobody listens",
         [](Saving &s) {
             s.songs({"1"});
             s.rig.stopListening();
             s.save({.keys = {"1"}});
         }},
        {"batches one after another",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             s.queue({.keys = {"1"}});
             s.queue({.keys = {"2"}, .into = Into::Flat});
             s.queue({.keys = {"3", "1"}, .into = Into::Intake});
             s.run();
         }},
    };
    return all;
}

inline const std::vector<Scenario> &playlistScenarios() {
    static const std::vector<Scenario> all = {
        {"rows change to the files",
         [](Saving &s) {
             s.songs({"1", "2"});
             s.list("Mine", {"/music/a.flac", tidalPath("1"), tidalPath("2"), tidalPath("1") + "?q=HIGH", tidalPath("1")});
             s.save({.keys = {"1", "2"}, .into = Into::Intake, .swap = Swap{1, {{"1", {tidalPath("1")}}, {"2", {tidalPath("2")}}}}});
         }},
        {"rows of two spellings, and of a file that is there",
         [](Saving &s) {
             s.songs({"1"});
             const std::string web = "https://tidal.com/browse/track/1";
             s.list("Mine", {web, tidalPath("1"), tidalPath("1")});
             put(inRoot("intake/Ada [2021] Lamps/01 - Song 1.flac"), "the user's");
             file_info_impl known;
             known.set_length(1);
             world().stored["file://" + inRoot("intake/Ada [2021] Lamps/01 - Song 1.flac")] = known;
             s.save({.keys = {"1"}, .into = Into::Intake, .swap = Swap{1, {{"1", {tidalPath("1"), web}}}}});
         }},
        {"rows of a playlist that has changed",
         [](Saving &s) {
             s.songs({"1", "2"});
             s.list("Mine", {tidalPath("1"), tidalPath("2")});
             ffmpeg().whileRunning = [] { local().lists[0].rows = {"/music/new.flac", tidalPath("2")}; };
             s.save({.keys = {"1", "2"}, .into = Into::Intake, .swap = Swap{1, {{"1", {tidalPath("1")}}, {"2", {tidalPath("2")}}}}});
         }},
        {"rows of a playlist that is gone",
         [](Saving &s) {
             s.songs({"1"});
             s.list("Mine", {tidalPath("1")});
             ffmpeg().whileRunning = [] { local().lists.clear(); };
             s.save({.keys = {"1"}, .into = Into::Intake, .swap = Swap{1, {{"1", {tidalPath("1")}}}}});
         }},
        {"rows that a lock keeps",
         [](Saving &s) {
             s.songs({"1"});
             s.list("Mine", {tidalPath("1")});
             const service_ptr_t<service_impl_t<syncing::ForeignLock>> lock = new service_impl_t<syncing::ForeignLock>();
             lock->mask = playlist_lock::filter_replace;
             local().lists[0].lock = lock;
             s.save({.keys = {"1"}, .into = Into::Intake, .swap = Swap{1, {{"1", {tidalPath("1")}}}}});
         }},
        {"rows, but no address for the file",
         [](Saving &s) {
             s.songs({"1"});
             s.song({.id = "2", .title = "Two", .number = 2, .sound = Sound::Aac});
             s.list("Mine", {tidalPath("1"), tidalPath("2")});
             world().hasNoPaths = true;
             s.save({.keys = {"1", "2"}, .into = Into::Intake, .swap = Swap{1, {{"1", {tidalPath("1")}}, {"2", {tidalPath("2")}}}}});
         }},
        {"rows in an old foobar2000",
         [](Saving &s) {
             s.songs({"1"});
             s.list("Mine", {tidalPath("1")});
             local().hasGuids = false;
             s.save({.keys = {"1"}, .into = Into::Intake, .swap = Swap{1, {{"1", {tidalPath("1")}}}}});
         }},
        {"rows of tracks that fail stay",
         [](Saving &s) {
             s.list("Mine", {tidalPath("1"), tidalPath("3")});
             s.songs({"3"});
             s.save({.keys = {"1", "3"}, .into = Into::Intake, .swap = Swap{1, {{"1", {tidalPath("1")}}}}});
         }},
        {"tags of an AAC file, before its row changes",
         [](Saving &s) {
             s.song({.id = "1", .sound = Sound::Aac, .more = R"(,"isrc":"QZAB12400001")"});
             s.list("Mine", {tidalPath("1")});
             tagWriter().takes = 2;
             s.save({.keys = {"1"}, .into = Into::Intake, .swap = Swap{1, {{"1", {tidalPath("1")}}}}});
         }},
        {"tags that are there already",
         [](Saving &s) {
             s.song({.id = "1", .sound = Sound::Aac});
             s.save({.keys = {"1"}});
             s.save({.keys = {"1"}});
         }},
        {"tags that can't be written",
         [](Saving &s) {
             s.song({.id = "1", .sound = Sound::Aac});
             for (const auto way : {TagWriter::Refuses, TagWriter::Throws, TagWriter::Never}) {
                 tagWriter().way = way;
                 const double before = now();
                 s.save({.keys = {"1"}});
                 note("after " + num::fixed(now() - before, 0) + " s");
             }
         }},
    };
    return all;
}

inline const std::vector<Scenario> &menuScenarios() {
    static const std::vector<Scenario> all = {
        {"menu: what it shows",
         [](Saving &s) {
             s.menuOver({});
             s.menuOver({"/music/a.flac", "tidal://album/7"});
             s.menuOver({"/music/a.flac", tidalPath("1")});
             s.menuOver({tidalPath("1"), tidalPath("1"), "https://tidal.com/browse/track/1"});
             s.menuOver({tidalPath("1"), tidalPath("2"), tidalPath("1") + "?q=HIGH"});
             TidalConfig::setLibraryRoot("");
             s.menuOver({tidalPath("1")});
             TidalConfig::setIncomeFolder("");
             s.menuOver({tidalPath("1"), tidalPath("2")});
             s.turnDownloads(false);
             s.menuOver({tidalPath("1")});
         }},
        {"menu: names, ids and descriptions",
         [](Saving &s) {
             for (unsigned i = 0; i < s.rig.menu().get_num_items(); ++i) {
                 pfc::string8 name, description;
                 s.rig.menu().get_item_name(i, name);
                 const bool isDescribed = s.rig.menu().get_item_description(i, description);
                 note(std::string(pfc::print_guid(s.rig.menu().get_item_guid(i)).c_str()) + " " + name.c_str() + " | " + (isDescribed ? description.c_str() : "-"));
             }
             note(s.rig.menu().get_parent() == contextmenu_groups::root ? "at the root" : "elsewhere");
         }},
        {"menu: into the library",
         [](Saving &s) {
             s.songs({"1", "2"});
             s.choose(0, {"/music/a.flac"});
             s.choose(0, {tidalPath("2"), "/music/a.flac", tidalPath("1"), tidalPath("2")});
         }},
        {"menu: into a folder",
         [](Saving &s) {
             s.songs({"1", "2"});
             user().picks = {.folder = inRoot("picked")};
             s.choose(1, {tidalPath("1")});
             s.choose(1, {tidalPath("1"), tidalPath("2")});
             user().picks = {.clicks = 1, .folder = inRoot("intake")};
             s.choose(1, {tidalPath("1"), tidalPath("2")});
             user().picks = {.clicks = 2};
             s.choose(1, {tidalPath("1")});
             user().picks = {.clicks = 1};
             s.choose(1, {tidalPath("1")});
             note("then " + std::string(TidalConfig::isSaveFlat() ? "flat" : "not flat") + ", " + TidalConfig::getLastSaveFolder());
             s.turnDownloads(true);
             TidalConfig::setLastSaveFolder("");
             TidalConfig::setLibraryRoot("");
             user().picks = {};
             s.choose(1, {tidalPath("1")});
         }},
        {"menu: into the intake folder",
         [](Saving &s) {
             s.songs({"1", "2", "3"});
             const std::string web = "https://tidal.com/browse/track/1";
             s.list("Mine", {tidalPath("1"), tidalPath("3"), tidalPath("2"), web, tidalPath("1") + "?q=LOSSLESS", tidalPath("1")});
             s.choose(2, {tidalPath("1"), web, tidalPath("2"), tidalPath("9")});
             TidalConfig::setIncomeFolder("");
             s.choose(2, {tidalPath("3")});
         }},
        {"menu: into the intake folder, no rows to change",
         [](Saving &s) {
             s.songs({"1", "2"});
             s.choose(2, {tidalPath("1")});
             s.list("Mine", {"/music/a.flac"});
             s.choose(2, {tidalPath("2")});
             local().lists[0].rows = {tidalPath("1")};
             local().hasGuids = false;
             s.choose(2, {tidalPath("1")});
         }},
    };
    return all;
}

inline std::vector<Scenario> scenarios() {
    std::vector<Scenario> all;
    for (const auto *part : {&nameScenarios(), &fileScenarios(), &failureScenarios(), &stopScenarios(), &playlistScenarios(), &menuScenarios()}) {
        all.insert(all.end(), part->begin(), part->end());
    }
    return all;
}

}
JL_COMPONENT_END
