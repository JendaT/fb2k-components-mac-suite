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
