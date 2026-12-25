//
//  IntakeFieldProvider.cpp
//  foo_jl_intake
//

#include "intake/fb2k/IntakeFieldProvider.h"

#include <SDK/foobar2000.h>

#include "intake/IntakeFieldPublisher.h"
#include "intake/IntakeFields.h"
#include "intake/fb2k/IntakePlatform.h"

#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(intake)

namespace {

class PlaylistRows final : public FieldRows {
public:
    PlaylistRows() {
        auto pm = playlist_manager::get();
        const t_size count = pm->get_playlist_count();
        metadb_handle_list items;
        for (t_size i = 0; i < count; i++) {
            pm->playlist_get_all_items(i, items);  // clears `items` first
            rows_.add_items(items);
        }
    }
    size_t count() const override { return rows_.get_count(); }
    // get_path() is safe on any thread.
    const char *path(size_t row) const override { return rows_[row].is_valid() ? rows_[row]->get_path() : nullptr; }
    const void *track(size_t row) const override { return rows_[row].get_ptr(); }
    void keep(size_t row) override { kept_.add_item(rows_[row]); }
    void releaseRows() override { rows_.remove_all(); }
    void refresh() override { metadb_io::get()->dispatch_refresh(kept_); }

private:
    metadb_handle_list rows_;
    metadb_handle_list kept_;
};

// One foobar2000 conversion of a path, in a pool of its own.
template <typename F>
std::string converted(F &&call) {
    std::string out;
    pfc::inAutoReleasePool([&out, &call] {
        pfc::string8 text;
        if (call(text)) out = text.c_str();
    });
    return out;
}

// Leaked on purpose, like the decorator provider's state: process_field
// and the decorate path may still run while static destructors do.
FieldPublisher &fields() {
    static FieldPublisher *publisher = [] {
        FieldPublisher::Host host;
        host.executor = intakeExecutor();
        host.clock = intakeClock();
        host.readRows = [] { return std::make_shared<PlaylistRows>(); };
        host.readMounts = [] { return mountTable(); };
        host.canonicalPath = [](const std::string &native) {
            return converted([&native](pfc::string8 &out) {
                filesystem::g_get_canonical_path(native.c_str(), out);
                return true;
            });
        };
        host.nativePath = [](const std::string &canonical) {
            return converted([&canonical](pfc::string8 &out) {
                return filesystem::g_get_native_path(canonical.c_str(), out);
            });
        };
        return new FieldPublisher(std::move(host));
    }();
    return *publisher;
}

bool evaluateField(t_uint32 index, metadb_handle *handle, titleformat_text_out *out) {
    if (handle == nullptr || out == nullptr) return false;
    std::string_view value;
    if (!fields().value(index, [handle] { return handle->get_path(); }, value)) return false;
    out->write(titleformat_inputtypes::meta, value.data(), value.size());
    return true;
}

class intake_field_provider : public metadb_display_field_provider_v2 {
public:
    t_uint32 get_field_count() override { return kIntakeFieldCount; }

    void get_field_name(t_uint32 index, pfc::string_base &out) override {
        const std::string_view name = intakeFieldName(index);
        out.set_string(name.data(), name.size());
    }

    bool process_field(t_uint32 index, metadb_handle *handle, titleformat_text_out *out) override {
        return evaluateField(index, handle, out);
    }

    bool process_field_v2(t_uint32 index, metadb_handle *handle, metadb_v2::rec_t const &rec,
                          titleformat_text_out *out) override {
        (void)rec;  // the values come from the path alone
        return evaluateField(index, handle, out);
    }
};

FB2K_SERVICE_FACTORY(intake_field_provider);

} // anonymous namespace

void fieldsStart() { fields().start(); }

void fieldsPublishView(std::shared_ptr<const IntakeView> view) { fields().publishView(std::move(view)); }

void fieldsReseedVolumes(const char *why) { fields().reseedVolumes(why); }

void fieldsNoteNativePath(const char *itemPath, const char *native) { fields().noteNativePath(itemPath, native); }

void fieldsShutdown() { fields().shutdown(); }

JL_COMPONENT_END
