//
//  ShellQuit.cpp
//  foo_jl_shell
//

#include "fb2k/SdkServices.h"
#include "shell/fb2k/ShellContext.h"

JL_COMPONENT_BEGIN(shell)

namespace {

/// Runs what QuitState.h lists while foobar2000's services are still there.
class jl_shell_initquit : public initquit {
public:
    void on_init() override {}
    void on_quit() override {
        fb2kx::guarded("JL Shell: quit", [] { quitState().begin(); });
    }
};

FB2K_SERVICE_FACTORY(jl_shell_initquit);

}  // namespace

JL_COMPONENT_END
