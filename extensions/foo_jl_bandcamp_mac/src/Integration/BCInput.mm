//
//  BCInput.mm
//  Input for bandcamp://track/<digits>. Info reads come from the catalogue and never touch the
//  network. Decoding opens foobar2000's own MP3 decoder on a BCFile and overlays the catalogue's
//  metadata. Read-only.
//

#include "../fb2k_sdk.h"
#import "BCFile.h"
#import "../Core/LinkCore.h"
#import "../Services/BCCatalogue.h"
#import "../Services/BCFileInfo.h"

namespace bandcamp {

// {7A1B6C3E-4D52-4F8A-9E17-B3C0D2A58F61}
static const GUID g_inputGUID = { 0x7a1b6c3e, 0x4d52, 0x4f8a, { 0x9e, 0x17, 0xb3, 0xc0, 0xd2, 0xa5, 0x8f, 0x61 } };

static bool IsOurPath(const char *path) {
    return path && !bclink::songIdFromPath(path).empty();
}

// Catalogue metadata; a song that is no longer in the catalogue still gets a readable title.
static void FillFromCatalogue(file_info &info, const std::string &path) {
    @autoreleasepool {
        BCSong *song = [BCCatalogue.shared songForPath:[NSString stringWithUTF8String:path.c_str()]];
        if (song) {
            bcFillFileInfo(info, song);
            bcFillTechInfo(info, song);
        } else {
            info.meta_set("TITLE", "Bandcamp track");
        }
    }
}

class BCInfoReader : public input_info_reader {
public:
    void open(const char *path) { m_path = path; }

    t_uint32 get_subsong_count() override { return 1; }
    t_uint32 get_subsong(t_uint32) override { return 0; }
    void get_info(t_uint32, file_info &info, abort_callback &) override { FillFromCatalogue(info, m_path); }
    t_filestats get_file_stats(abort_callback &) override {
        t_filestats stats = filestats_invalid;
        @autoreleasepool {
            BCSong *song = [BCCatalogue.shared songForPath:[NSString stringWithUTF8String:m_path.c_str()]];
            if (song.size > 0) stats.m_size = (t_filesize)song.size;
        }
        return stats;
    }

private:
    std::string m_path;
};

class BCDecoder : public input_decoder_v2 {
public:
    void open(const char *path, abort_callback &abort) {
        m_path = path;
        const std::string songId = bclink::songIdFromPath(path);
        if (songId.empty()) pfc::throw_exception_with_message<exception_io_data>("Not a Bandcamp song");

        service_ptr_t<BCFile> bcFile = fb2k::service_new<BCFile>();
        bcFile->open(songId, abort);

        // A plain name ending in .mp3: the MP3 decoder gets our file object and never tries to
        // open bandcamp:// by itself.
        static const char *kPlainName = "bandcamp-track.mp3";
        input_entry::ptr entry;
        if (!input_entry::g_find_service_by_path(entry, kPlainName))
            pfc::throw_exception_with_message<exception_io_data>("Bandcamp: no MP3 decoder available");
        try {
            entry->open_for_decoding(m_decoder, bcFile, kPlainName, abort);
        } catch (const exception_aborted &) {
            throw;
        } catch (const std::exception &e) {
            if (abort.is_aborting()) throw exception_aborted();
            console::print(("Bandcamp: the song could not be opened: " + std::string(e.what())).c_str());
            throw;
        }
        if (m_decoder.is_empty()) pfc::throw_exception_with_message<exception_io_data>("Bandcamp: no decoder");
    }

    t_uint32 get_subsong_count() override { return 1; }
    t_uint32 get_subsong(t_uint32) override { return 0; }

    void get_info(t_uint32 subsong, file_info &info, abort_callback &abort) override {
        try {
            m_decoder->get_info(subsong, info, abort);
        } catch (const exception_aborted &) {
            throw;
        } catch (...) {
        }
        file_info_impl overlay;
        FillFromCatalogue(overlay, m_path);
        for (t_size i = 0; i < overlay.meta_get_count(); i++)
            info.meta_set(overlay.meta_enum_name(i), overlay.meta_enum_value(i, 0));
        if (overlay.get_length() > 0) info.set_length(overlay.get_length());
        if (!info.info_exists("codec")) info.info_set("codec", "MP3");
    }
    t_filestats get_file_stats(abort_callback &abort) override { return m_decoder->get_file_stats(abort); }

    void initialize(t_uint32 subsong, unsigned flags, abort_callback &abort) override {
        m_decoder->initialize(subsong, flags, abort);
    }
    bool run(audio_chunk &chunk, abort_callback &abort) override { return m_decoder->run(chunk, abort); }
    void seek(double seconds, abort_callback &abort) override { m_decoder->seek(seconds, abort); }
    bool can_seek() override { return m_decoder->can_seek(); }
    bool get_dynamic_info(file_info &out, double &delta) override { return m_decoder->get_dynamic_info(out, delta); }
    bool get_dynamic_info_track(file_info &out, double &delta) override {
        return m_decoder->get_dynamic_info_track(out, delta);
    }
    void on_idle(abort_callback &abort) override { m_decoder->on_idle(abort); }

    bool run_raw(audio_chunk &, mem_block_container &, abort_callback &) override {
        throw pfc::exception_not_implemented();
    }
    void set_logger(event_logger::ptr) override {}

private:
    std::string m_path;
    service_ptr_t<input_decoder> m_decoder;
};

class BCInputEntry : public input_entry_v2 {
public:
    bool is_our_content_type(const char *) override { return false; }
    bool is_our_path(const char *path, const char *) override { return IsOurPath(path); }

    void open_for_decoding(service_ptr_t<input_decoder> &out, service_ptr_t<file>, const char *path,
                           abort_callback &abort) override {
        service_ptr_t<BCDecoder> d = new service_impl_t<BCDecoder>();
        d->open(path, abort);
        out = d;
    }
    void open_for_info_read(service_ptr_t<input_info_reader> &out, service_ptr_t<file>, const char *path,
                            abort_callback &) override {
        service_ptr_t<BCInfoReader> r = new service_impl_t<BCInfoReader>();
        r->open(path);
        out = r;
    }
    void open_for_info_write(service_ptr_t<input_info_writer> &, service_ptr_t<file>, const char *,
                             abort_callback &) override {
        pfc::throw_exception_with_message<exception_io_unsupported_format>("Bandcamp songs are read-only");
    }
    void get_extended_data(service_ptr_t<file>, const playable_location &, const GUID &, mem_block_container &,
                           abort_callback &) override {}
    unsigned get_flags() override { return 0; }

    GUID get_guid() override { return g_inputGUID; }
    const char *get_name() override { return "Bandcamp"; }
    GUID get_preferences_guid() override { return pfc::guid_null; }
    bool is_low_merit() override { return false; }
};

static service_factory_single_t<BCInputEntry> g_inputFactory;

}  // namespace bandcamp
