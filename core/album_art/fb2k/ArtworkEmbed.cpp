#include "album_art/fb2k/ArtworkEmbed.h"
#include "album_art/HostText.h"
#include "album_art/fb2k/ArtworkGuid.h"

#include <SDK/album_art.h>
#include <SDK/album_art_helpers.h>

JL_COMPONENT_BEGIN(album_art)

EmbedReport embedArtwork(const std::string& location, RemoteType type, ByteView picture) {
    try {
        const album_art_data_ptr data = album_art_data_impl::g_create(picture.data(), picture.size());
        abort_callback_dummy abort;
        auto editor = album_art_editor::g_open(nullptr, location.c_str(), abort);
        editor->set(artworkGuid(embeddedAs(type)), data, abort);
        editor->commit(abort);
        return {};
    } catch (const exception_album_art_not_found&) {
        // The editor doesn't know this type
        return {EmbedOutcome::FormatNotSupported, "File format does not support this artwork type"};
    } catch (const exception_io& e) {
        // The text may have a file's name in it that isn't UTF-8
        return {EmbedOutcome::FileNotWritable, hostText(e.what()).value_or("I/O error")};
    } catch (const std::exception& e) {
        return {EmbedOutcome::SdkError, hostText(e.what()).value_or("Unknown error")};
    } catch (...) {
        return {EmbedOutcome::SdkError, "Unknown error during embedding"};
    }
}

JL_COMPONENT_END
