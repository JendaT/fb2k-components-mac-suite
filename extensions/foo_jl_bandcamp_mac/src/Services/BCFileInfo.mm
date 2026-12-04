//
//  BCFileInfo.mm
//

#import "BCFileInfo.h"

static void SetMeta(file_info &info, const char *name, NSString *value) {
    if (value.length == 0) return;
    const char *utf8 = value.UTF8String;
    if (utf8 && *utf8) info.meta_set(name, utf8);
}

void bcFillFileInfo(file_info &info, BCSong *song) {
    SetMeta(info, "TITLE", song.title);
    SetMeta(info, "ARTIST", song.artist);
    SetMeta(info, "ALBUM", song.album);
    SetMeta(info, "ALBUM ARTIST", song.albumArtist.length ? song.albumArtist : song.artist);
    if (song.number > 0) SetMeta(info, "TRACKNUMBER", [NSString stringWithFormat:@"%ld", (long)song.number]);
    SetMeta(info, "DATE", song.year);
    SetMeta(info, "GENRE", song.genre);
    if (song.duration > 0) info.set_length(song.duration);
}

void bcFillTechInfo(file_info &info, BCSong *song) {
    info.info_set("codec", "MP3");
    if (song.size > 0 && song.duration > 0) {
        const t_int64 kbps = (t_int64)llround((double)song.size * 8.0 / song.duration / 1000.0);
        if (kbps > 0) info.info_set_bitrate(kbps);
    }
}

bool bcBuildHintInfo(file_info &out, const metadb_handle_ptr &handle, BCSong *song) {
    file_info_impl want;
    bcFillFileInfo(want, song);

    metadb_info_container::ptr existing;
    if (!handle->get_info_ref(existing) || existing.is_empty()) {
        out.copy(want);
        bcFillTechInfo(out, song);
        return true;
    }

    const file_info &current = existing->info();
    bool same = want.get_length() <= 0 || fabs(current.get_length() - want.get_length()) < 0.0005;
    for (t_size i = 0; same && i < want.meta_get_count(); i++) {
        const char *name = want.meta_enum_name(i);
        const char *have = current.meta_get(name, 0);
        same = have && strcmp(have, want.meta_enum_value(i, 0)) == 0;
    }
    // A song without a size (a wishlist song) never gets a bitrate: that is no reason to hint it again.
    if (same && current.info_exists("codec") && (current.info_exists("bitrate") || song.size <= 0)) return false;

    out.copy(current);
    for (t_size i = 0; i < want.meta_get_count(); i++)
        out.meta_set(want.meta_enum_name(i), want.meta_enum_value(i, 0));
    if (want.get_length() > 0) out.set_length(want.get_length());
    if (!out.info_exists("codec") || !out.info_exists("bitrate")) {
        file_info_impl tech;
        bcFillTechInfo(tech, song);
        if (!out.info_exists("codec")) out.info_set("codec", "MP3");
        if (!out.info_exists("bitrate") && tech.info_exists("bitrate")) out.info_set_bitrate(tech.info_get_bitrate());
    }
    return true;
}
