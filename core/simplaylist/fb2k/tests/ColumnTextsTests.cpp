//
//  ColumnTextsTests.cpp
//
//  A row's texts on foobar2000's SDK: which scripts are compiled when, and which rows the queue's entries name.
//

#include "FakePlaylists.h"
#include "common/tests/Check.h"
#include "simplaylist/fb2k/ColumnTexts.h"

using namespace jl;
using namespace jl::simplaylist;

namespace {

struct FakeScript : titleformat_object {
    const std::string pattern;
    explicit FakeScript(const char *p) : pattern(p) {}
    void run(titleformat_hook*, pfc::string_base&, titleformat_text_filter*) override { unasked(); }
};
struct FakeCompiler : titleformat_compiler {
    inline static int compiled = 0;
    bool compile(titleformat_object::ptr &out, const char *pattern) override {
        compiled++;
        out = new service_impl_t<FakeScript>(pattern);
        return true;
    }
};

columns::ColumnPtr column(const char *pattern, const char *id = "") {
    auto made = std::make_shared<columns::Column>("n", pattern, 50, columns::Alignment::Left);
    made->setId(id);
    return made;
}

struct Rig {
    std::optional<size_t> shown = 0;
    PlaylistRole role = PlaylistRole::None;
    int asked = 0;
    ColumnTexts texts{[this] { return shown; }, [this](size_t) { return asked++, role; }};

    Rig() {
        hostWithPlaylist(5);
        static const bool added = [] {
            host().services.emplace_back(titleformat_compiler::class_guid, new service_impl_t<FakeCompiler>());
            return true;
        }();
        (void)added;
        FakeCompiler::compiled = 0;
        FakePlaylists::queue.emplace();
        FakePlaylists::formatted = [](size_t, size_t item, const titleformat_object *script) {
            const std::string &pattern = static_cast<const FakeScript *>(script)->pattern;
            if (pattern == "bad") return std::string("\xFF\xFE");
            if (pattern == "none") return std::string("?");
            if (pattern == "sign") return std::string("\xA9 2004 Label");
            if (pattern == "mark") return std::string("\xEF\xBB\xBFLabel");
            return pattern + std::to_string(item);
        };
    }
    std::string list(int64_t row, int64_t style = 0) { return joined(texts.list(0, row, style)); }
    std::string rows(int64_t row) { return joined(texts.rows(0, row, 0)); }
    static std::string joined(const std::optional<ColumnTexts::Texts> &texts) {
        if (!texts) return "nothing";
        std::string out;
        for (const std::string &text : *texts) out += (out.empty() ? "" : "|") + (text.empty() ? "-" : text);
        return out;
    }
    std::string places() {
        const std::unordered_map<size_t, size_t> found = texts.queuePositions();
        std::string out;
        for (size_t row = 0; row < 8; row++) if (found.count(row)) out += std::to_string(row) + ":" + std::to_string(found.at(row)) + " ";
        return out;
    }
};

t_playback_queue_item queued(size_t row, size_t playlist = 0) {
    t_playback_queue_item item;
    item.m_handle = FakePlaylists::lists[0].items[row];
    item.m_playlist = playlist;
    item.m_item = row;
    return item;
}
t_playback_queue_item byTrack(size_t row) {
    t_playback_queue_item item = queued(row);
    item.m_playlist = item.m_item = SIZE_MAX;
    return item;
}

}  // namespace

TEST(listTexts) {
    Rig rig;
    rig.texts.setColumns({column("a"), column("__queue_position__"), column("bad")});
    CHECK_EQ(FakeCompiler::compiled, 2);
    *FakePlaylists::queue = {queued(1), queued(3), queued(1)};
    CHECK_EQ(rig.list(1), "a1|[1]|-");
    CHECK_EQ(rig.list(3, 1), "a3|2|-");
    CHECK_EQ(rig.list(0), "a0|-|-");
    CHECK_EQ(rig.list(5), "nothing");
    CHECK_EQ(rig.list(-1), "nothing");
    CHECK_EQ(FakeCompiler::compiled, 2);

    FakePlaylists::queue->clear();
    CHECK_EQ(rig.list(1), "a1|[1]|-");
    rig.texts.queueChanged();
    CHECK_EQ(rig.list(1), "a1|-|-");
}

TEST(rowsTexts) {
    Rig rig;
    rig.texts.setRowsColumns({column("none", "builtin.album"), column("none", "custom.1"), column("__queue_position__"), column("bad", "builtin.date")});
    CHECK_EQ(FakeCompiler::compiled, 0);
    *FakePlaylists::queue = {queued(2)};
    CHECK_EQ(rig.rows(2), "%title%2|[%artist%]2|-|?|[1]|-");
    CHECK_EQ(rig.rows(9), "nothing");
    CHECK_EQ(FakeCompiler::compiled, 5);
    rig.texts.setRowsColumns({});
    CHECK_EQ(rig.rows(0), "%title%0|[%artist%]0");
}

// As NSString reads them: a Latin-1 copyright sign alone leaves the rest of the tag, and a byte order mark isn't text.
TEST(damagedTags) {
    Rig rig;
    rig.texts.setColumns({column("sign"), column("mark"), column("bad")});
    CHECK_EQ(rig.list(0), "\xEF\xBF\xBD 2004 Label|Label|-");
    rig.texts.setRowsColumns({column("sign", "builtin.album"), column("mark", "custom.1")});
    CHECK_EQ(rig.rows(0), "%title%0|[%artist%]0|\xEF\xBF\xBD 2004 Label|Label");
}

TEST(queuePlaces) {
    Rig rig;
    FakePlaylists::lists[0].items.push_back(FakePlaylists::lists[0].items[1]);
    CHECK_EQ(rig.places(), "");
    *FakePlaylists::queue = {queued(4, 1), queued(2), queued(2), queued(0)};
    CHECK_EQ(rig.places(), "0:4 2:2 ");
    CHECK_EQ(rig.asked, 0);
    *FakePlaylists::queue = {byTrack(1), queued(3), byTrack(3), queued(5), byTrack(1)};
    CHECK_EQ(rig.places(), "3:2 5:4 ");
    CHECK_EQ(rig.asked, 1);
    rig.role = PlaylistRole::Browser;
    CHECK_EQ(rig.places(), "1:1 3:2 5:1 ");
    rig.shown.reset();
    CHECK_EQ(rig.places(), "");
}
