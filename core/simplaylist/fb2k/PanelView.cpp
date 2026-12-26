//
//  PanelView.cpp
//  foo_simplaylist_mac
//
//  Compiles the border on both platforms, whichever of its sides a build has.
//

#include "PanelView.h"

#include <type_traits>

JL_COMPONENT_BEGIN(simplaylist)

static_assert(std::is_abstract_v<PanelView> && std::is_abstract_v<PanelInput> && std::is_abstract_v<PanelDrop>);
static_assert(std::is_copy_constructible_v<PanelDragContent> && std::is_copy_constructible_v<PanelMenu> && std::is_copy_constructible_v<PanelLook>);

JL_COMPONENT_END
