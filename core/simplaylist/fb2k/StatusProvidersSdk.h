//
//  StatusProvidersSdk.h
//
//  The status providers of other components (shared/jl_status_api.h), for StatusFlow.
//

#pragma once

#include "simplaylist/StatusFlow.h"

#include "../../../shared/jl_status_api.h"

#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

class StatusCallbackAdapter;

// Main thread. A provider's callback comes on any.
class StatusProvidersSdk final : public StatusProviders {
public:
    size_t find(std::function<void()> changed) override;
    bool line(size_t index, status::Line &out) override;
    std::vector<status::Item> items(size_t index) override;
    void takeBack() override;
    void forget() override;
    bool guarded(const char *what, const std::function<void()> &body) override;

private:
    std::vector<jl_status_provider::ptr> m_providers;  // in enumeration order, the order the line is chosen in (C2)
    StatusCallbackAdapter *m_adapter = nullptr;        // never freed
};

JL_COMPONENT_END
