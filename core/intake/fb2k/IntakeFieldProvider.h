//
//  IntakeFieldProvider.h
//  foo_jl_intake
//
//  The title-formatting fields %intake_status%, %intake_target% and
//  %intake_collection% (B13 item 4; doc 04 "Title-formatting fields"): a
//  metadb_display_field_provider_v2 (IntakeFieldProvider.cpp) on the
//  session's IntakeFieldPublisher, which holds the values and decides when
//  the hosts refresh. These are the entry points the component's service and
//  the decorator provider drive it with; each does what the publisher's
//  function of that name says.
//
//  process_field (any thread, many at once, inside a metadb lock it must
//  not take itself) makes no foobar2000 call but the handle's get_path().
//  process_field and process_field_v2 answer alike.
//

#pragma once

#include <memory>

#include "common/Base.h"
#include "intake/IntakeView.h"

JL_COMPONENT_BEGIN(intake)

// Main thread, on_init. Until then the fields have no value, and the functions
// below do nothing.
void fieldsStart();

// Any thread (the loader's lane).
void fieldsPublishView(std::shared_ptr<const IntakeView> view);

// Main thread. `why`: "mount change", "refresh".
void fieldsReseedVolumes(const char *why);

// Any thread (decorate).
void fieldsNoteNativePath(const char *itemPath, const char *native);

// Main thread, on_quit.
void fieldsShutdown();

JL_COMPONENT_END
