#include "common/tests/Fakes.h"
#include "common/tests/FilesChecks.h"
// The fake against the checks of the real ones, so that a test with it means something. Its paths have "/" on both systems, so here only.
static const std::shared_ptr<jl::MemoryFiles> memory = std::make_shared<jl::MemoryFiles>();
const bool changesCase = true;
std::shared_ptr<jl::Files> newFiles() { return memory; }
std::string testFolder() { memory->addFolder("/t"); return "/t"; }
bool makeLink(const std::string& path, const std::string& target) { memory->addLink(path, target); return true; }
