#include "common/tests/Fakes.h"
#include "common/tests/FilesChecks.h"
// The fake against the checks of the real ones, so that a test with it means something.
static const std::shared_ptr<jl::MemoryFiles> memory = std::make_shared<jl::MemoryFiles>();
const bool changesCase = true;
std::shared_ptr<jl::Files> newFiles() { return memory; }
std::string testFolder() {
    const std::string folder = jl::path::kNative == jl::path::Style::Windows ? "C:\\t" : "/t";
    memory->addFolder(folder);
    return folder;
}
bool makeLink(const std::string& path, const std::string& target) { memory->addLink(path, target); return true; }
void makeReadOnly(const std::string& path) { memory->setInfo(path, [](jl::FileInfo& i) { i.readOnly = true; }); }
