//
//  HostElements.h
//  foo_jl_shell
//
//  How the shell finds the elements it hosts: by the name a layout uses,
//  among everything registered with foobar2000, in the order foobar2000
//  lists it. The first that answers to a name counts. Names compare byte by
//  byte. The platform supplies the list.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(shell)

/// One registered element. Its component answers, so any call may throw.
struct HostElement {
    virtual ~HostElement() = default;
    virtual bool answersTo(const std::string& layoutName) = 0;
    virtual bool isShell() = 0;
    virtual std::string identity() = 0;     // the element's GUID as text
    virtual std::string displayName() = 0;  // "" for none
};

struct HostElements {
    virtual ~HostElements() = default;
    /// Until `visit` returns false.
    virtual void each(const std::function<bool(HostElement&)>& visit) = 0;
};

/// Some element other than the shell itself answers to `name`: a slot asking
/// for it would host something.
bool elementResolves(HostElements& elements, const std::string& name);

/// What `name` stands for, so that a component's aliases count as one
/// element: the identity of the one elementResolves finds; "" for none.
std::string elementIdentity(HostElements& elements, const std::string& name);

/// The name for users of the element that answers to `name`, the shell
/// included; "" when nothing does or it has none.
std::string elementDisplayName(HostElements& elements, const std::string& name);

/// Calls `make` with the first element that answers to `name`; `make`
/// instantiates it and says whether it gave a view. Returns "" for success,
/// else the reason that the empty slot and the log show. A std::exception
/// from the element is such a reason; what isn't one goes through.
std::string hostElement(HostElements& elements, const std::string& name, const std::function<bool(HostElement&)>& make);

/// Diagnostics (meter=1), one string per log line: every element by its name
/// for users, put in order by `sort`; then which known layout names, the
/// core's own panes included, resolve to one.
std::vector<std::string> elementCensus(HostElements& elements, const std::function<void(std::vector<std::string>&)>& sort);

JL_COMPONENT_END
