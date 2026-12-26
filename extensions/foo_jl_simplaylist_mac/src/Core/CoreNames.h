//
//  CoreNames.h
//  foo_simplaylist_mac
//
//  The names of core/simplaylist, whose namespace is jl::simplaylist, as the component's own code writes them. Include it
//  after any header of core/simplaylist.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)
namespace art {}
namespace find {}
namespace BrowserLinks {}
namespace LocalGroups {}
namespace LocalQuery {}
namespace SearchNavigation {}
namespace SearchRowVerbs {}
namespace SearchSession {}
namespace SourceRelations {}
namespace TagEdit {}
namespace TagValues {}
namespace search {}
namespace simplaylist_config {}
JL_COMPONENT_END

using namespace jl::simplaylist;

namespace simplaylist {
using namespace jl::simplaylist;
// The component has namespaces of these names too, which would hide core's.
namespace art {
using namespace jl::simplaylist::art;
}
namespace find {
using namespace jl::simplaylist::find;
}
namespace search {
using namespace jl::simplaylist::search;
}
}  // namespace simplaylist

namespace BrowserLinks = jl::simplaylist::BrowserLinks;
namespace LocalGroups = jl::simplaylist::LocalGroups;
namespace LocalQuery = jl::simplaylist::LocalQuery;
namespace SearchNavigation = jl::simplaylist::SearchNavigation;
namespace SearchRowVerbs = jl::simplaylist::SearchRowVerbs;
namespace SearchSession = jl::simplaylist::SearchSession;
namespace SourceRelations = jl::simplaylist::SourceRelations;
namespace TagEdit = jl::simplaylist::TagEdit;
namespace TagValues = jl::simplaylist::TagValues;
namespace simplaylist_config = jl::simplaylist::simplaylist_config;
