//
//  DragPlanTests.cpp
//  foo_simplaylist_mac
//

#include "TestHarness.h"
#include "simplaylist/DragPlan.h"

#include <stdexcept>

using namespace jl::simplaylist;

int main() {
    const std::vector<DragTrack> tracks{{"file:///a", {}, 0}, {"tidal://track/1", {}, 0}, {"mac-volume://X/c", {}, 3}, {"gone", {}, 0}};
    {
        g_context = "entities";
        const auto plain = dragEntities("SRC", "track", tracks, nullptr);
        CHECK_EQ(plain.size(), 4, "one a track");
        CHECK(plain[2].location == "mac-volume://X/c" && plain[2].subsong == 3 && plain[2].ordinal == 2 && plain[2].source == "SRC" &&
                  plain[2].kind == "track" && !plain[2].identifier && !plain[2].contents, "what it says");
        const std::vector<std::string> ids{"", "7", "", ""};
        const auto named = dragEntities("SRC", "mix", tracks, &ids);
        CHECK(!named[0].identifier && named[1].identifier == "7", "an id where there is one");
        const std::vector<std::string> few{"1"};
        CHECK(dragEntities("SRC", "track", tracks, &few).empty() && dragEntities("SRC", "track", {}, nullptr).empty(), "nothing");
    }
    {
        g_context = "files";
        const auto native = [](const std::string &path) -> std::optional<std::string> {
            if (path.starts_with("tidal")) return std::nullopt;
            return "/" + path.substr(path.rfind('/') + 1);
        };
        const auto offer = [](const std::string &path, const std::string &file) {
            if (file == "/gone") return DragOffer::leaveOut;
            return isMacVolumePath(path) ? DragOffer::promise : DragOffer::url;
        };
        std::vector<DragFile> files;
        planDragFiles(tracks, native, offer, files);
        CHECK(files.size() == 2, "a cloud track and a missing file aren't offered");
        CHECK(files[0].track == 0 && files[0].nativePath == "/a" && !files[0].promised, "a file as it is");
        CHECK(files[1].track == 2 && files[1].nativePath == "/c" && files[1].promised, "a promise, with its track's place");
        files.clear();
        planDragFiles(tracks, [](const std::string &) { return std::optional<std::string>("\xff"); }, offer, files);
        CHECK(files.empty(), "a path that isn't text");
        try {
            planDragFiles(tracks, [&](const std::string &path) {
                if (path.starts_with("mac")) throw std::runtime_error("no");
                return native(path);
            }, offer, files);
        } catch (const std::exception &) {
        }
        CHECK_EQ(files.size(), 1, "what was planned before a throw stays");
    }
    TEST_MAIN_END();
}
