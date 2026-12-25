#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(biography)
// Whose a text or a picture is, as far as the source says. Empty: it doesn't.
struct Credit {
    std::string author, licence, licenceUrl, pageUrl;
    bool shortened = false;                                        // a text that is only a part of the one at pageUrl
    bool operator==(const Credit&) const = default;
};
JL_COMPONENT_END
