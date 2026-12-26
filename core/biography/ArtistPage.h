#pragma once
#include "biography/ArtistIdentity.h"
#include "biography/ArtistImage.h"
#include "biography/Biography.h"
JL_COMPONENT_BEGIN(biography)
struct ArtistText {
    BiographySource source = BiographySource::Unknown;
    std::string language, text;
    Credit credit = {};
    bool severalArtists = false;                                   // it may be about all artists of that name
    bool nameOnly = false;                                         // only the name says that it is about this one
    std::optional<WallTime> savedAt = {};                          // as ArtistPage::savedAt, for this one
    bool operator==(const ArtistText&) const = default;
};

struct ArtistLink {                                                // "Bandcamp"
    std::string title, url;
    bool operator==(const ArtistLink&) const = default;
};

// What a panel shows of an artist: whole at each step, so that the view takes it as it is.
struct ArtistPage {
    ArtistIdentity who;
    std::vector<ArtistText> texts = {};                            // the best first, one of each source
    std::vector<ArtistImage> images = {};
    bool imagesNameOnly = false;                                   // as nameOnly, for all of them
    bool hasMain = false, hasHidden = false;                       // the first image is the user's choice; he has hidden others
    bool canCorrect = false;                                       // whether the user's corrections can be kept
    std::vector<std::string> tags = {};                            // these two are Last.fm's
    std::vector<SimilarArtist> similar = {};
    std::string lastFmUrl = {};                                    // the artist's page there, if anything here is from it
    std::vector<ArtistLink> links = {};
    bool textPending = false, imagesPending = false;               // there may be more, or other ones
    enum class Trouble { None, Offline, Busy } trouble = Trouble::None;   // a source that could have had something failed
    bool textFailed = false;                                       // a source of text is among them
    std::optional<WallTime> savedAt = {};                          // since when what is shown is kept, if it is old and couldn't be renewed

    bool hasContent() const { return !texts.empty() || !images.empty(); }
    bool pending() const { return textPending || imagesPending; }
    bool operator==(const ArtistPage&) const = default;
};
ArtistPage withTextOf(ArtistPage page, BiographySource source);    // with this source's text first, if there is one
JL_COMPONENT_END
