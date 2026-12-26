#include "simplaylist/DropPlan.h"
#include "common/Text.h"
#include "common/Url.h"
#include <utility>
JL_COMPONENT_BEGIN(simplaylist)
namespace {
std::string schemeOf(std::string_view address) {
    const auto parts = url::splitLikeNSURL(address);
    return parts && !parts->scheme.empty() ? parts->scheme : "unknown";
}
std::vector<std::string> readable(DropReader& reader, const std::vector<std::string>& addresses) {
    std::vector<std::string> out;
    out.reserve(addresses.size());
    for (const std::string& one : addresses) {
        if (auto url = reader.url(one)) out.push_back(std::move(*url));
    }
    return out;
}
std::string tracks(const char* what, std::size_t count) { return std::string("[SimPlaylist] ") + what + " drop: " + std::to_string(count) + " tracks"; }
}

std::optional<std::string> DropReader::url(const std::string& address) {
    if (drag::isLocalLocation(address)) return address;
    return url::cleanLikeNSURL(address);
}

bool isSupportedUrlText(std::string_view text) {
    for (std::string_view scheme : {"http://", "https://", "tidal://", "soundcloud://", "mixcloud://"}) {
        if (text.starts_with(scheme)) return true;
    }
    return false;
}

std::optional<DropPlan> planDrop(DropReader& reader, bool captured, bool copyKeyHeld) {
    using Kind = DropPlan::Kind;
    DropPlan plan;
    if (captured) {
        plan.kind = Kind::Capture;
        plan.move = !copyKeyHeld;
        return plan;
    }
    const auto takeUrls = [&](Kind kind, std::vector<std::string> urls) {
        plan.kind = urls.empty() ? Kind::Nothing : kind;
        plan.urls = std::move(urls);
        return plan;
    };

    // Another component's drag, each track with its exact subsong. All on this computer: the locations as they are.
    if (auto entities = reader.entities()) {
        if (!entities->locations.empty()) {
            plan.notes.push_back(tracks("Entity list", entities->locations.size()) +
                                 (entities->rejected > 0 ? ", " + std::to_string(entities->rejected) + " left out" : std::string()));
            if (entities->allLocal) {
                plan.kind = Kind::Locations;
                plan.paths = std::move(entities->locations);
                plan.subsongs = std::move(entities->subsongs);
                return plan;
            }
            if (auto urls = readable(reader, entities->locations); !urls.empty()) return takeUrls(Kind::OrderedUrls, std::move(urls));
        } else if (entities->rejected > 0) {
            plan.notes.push_back("[SimPlaylist] Ignoring entity list drop with unexpected shape");
        }
    }

    // A playlist view's rows without a capture: only its paths mean something here.
    if (auto payload = reader.payload()) {
        switch (payload->state) {
            case DropReader::Payload::State::Read:
                plan.kind = payload->paths.empty() ? Kind::Nothing : Kind::Paths;
                plan.paths = std::move(payload->paths);
                plan.debugNotes.push_back("[SimPlaylist] DROP without snapshot: paths=" + std::to_string(plan.paths.size()));
                return plan;
            case DropReader::Payload::State::Unreadable:
                plan.notes.push_back("[SimPlaylist] Drag data unarchive failed: " + payload->error);
                break;
            case DropReader::Payload::State::WrongShape:
                plan.notes.push_back("[SimPlaylist] Ignoring drag data with unexpected shape");
                break;
        }
    }

    // The browser has ordered these: a sort by album artist and album would undo it.
    if (const auto rows = reader.tidalRows(); rows && !rows->empty()) {
        plan.notes.push_back(tracks("Tidal browser", rows->size()));
        if (auto urls = readable(reader, *rows); !urls.empty()) return takeUrls(Kind::OrderedUrls, std::move(urls));
    }

    // Before the files: these paths are in foobar2000's form already.
    if (auto locations = reader.locations()) {
        if (!locations->paths.empty()) {
            plan.notes.push_back(tracks("fb2k locations", locations->paths.size()));
            plan.kind = Kind::Locations;
            plan.paths = std::move(locations->paths);
            plan.subsongs = std::move(locations->subsongs);
            return plan;
        }
        plan.notes.push_back("[SimPlaylist] Ignoring fb2k locations drop with unexpected shape");
    }

    if (auto files = reader.files()) return takeUrls(Kind::Urls, std::move(*files));

    if (auto urls = reader.webUrls()) {
        if (!urls->empty()) plan.notes.push_back("[SimPlaylist] received URL drop, scheme: " + schemeOf(urls->front()));
        return takeUrls(Kind::Urls, std::move(*urls));
    }

    if (const auto text = reader.text()) {
        std::vector<std::string> urls;
        if (isSupportedUrlText(*text)) {
            for (std::string_view line : text::split(*text, "\n")) {
                line = text::trim(line);
                if (line.empty()) continue;
                if (auto url = reader.url(std::string(line))) urls.push_back(std::move(*url));
            }
        }
        if (!urls.empty()) plan.notes.push_back("[SimPlaylist] received string URL drop, scheme: " + schemeOf(urls.front()));
        return takeUrls(Kind::Urls, std::move(urls));
    }

    if (plan.notes.empty()) return std::nullopt;
    plan.kind = Kind::Refused;
    return plan;
}
JL_COMPONENT_END
