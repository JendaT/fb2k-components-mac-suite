//
//  JLComponentInstallerUnit.mm
//  foo_simplaylist_mac
//
//  Compiles the suite's shared component installer (shared/jl_dependency, docs/jl-dependency.md step 2) into this
//  component, under hidden visibility (p9-design N10): the system headers it uses come first, so only its own
//  declarations are hidden.
//

#include "JLDependencyPrefix.h"

#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cerrno>
#include <cstdint>
#include <cstdlib>
#include <fcntl.h>
#include <sstream>
#include <string>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

#pragma GCC visibility push(hidden)
#include "../../../../shared/jl_dependency/JLComponentInstaller.mm"
#pragma GCC visibility pop
