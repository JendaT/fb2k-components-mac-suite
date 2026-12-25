#pragma once
#include "common/DragEntities.h"
JL_COMPONENT_BEGIN(simplaylist)

// What a drop on a playlist brings, worked out from what its data offers.
struct DropPlan {
    enum class Kind {
        // Taken, with nothing to do: a payload with no capture and no paths, files or web URLs offered with none there,
        // or a text that isn't a URL of a supported scheme or has none that reads.
        Nothing,
        Capture,        // a drag from a view of this process: what its start captured, moved, or copied with the copy key
        Paths,          // a payload with no capture, another process's or one whose capture failed: its paths, copied
        OrderedUrls,    // in the order they came
        Urls,           // files, web URLs or the URLs of a text: the import sorts them
        Locations,      // foobar2000 locations with their subsongs, in order
        Refused,        // not taken, with notes to print: what there was couldn't be read
    };
    Kind kind = Kind::Nothing;
    bool move = false;                                  // Capture
    std::vector<std::string> paths;                     // Paths, Locations
    std::vector<std::uint32_t> subsongs;                // Locations, index-aligned
    std::vector<std::string> urls;                      // OrderedUrls, Urls: as the reader's url() gave them, files and web URLs as they came
    // Console lines, to print before acting. A URL's has its scheme only: the rest may hold a signature.
    std::vector<std::string> notes;
    std::vector<std::string> debugNotes;                // to print only with debug rendering on, after the notes
};

// The drop's data, read by the system's side. Asked in the order below, each at most once and only when nothing before
// it was taken, because an answer may run the drag source's code. Nothing: not offered.
struct DropReader {
    virtual ~DropReader() = default;
    struct Payload {                                    // a playlist view's own
        enum class State { Read, Unreadable, WrongShape };
        State state = State::Read;
        std::string error;                              // Unreadable: the system's words
        std::vector<std::string> paths;
    };
    struct Locations { std::vector<std::string> paths; std::vector<std::uint32_t> subsongs; };

    virtual std::optional<drag::OrderedDrop> entities() = 0;
    virtual std::optional<Payload> payload() = 0;
    virtual std::optional<std::vector<std::string>> tidalRows() = 0;   // as URLs, in the browser's order
    virtual std::optional<Locations> locations() = 0;   // foobar2000's own; none in it: of the wrong shape
    virtual std::optional<std::vector<std::string>> files() = 0;       // as URLs
    virtual std::optional<std::vector<std::string>> webUrls() = 0;
    virtual std::optional<std::string> text() = 0;

    // An address of an entity list that isn't all local, of TIDAL's rows or of a text, as the import takes it; nothing
    // if it doesn't read. Asked once for each, in order: its answers are the plan's urls. This one keeps a location on
    // this computer as foobar2000 wrote it, whatever the form of its path. It doesn't read hosts in some scripts (Arabic,
    // Hebrew, Thai, Indic, emoji), so a system that has a reader of its own answers with that.
    virtual std::optional<std::string> url(const std::string& address);
};

// captured: the drag's source view is in this process and captured what it drags, which goes before everything else.
// Nothing: none of it is offered and there's nothing to print, so the view doesn't take the drop.
std::optional<DropPlan> planDrop(DropReader& reader, bool captured, bool copyKeyHeld);

// Whether a text drop is a URL of a scheme a drop takes. Hover and drop ask the same.
bool isSupportedUrlText(std::string_view text);

JL_COMPONENT_END
