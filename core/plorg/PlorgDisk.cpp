//
//  PlorgDisk.cpp
//  foo_plorg
//

#include "plorg/PlorgDisk.h"

JL_COMPONENT_BEGIN(plorg)

std::string reasonOf(const Error &error) {
    const size_t end = error.message.rfind(": ");  // the last one: a path can hold it too
    return end == std::string::npos ? error.message : error.message.substr(end + 2);
}

JL_COMPONENT_END
