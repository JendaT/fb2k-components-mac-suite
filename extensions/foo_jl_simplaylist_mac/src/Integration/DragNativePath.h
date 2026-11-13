//
//  DragNativePath.h
//  foo_simplaylist_mac
//
//  A track's POSIX path for a drag: at the start, on main, with nothing that can reach its volume,
//  and for a promised URL, when something reads it.
//
//  filesystem::g_get_native_path is what knows where a track is, but for a mac-volume:// path it goes
//  through the host's bookmark resolver, where a call on main can wait 1 s on a volume that's not
//  answering (docs/DEVLOG.md, "How a mac-volume path reaches the disk"). So a drag start, which would
//  pay that per track, takes the display path, from the text the host keeps for that volume, with no
//  resolve. That text can be out of date if the volume has since mounted elsewhere, so such a track is
//  always a promise, whatever the text names (dragOfferForTrack), which only uses it to start with, and
//  asks the resolver when it's read. With no answer from the resolver the text stands only if the file it
//  names has the host's stats for the track, taken at the drag's start; otherwise that track has no URL.
//

#pragma once

#include "../fb2k_sdk.h"
#include "../Core/ShutdownGate.h"
#include "../Core/VolumeLocality.h"
#import "../UI/SimPlaylistDragItem.h"
#include "SDKGuard.h"

namespace simplaylist {

// False for any other scheme, as with g_get_native_path: a cloud track has no file to offer.
inline bool dragNativePath(const char *path, pfc::string_base &out, foobar2000_io::filesystem::ptr &reuse) {
    // A string operation: file:// off, or a bare path as it is.
    if (foobar2000_io::extract_native_path(path, out)) return true;
    if (!isMacVolumePath(path)) return false;
    try {
        foobar2000_io::filesystem::g_get_display_path(path, out, reuse);
    } catch (...) {
        // With no row for the volume the host throws, and this track has no file to offer.
        return false;
    }
    return out.get_ptr()[0] == '/';
}

// What a promise's URL really is, when something reads it. nil leaves the text standing: the resolver
// has no answer, or the host is on its way out and can't be asked. For a drag the read is on main. It's
// the one host call on main that can wait on a volume, by the resolver's 1 s, and it only happens where
// the read's own stat of the file comes right after it, so an in-app drag never gets here. A drag pays
// that wait once at most: see SimPlaylistDragReads.
inline NSString *dragPathAtRead(NSString *hostPath) {
    if (hostIsShuttingDown()) return nil;
    __block NSString *answer = nil;
    runGuarded("Drag path read", ^{
        pfc::string8 native;
        if (foobar2000_io::filesystem::g_get_native_path(hostPath.UTF8String, native) && native.get_ptr()[0] == '/') {
            answer = [NSString stringWithUTF8String:native.c_str()];
        }
    });
    return answer;
}

// A file URL only promised. textURL is what dragNativePath gave for hostPath, and stats what the host keeps for the
// track's file, taken at the drag's start. reads is the drag's, or nil for one that goes by itself.
//
// A read the resolver has no answer for, or that the drag no longer asks (SimPlaylistDragReads), takes the text only if
// the file there has those stats (fileAtPathMatchesHostStats): one stat on the thread that reads, which AppKit makes of
// a URL anyway, so a slow share whose text path is right still gives its tracks, where the host's stats are still the
// file's. Otherwise the item gives no URL, and a Finder drop leaves that track out: after a remount the text can name
// another disk's file, and with "Drag to Finder moves files" on, a drop would move that file. That includes a right path
// the host has no stats for, or whose file changed since the host read it (D131 takes that; the probe's smoke line
// promise_stats measures how often on a real profile).
inline SimPlaylistDragItem *dragPromise(NSString *hostPath, NSURL *textURL, const HostFileStats &stats,
                                        SimPlaylistDragReads *reads) {
    SimPlaylistDragItem *promise = [[SimPlaylistDragItem alloc] init];
    promise.fileURL = textURL;
    promise.promisesFileURL = YES;
    promise.pathAtRead = ^NSString * { return dragPathAtRead(hostPath); };
    // A copy of the stats: the caller's are a drag start's local, gone by the read.
    promise.textIsTheTrack = textIsTheTrackByStats(stats);
    promise.reads = reads;
    return promise;
}

}  // namespace simplaylist
