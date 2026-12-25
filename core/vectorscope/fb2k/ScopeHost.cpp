#include "vectorscope/fb2k/ScopeHost.h"

JL_COMPONENT_BEGIN(vectorscope)

ScopeHost::ScopeHost() : settings_(fb2kx::makeSettingsStore()) {}
ScopeHost& ScopeHost::shared() {
    static ScopeHost one;
    return one;
}

JL_COMPONENT_END
