#include "album_art/EmbedRules.h"
#include "common/tests/Check.h"

using namespace jl::album_art;
using jl::path::Style;

namespace {

TEST(formats) {
    for (const char* file : {"/a/x.wav", "/a/x.WAV", "/a/x.aiff", "/a/x.Aif", "/a/x.pcm", "/a/x.raw", "/a/x.tar.wav"})
        CHECK(!formatTakesArtwork(file, Style::Posix));
    for (const char* file : {"/a/x.flac", "/a/x.mp3", "/a/x", "/a/.wav", "/a.wav/x", "/a/x.wavpack", "/a/x.wav ", "/a/x."})
        CHECK(formatTakesArtwork(file, Style::Posix));
    CHECK(!formatTakesArtwork("C:\\a\\x.wav", Style::Windows));
    CHECK(formatTakesArtwork("C:\\a.wav\\x", Style::Windows));
    CHECK(!formatTakesArtwork(std::nullopt, Style::Posix));
}

TEST(refusals) {
    const auto stream = embedRefusal(std::nullopt, Style::Posix);
    CHECK(stream && stream->outcome == EmbedOutcome::FileNotWritable);
    CHECK_EQ(stream ? stream->message : "", "No file URL available");
    const auto wave = embedRefusal("/a/x.Wav", Style::Posix);
    CHECK(wave && wave->outcome == EmbedOutcome::FormatNotSupported);
    CHECK_EQ(wave ? wave->message : "", "WAV files do not support embedded artwork");
    CHECK(!embedRefusal("/a/x.flac", Style::Posix));
    CHECK_EQ(embedNotEncoded().outcome, EmbedOutcome::EncodeFailed);
    CHECK_EQ(embedNotEncoded().message, "Failed to encode image as JPEG");
    CHECK_EQ(kEmbedJpegQuality, 0.92);
}

// A booklet page chosen beside a front cover therefore overwrites it: a known defect, kept.
TEST(bookletIsTheFront) {
    CHECK_EQ(embeddedAs(RemoteType::Front), ArtworkType::Front);
    CHECK_EQ(embeddedAs(RemoteType::Back), ArtworkType::Back);
    CHECK_EQ(embeddedAs(RemoteType::Disc), ArtworkType::Disc);
    CHECK_EQ(embeddedAs(RemoteType::Icon), ArtworkType::Icon);
    CHECK_EQ(embeddedAs(RemoteType::Artist), ArtworkType::Artist);
    CHECK_EQ(embeddedAs(RemoteType::Booklet), ArtworkType::Front);
    CHECK_EQ(embeddedAs(RemoteType::Other), ArtworkType::Front);
}

}  // namespace
