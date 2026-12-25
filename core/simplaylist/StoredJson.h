//
//  StoredJson.h
//  foo_simplaylist_mac
//
//  Writing over a stored JSON document so that fields of a later version stay, in the same bytes whichever platform saves.
//

#pragma once

#include "common/Json.h"

JL_COMPONENT_BEGIN(simplaylist)

// A stored object with the known fields put over it, each in the place it had. Anything else stored starts as nothing.
Json overStored(const Json *stored, Json::Object known);

// Numbers in the form NSJSONSerialization, which wrote every document up to now, gives those it has read: 0.1 as
// 0.10000000000000001, 1.0 as 1, and one of more than 17 digits as a plain decimal. A number that was read keeps its text
// otherwise, and a save would change a document that nothing has changed.
Json numbersAsWritten(const Json &value);

JL_COMPONENT_END
