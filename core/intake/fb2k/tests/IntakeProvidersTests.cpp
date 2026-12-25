//
//  IntakeProvidersTests.cpp
//  foo_jl_intake
//
//  The three services as a host on Windows meets them: rows and groups, the
//  status line and its list, and the title-formatting fields with the
//  refreshes they ask for.
//

#include "intake/IntakePath.h"
#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "intake/fb2k/IntakeFieldProvider.h"
#include "intake/fb2k/IntakeStatusProvider.h"
#include "intake/fb2k/tests/FakeFoobar.h"
#include "intake/tests/Suite.h"

#include "../../../../shared/jl_status_api.h"

#include <thread>

using namespace jl::intake;

namespace {

IntakeRecord record(const std::string &id, const std::string &path, IntakeStatus status) {
    IntakeRecord r;
    r.id = id;
    r.rootPath = path;
    normalizePath(path, r.rootKey, kWindows);
    r.status = status;
    r.statusText = intakeStatusName(status);
    if (status == IntakeStatus::Proposed) {
        r.hasProposal = true;
        r.proposal.targetCollection = "Fixtures";
        r.proposal.hasConfidence = true;
        r.proposal.confidence = 0.9;
    }
    return r;
}

std::shared_ptr<const IntakeView> view(IntakeStatus one) {
    return IntakeView::make(IntakeSnapshot::build({record("itk_00000001", "D:\\Income\\One", one),
                                                   record("itk_00000002", "\\\\nas\\music\\Two", IntakeStatus::New)},
                                                  MemberTable(), {}, kWindows),
                            nullptr, {}, nullptr, kWindows);
}

metadb_handle_list tracks(const Strings &paths) {
    metadb_handle_list out;
    for (const std::string &p : paths) out.add_item(p.empty() ? metadb_handle_ptr() : handle(p));
    return out;
}

const Strings kRows = {"file://D:\\Income\\One\\01.flac", "", "file://D:\\Other\\01.flac", "file://\\\\nas\\music\\Two\\01.flac"};

struct Panel final : jl_decoration_invalidate_callback, jl_status_callback {
    int rows = 0, lines = 0;
    void on_decorations_invalidated(metadb_handle_list_cref affected) override {
        CHECK_EQ(affected.get_count(), 0u, "everything");
        rows++;
    }
    void on_status_changed() override { lines++; }
};

struct FieldText final : titleformat_text_out {
    std::string text;
    void write(const GUID &type, const char *data, t_size length) override {
        CHECK(type == titleformat_inputtypes::meta, "a value like a tag's");
        text.append(data, strnlen(data, length));
    }
};

std::string field(const char *name, const std::string &path) {
    auto &fields = registered<metadb_display_field_provider>();
    for (t_uint32 i = 0; i < fields.get_field_count(); i++) {
        pfc::string8 own;
        fields.get_field_name(i, own);
        if (strcmp(own.c_str(), name) != 0) continue;
        FieldText out;
        return fields.process_field(i, handle(path).get_ptr(), &out) ? out.text : "-";
    }
    return "no such field";
}

} // anonymous namespace

TEST(rows) {
    host();
    auto &provider = registered<jl_row_decorator_provider>();
    Panel early, late;
    provider.register_invalidate_callback(&early);
    provider.register_invalidate_callback(&early);
    executor().runAll();
    CHECK_EQ(early.rows, 0, "nothing published, nothing missed");
    pfc::list_t<jl_row_decoration> out;
    g_context = "before the first load";
    provider.decorate(tracks(kRows), out);
    CHECK(out.get_count() == 4 && out[0].icon == jl_icon_none && !out[0].pending, "one empty answer each");

    g_context = "a view";
    providerPublish(view(IntakeStatus::Proposed), true, true);
    CHECK_EQ(early.rows, 1, "said once");
    provider.decorate(tracks(kRows), out);
    CHECK(out.get_count() == 4 && out[0].bg_tint != 0 && out[0].icon != jl_icon_none && out[0].tooltip.length() > 0, "a row of the drive");
    CHECK(out[1].bg_tint == 0 && out[2].bg_tint == 0 && out[2].icon == jl_icon_none, "no track, and no release");
    CHECK(out[3].bg_tint != 0, "a row of the share");

    g_context = "groups";
    jl_group_decoration badge;
    CHECK(provider.decorate_group({}, tracks({kRows[0], kRows[2], ""}), badge) && badge.badge_text.length() > 0, "one release");
    CHECK(!provider.decorate_group({}, tracks({kRows[0], kRows[3]}), badge), "two");
    CHECK(!provider.decorate_group({}, tracks({kRows[3]}), badge), "one without a proposal");

    g_context = "panels";
    provider.register_invalidate_callback(&late);
    CHECK_EQ(late.rows, 0, "not while it registers");
    executor().runAll();
    CHECK(late.rows == 1 && early.rows == 1, "the late panel alone");
    provider.unregister_invalidate_callback(&late);
    provider.register_invalidate_callback(&late);
    provider.unregister_invalidate_callback(&late);
    provider.unregister_invalidate_callback(&late);
    executor().runAll();
    providerInvalidateAll();
    CHECK(late.rows == 1 && early.rows == 2, "gone before its turn");
    provider.unregister_invalidate_callback(&early);

    g_context = "menu";
    pfc::list_t<jl_context_action> menu;
    provider.context_actions(tracks({kRows[0]}), menu);
    provider.execute_context_action(7, tracks({kRows[0], kRows[2]}));
    CHECK(menu.get_count() == 1 && actions == "menu for 1;run 7 on 2;", "handed on");
}

TEST(statusLine) {
    host();
    auto &provider = registered<jl_status_provider>();
    providerPublish(view(IntakeStatus::Proposed), false, false);
    statusProviderStart();
    Panel panel;
    provider.register_status_callback(&panel);
    provider.register_status_callback(&panel);
    jl_status_line line;
    pfc::list_t<jl_status_item> items;
    g_context = "idle";
    CHECK(!provider.status_line(line), "no line");

    g_context = "working";
    activityHub().begin("a", ActivityKind::Propose, 2, activityHub().labelFor("itk_00000001"));
    activityHub().progress("a", 1, 2, "");
    CHECK_EQ(panel.lines, 2, "one call for each change");
    CHECK(provider.status_line(line) && line.text.length() > 0 && line.done == 1 && line.total == 2 && line.state == jl_status_running, "the line");
    provider.status_items(items);
    CHECK(items.get_count() == 1 && items[0].id != 0 && items[0].started_ms == activityHub().nowMs() && items[0].ended_ms == 0, "and its item");

    g_context = "done";
    ActivityResult bad;
    bad.succeeded = false;
    bad.reason = "no answer";
    activityHub().end("a", bad);
    CHECK(provider.status_line(line) && line.state == jl_status_failed && line.icon == jl_icon_cross, "failed");
    executor().advance(std::chrono::seconds(11));
    CHECK(!provider.status_line(line) && panel.lines == 4, "and gone after its time, said once");
    provider.unregister_status_callback(&panel);
    provider.unregister_status_callback(&panel);
    activityHub().clear();
    CHECK(!provider.status_line(line) && panel.lines == 4, "nobody listens at quit");
    provider.status_items(items);
    CHECK_EQ(items.get_count(), 0u, "and nothing is left");
}

TEST(fields) {
    host();
    g_context = "fields";
    auto &manager = service<Manager, playlist_manager>();
    auto &reader = service<TagReader, metadb_io>();
    manager.all.push_back({"One", {kRows[0], kRows[2]}});
    manager.all.push_back({"Two", {kRows[0], kRows[3]}});
    mounts = {{"D:\\", "D:\\", "NTFS", true}};
    // A title formatted on a worker before on_init: the executor takes the
    // thread that makes it for the main one.
    const int askedBefore = executorAsked;
    std::string early;
    std::thread([&early] {
        fieldsNoteNativePath("mac-volume://AAAA/One/01.flac", "/Volumes/a/One/01.flac");
        early = field("intake_status", kRows[0]);
    }).join();
    fieldsPublishView(view(IntakeStatus::New));
    fieldsReseedVolumes("too early");
    CHECK(early == "-" && executorAsked == askedBefore, "before on_init: no value, and no executor");
    fieldsStart();
    fieldsPublishView(view(IntakeStatus::Proposed));
    executor().runAll();
    CHECK_EQ(field("intake_status", kRows[0]) + " " + field("intake_collection", kRows[0]) + " " + field("intake_status", kRows[2]),
             "proposed Fixtures -", "the values");
    for (int i = 0; i < 3; i++) {
        executor().advance(jl::Millis(250));
        executor().runAll();
    }
    CHECK_EQ(reader.refreshed.size(), 1u, "the first view changes what was shown before on_init");
    reader.refreshed.clear();
    fieldsPublishView(view(IntakeStatus::Placed));
    executor().runAll();
    CHECK_EQ(reader.refreshed.size(), 0u, "not at once");
    executor().advance(std::chrono::seconds(1));
    executor().runAll();
    CHECK(reader.refreshed == std::vector<Strings>{{kRows[0]}}, "the release that changed, its track once");
    fieldsShutdown();
    fieldsPublishView(view(IntakeStatus::New));
    executor().runAll();
    executor().advance(std::chrono::seconds(20));
    CHECK_EQ(field("intake_status", kRows[0]), "placed", "still answered at quit");
}
