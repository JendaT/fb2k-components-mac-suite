#pragma once
#include "common/Base.h"
JL_COMPONENT_BEGIN(biography)
// The names of the files that are kept: they mustn't change. The url as NSURL's absoluteString.
std::string imageFileName(std::string_view url, bool thumbnail);
std::string galleryFileName(std::string_view artistName);          // the same without regard to case and space around the name
JL_COMPONENT_END
