//
//  BCFile.mm
//

#import "BCFile.h"
#import "../Services/BCStreamStore.h"
#include <algorithm>

namespace bandcamp {

// Cancellation is reported as exception_aborted and nothing else; anything else makes
// foobar2000 mark the song as broken and skip ahead.
[[noreturn]] static void FailRead(abort_callback &abort, const char *message) {
    // After shutdown the song is not broken; the player is just being torn down.
    if (abort.is_aborting() || [[BCStreamStore shared] isShutDown]) throw exception_aborted();
    if ([[BCStreamStore shared] rateLimitedRecently])
        pfc::throw_exception_with_message<exception_io_data>("Bandcamp is limiting requests, try again in a minute");
    pfc::throw_exception_with_message<exception_io_data>(message);
}

void BCFile::open(const std::string &songId, abort_callback &abort) {
    abort.check();
    abort_callback *a = &abort;
    uint64_t size = 0;
    // The stream key (purchase or public) is chosen here, once; the open song keeps its stream.
    NSString *song = [[BCStreamStore shared] keyForSong:[NSString stringWithUTF8String:songId.c_str()]];
    m_songId = song.UTF8String ?: "";
    // Generation first: a change between the two calls shows up at the first read.
    m_generation = [[BCStreamStore shared] generationForSong:song];
    if (![[BCStreamStore shared] sizeForSong:song size:&size isCancelled:^BOOL { return a->is_aborting(); }])
        FailRead(abort, "Bandcamp: could not open the song");
    m_size = size;
    m_position = 0;
}

t_size BCFile::read(void *buffer, t_size bytes, abort_callback &abort) {
    abort.check();
    abort_callback *a = &abort;
    BOOL (^cancelled)(void) = ^BOOL { return a->is_aborting(); };
    NSString *song = [NSString stringWithUTF8String:m_songId.c_str()];
    uint8_t *out = (uint8_t *)buffer;
    t_size done = 0;
    @autoreleasepool {
        while (done < bytes && m_position < m_size) {
            // The file changed on the server: old offsets would mix two files.
            if ([[BCStreamStore shared] generationForSong:song] != m_generation)
                FailRead(abort, "Bandcamp: the song changed, reopen it");
            // Reads in the last 64 KB use the tail, which a preload already holds.
            const bool inTail = m_size > bcblock::kTail && m_position >= m_size - bcblock::kTail;
            const size_t index = inTail ? bcblock::kTailIndex : (size_t)(m_position / bcblock::kBlock);
            const bcblock::Range r = bcblock::blockRange(index, m_size);
            bcblock::Data block = [[BCStreamStore shared] blockForSong:song index:index isCancelled:cancelled];
            if (!block) FailRead(abort, "Bandcamp: could not read the song");
            // A retry may have fetched this block from a changed file: check again before using it.
            if ([[BCStreamStore shared] generationForSong:song] != m_generation)
                FailRead(abort, "Bandcamp: the song changed, reopen it");
            const uint64_t offset = m_position - r.first;
            if (offset >= block->size()) FailRead(abort, "Bandcamp: could not read the song");
            const t_size n = (t_size)std::min<uint64_t>(bytes - done, block->size() - offset);
            memcpy(out + done, block->data() + offset, n);
            done += n;
            m_position += n;
        }
    }
    return done;
}

void BCFile::seek(t_filesize position, abort_callback &abort) {
    abort.check();
    if (position > m_size) throw exception_io_seek_out_of_range();
    m_position = position;
}

}  // namespace bandcamp
