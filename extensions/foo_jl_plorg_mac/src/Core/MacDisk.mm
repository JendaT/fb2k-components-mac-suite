//
//  MacDisk.mm
//  foo_plorg_mac
//

#include "MacDisk.h"

#include "Services.h"

namespace plorg_link JL_HIDDEN {

// Never destroyed: work on a background queue may outlast the statics at quit.
jl::Files &macFiles() {
    static jl::Files &files = *(new std::shared_ptr<jl::Files>(jl::makeFiles()))->get();
    return files;
}

} // namespace plorg_link
