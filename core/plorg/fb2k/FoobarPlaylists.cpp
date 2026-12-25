//
//  FoobarPlaylists.cpp
//  foo_plorg
//

#include "plorg/fb2k/FoobarPlaylists.h"

#include <SDK/foobar2000.h>

#include <cstring>

JL_COMPONENT_BEGIN(plorg)

namespace {

class FoobarPlaylists final : public PlaylistHost {
public:
    size_t count() override { return playlist_manager::get()->get_playlist_count(); }

    std::string name(size_t index) override {
        pfc::string8 out;
        playlist_manager::get()->playlist_get_name(index, out);
        return out.c_str();
    }

    std::optional<size_t> find(const std::string &name) override {
        const size_t index = playlist_manager::get()->find_playlist(name.c_str(), pfc::infinite_size);
        return index == pfc::infinite_size ? std::nullopt : std::optional(index);
    }

    bool rename(size_t index, const std::string &name) override {
        // A NUL in it ends the name, as in find().
        return playlist_manager::get()->playlist_rename(index, name.c_str(), std::strlen(name.c_str()));
    }
};

} // namespace

std::shared_ptr<PlaylistHost> makeFoobarPlaylists() {
    return std::make_shared<FoobarPlaylists>();
}

JL_COMPONENT_END
