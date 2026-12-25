//
//  CorpusDedupTests.cpp
//  foo_simplaylist_mac
//
//  core/simplaylist/CorpusDedup.h: a track at its first place only. The library's decomposed path with a playlist's composed one
//  is one track, the library's; the reverse keeps the library's form too; two forms inside the library are one; ASCII
//  paths are never merged by their key, only by handle; the same handle twice; libraryKept with and without
//  markLibraryEnd; secondForms; a null handle.
//

#include "simplaylist/CorpusDedup.h"
#include "TestHarness.h"

#include <string>

using namespace jl::simplaylist;

namespace {

// "Sufi Music of Türkie": as an SMB share lists it (u + U+0308) and as a playlist filled elsewhere holds it (U+00FC).
const char *const kDecomposed = "file:///M/Hakan Polat/Sufi Music of Tu\xCC\x88rkie (vol. 5)/01 Segah Taksim.mp3";
const char *const kComposed = "file:///M/Hakan Polat/Sufi Music of T\xC3\xBCrkie (vol. 5)/01 Segah Taksim.mp3";

// Handles are only compared, so any distinct addresses do.
int g_handles[8];
const void *handle(int i) { return &g_handles[i]; }

void testLibraryFormWins() {
    g_context = "NFD library, NFC playlist";
    CorpusDedup d;
    d.reserve(3);
    CHECK(d.keep(handle(0), kDecomposed, 0), "the library's form kept");
    CHECK(d.keep(handle(1), "file:///M/Other/01.flac", 0), "another library track");
    d.markLibraryEnd();
    CHECK(!d.keep(handle(2), kComposed, 0), "the playlist's composed form left out");
    CHECK_EQ(d.kept(), 2, "two tracks");
    CHECK_EQ(d.libraryKept(), 2, "both the library's");
    CHECK_EQ(d.secondForms(), 1, "one second form");
}

void testReverse() {
    g_context = "NFC library, NFD playlist";
    CorpusDedup d;
    CHECK(d.keep(handle(0), kComposed, 0), "the library's composed form kept");
    d.markLibraryEnd();
    CHECK(!d.keep(handle(1), kDecomposed, 0), "the playlist's decomposed form left out");
    CHECK_EQ(d.libraryKept(), 1, "it stays the library's");
    CHECK_EQ(d.kept(), 1, "one track");
}

void testInsideLibrary() {
    g_context = "two forms inside the library";
    CorpusDedup d;
    CHECK(d.keep(handle(0), kDecomposed, 0), "the first form kept");
    CHECK(!d.keep(handle(1), kComposed, 0), "the second left out");
    CHECK(d.keep(handle(2), kComposed, 1), "another subsong of the file is another track");
    d.markLibraryEnd();
    CHECK_EQ(d.libraryKept(), 2, "two library tracks");
    CHECK_EQ(d.secondForms(), 1, "one second form");
}

void testAscii() {
    g_context = "ascii";
    CorpusDedup d;
    CHECK(d.keep(handle(0), "file:///M/Artist/01 Track.flac", 0), "an ASCII path kept");
    CHECK(d.keep(handle(1), "file:///M/Artist/01 Track.flac", 0), "the same ASCII path, another handle: kept");
    CHECK(d.keep(handle(2), "file:///M/artist/01 track.flac", 0), "letter case is another path");
    CHECK_EQ(d.secondForms(), 0, "never a second form");
}

void testSameHandle() {
    g_context = "same handle";
    CorpusDedup d;
    CHECK(d.keep(handle(0), kComposed, 0), "first place kept");
    CHECK(!d.keep(handle(0), kComposed, 0), "the same handle again left out");
    CHECK(d.keep(handle(1), "file:///M/x.flac", 0), "an ASCII track kept");
    d.markLibraryEnd();
    CHECK(!d.keep(handle(1), "file:///M/x.flac", 0), "the library's handle in a playlist left out");
    CHECK_EQ(d.kept(), 2, "two tracks");
    CHECK_EQ(d.libraryKept(), 2, "both the library's");
    CHECK_EQ(d.secondForms(), 0, "a repeated handle isn't a second form");
    CHECK(!d.keep(nullptr, "file:///M/y.flac", 0), "a null handle never kept");
}

void testLibraryKept() {
    g_context = "libraryKept";
    CorpusDedup none;
    CHECK(none.keep(handle(0), "file:///M/a.flac", 0), "a");
    CHECK(none.keep(handle(1), "file:///M/b.flac", 0), "b");
    CHECK_EQ(none.libraryKept(), 2, "without markLibraryEnd every kept track is the library's");

    CorpusDedup empty;
    empty.markLibraryEnd();
    CHECK(empty.keep(handle(0), "file:///M/a.flac", 0), "a playlist track");
    CHECK_EQ(empty.libraryKept(), 0, "an empty library");
    CHECK_EQ(empty.kept(), 1, "one kept");

    CorpusDedup twice;
    CHECK(twice.keep(handle(0), "file:///M/a.flac", 0), "a library track");
    twice.markLibraryEnd();
    CHECK(twice.keep(handle(1), "file:///M/b.flac", 0), "a playlist track");
    twice.markLibraryEnd();
    CHECK_EQ(twice.libraryKept(), 1, "only the first mark counts");
}

}  // namespace

int main() {
    testLibraryFormWins();
    testReverse();
    testInsideLibrary();
    testAscii();
    testSameHandle();
    testLibraryKept();
    TEST_MAIN_END();
}
