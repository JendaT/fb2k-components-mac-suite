#include "album_art/fb2k/ArtworkEmbed.h"
#include "album_art/HostText.h"
#include "album_art/fb2k/ArtworkGuid.h"
#include "album_art/fb2k/HostExecutor.h"

#include <SDK/album_art.h>
#include <SDK/album_art_helpers.h>
#include <SDK/file_lock_manager.h>

JL_COMPONENT_BEGIN(album_art)

WriteGate& artWrites() {
    static WriteGate* const gate = new WriteGate(hostExecutor().makeLane("albumart.files", Priority::UserInitiated));
    return *gate;
}

bool tagsTakePictures(const std::string& location) { return album_art_editor::g_is_supported_path(location.c_str()); }

EmbedReport embedArtwork(const std::string& location, RemoteType type, ByteView picture, WriteGate::Turn& turn) {
    const EmbedReport unsupported{EmbedOutcome::FormatNotSupported, "this kind of file takes no such picture"};
    const std::optional<ArtworkType> as = embeddedAs(type);
    if (!as) return unsupported;
    try {
        if (!tagsTakePictures(location)) return unsupported;
        const album_art_data_ptr data = album_art_data_impl::g_create(picture.data(), picture.size());
        const auto abort = std::make_shared<abort_callback_impl>();
        turn.abortBy([abort] { abort->abort(); });
        const file_lock_ptr lock = file_lock_manager::get()->acquire_write(location.c_str(), *abort);   // outlasts the editor
        auto editor = album_art_editor::g_open(nullptr, location.c_str(), *abort);
        editor->set(artworkGuid(*as), data, *abort);
        if (!turn.begin()) return {EmbedOutcome::SdkError, "foobar2000 is quitting"};
        abort_callback_dummy never;
        editor->commit(never);
        return {};
    } catch (const exception_album_art_not_found&) {
        // The editor doesn't know this type
        return unsupported;
    } catch (const exception_album_art_unsupported_entry&) {
        return unsupported;
    } catch (const exception_album_art_unsupported_format&) {
        return unsupported;
    } catch (const exception_io_denied&) {
        return {EmbedOutcome::FileNotWritable, "the file is read-only"};
    } catch (const exception_io& e) {
        // The text may have a file's name in it that isn't UTF-8
        return {EmbedOutcome::FileNotWritable, hostText(e.what()).value_or("I/O error")};
    } catch (const std::exception& e) {
        return {EmbedOutcome::SdkError, hostText(e.what()).value_or("unknown error")};
    } catch (...) {
        return {EmbedOutcome::SdkError, "unknown error"};
    }
}

JL_COMPONENT_END
