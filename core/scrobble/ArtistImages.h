//
//  ArtistImages.h
//  foo_jl_scrobble_mac
//
//  Pictures of artists, from their pages at last.fm: the API has none
//

#pragma once

#include "common/Collections.h"
#include "common/Executor.h"
#include "common/Http.h"
#include "scrobble/ApiReply.h"

JL_COMPONENT_BEGIN(scrobble)

/// The address of the picture in an artist's page. It may be relative or empty, as the page has it; nothing if there is none.
std::optional<std::string> artistImageIn(std::string_view html);

/// Main thread, and so are the answers; one from the cache comes before the call returns
class ArtistImages {
public:
    ArtistImages(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor);

    using Image = std::optional<std::string>;       // nothing: the artist has none
    void find(const std::string& artist, ApiDone<Image> done);

private:
    std::shared_ptr<HttpClient> http_;
    std::shared_ptr<Executor> executor_;
    BoundedCache<std::string, Image> found_{200, 0};   // by the name in lower case
    LifeToken life_;
};

JL_COMPONENT_END
