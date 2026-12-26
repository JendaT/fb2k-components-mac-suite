//
//  OpenPathMarks.h
//  foo_simplaylist_mac
//
//  The open path's timers as core code writes them. They're empty, their arguments never evaluated, unless the build has
//  defined them before this: the component's probe build does, in its prefix header, from src/Core/OpenPathTimers.h, which
//  says what each event is. Only for .cpp files: a header with this in it could come before the probe's own.
//

#pragma once

#ifndef SPL_MARK
#define SPL_MARK(ev, ...)          ((void)0)
#define SPL_BEGIN(ev)              ((void)0)
#define SPL_END(ev, ...)           ((void)0)
#define SPL_SCOPE(ev)              ((void)0)
#define SPL_DETECTED_UPTO(n)       ((void)0)
#define SPL_CONSOLE_ASIDE()        ((void)0)
#define SPL_NOTE_GROUP_PREPARE(group) ((void)0)
#endif
