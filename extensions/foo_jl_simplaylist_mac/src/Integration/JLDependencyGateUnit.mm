//
//  JLDependencyGateUnit.mm
//  foo_simplaylist_mac
//
//  Compiles the suite's shared dependency gate (shared/jl_dependency, docs/jl-dependency.md step 2) into this component,
//  under hidden visibility (p9-design N10): the SDK and the system headers it uses come first, so only its own
//  declarations are hidden.
//

#include "../fb2k_sdk.h"
#include "JLDependencyPrefix.h"

#import <Cocoa/Cocoa.h>
#import <CommonCrypto/CommonDigest.h>

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <ctime>
#include <spawn.h>
#include <sstream>
#include <string>
#include <unistd.h>
#include <vector>

#pragma GCC visibility push(hidden)
#include "../../../../shared/jl_dependency/JLDependencyGate.mm"
#pragma GCC visibility pop
