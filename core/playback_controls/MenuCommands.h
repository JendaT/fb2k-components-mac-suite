#pragma once
#include "playback_controls/Arrangement.h"
#include "playback_controls/Bundle.h"

JL_COMPONENT_BEGIN(playback_controls)

// An entry of foobar2000's main menu or of the context menu of tracks.
struct CommandRef {
    bool context = false;
    Uuid command, sub;                                         // sub: of a command that makes its entries as it goes, else zeros
    bool selection = false;                                    // of the context menu: for the selected tracks, not the playing one
    auto operator<=>(const CommandRef&) const = default;
};
std::optional<CommandRef> refOf(const Item& item);             // nothing if the item names no command

struct CommandEntry {
    CommandRef ref;
    std::string path, name, description;                       // "Playback/Order/Default" and its last part, which may have a slash
};
Item itemFor(const CommandEntry& entry);                       // a button that runs it
// Those that have every word of the text in their path, by index. First those that have them all in the name.
std::vector<std::size_t> searchCommands(const std::vector<CommandEntry>& all, std::string_view text);

struct CommandState {
    bool available = false, enabled = false;
    std::optional<bool> checked;                               // nothing: not known, or it never is
};

// foobar2000's menus. Main thread. Nothing throws: what fails is on the console.
struct MenuCommands {
    virtual ~MenuCommands() = default;
    virtual std::vector<CommandEntry> list() = 0;              // reads both menus as a whole, so only for a picker
    // These ask the owner of the one command.
    virtual bool available(const CommandRef& ref) = 0;         // without its tracks, so a sub command counts as there
    virtual CommandState state(const CommandRef& ref) = 0;     // collects its tracks
    virtual bool run(const CommandRef& ref) = 0;               // false: it wasn't there
    virtual std::size_t tracks(const CommandRef& ref, std::size_t atMost) = 0;   // that a context command would get
    // Tells CommandBoard::changed() when the state of one of these may be another. In place of those before.
    virtual void watch(const std::vector<CommandRef>& refs) = 0;
};

struct CommandListener {
    virtual void commandsChanged() = 0;                        // read the states again
protected:
    ~CommandListener() = default;
};

// The menu commands that panels show as buttons. Main thread.
class CommandBoard {
public:
    // Above it a context command isn't asked for its state: it would look at each track.
    static constexpr std::size_t kMostTracks = 500;
    static constexpr Millis kWait{250};                        // selecting may report each track

    CommandBoard(std::shared_ptr<Executor> executor, MenuCommands& menus, std::function<bool()> closing);

    std::vector<CommandEntry> list();                          // for a picker
    CommandState state(const CommandRef& ref);
    void run(const CommandRef& ref);                           // one turn later, if it is enabled. Then all are told
    void follow(CommandListener& panel, std::vector<CommandRef> refs);   // in place of its refs before
    void leave(CommandListener& panel) { follow(panel, {}); }
    void quit();                                               // from then on nothing is there

    void changed() { changes_.report(); }                      // from the menus

private:
    void tell();
    void watch();
    MenuCommands& menus_;
    std::shared_ptr<Executor> executor_;
    std::function<bool()> closing_;
    std::vector<std::pair<CommandListener*, std::vector<CommandRef>>> panels_;
    std::vector<CommandRef> watched_;
    bool quit_ = false;
    Bundle changes_;
    LifeToken life_;
};

JL_COMPONENT_END
