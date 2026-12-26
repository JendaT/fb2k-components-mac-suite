#include "Bridge.h"
#include "Services.h"
#include <algorithm>
JL_BEGIN
namespace {

// Not the normal form D: it leaves some letters alone, such as U+212B. It raises an exception for a NUL, which Files and
// Processes refuse themselves.
std::string decomposed(const std::string& s) {
    if (std::ranges::all_of(s, [](char c) { return c > 0; }) || s.find('\0') != std::string::npos) return s;
    @autoreleasepool {
        NSString* made = nsOrNil(s);
        return made.length > 0 ? made.fileSystemRepresentation : s;
    }
}

class DecomposingFiles final : public Files {
public:
    explicit DecomposingFiles(std::shared_ptr<Files> files) : files_(std::move(files)) {}

    Result<Bytes> read(const std::string& p, std::uint64_t limit) override { return files_->read(decomposed(p), limit); }
    Result<Bytes> readRange(const std::string& p, std::uint64_t offset, std::size_t length) override { return files_->readRange(decomposed(p), offset, length); }
    Status write(const std::string& p, ByteView data, const WriteOptions& o) override { return files_->write(decomposed(p), data, o); }
    Status append(const std::string& p, ByteView data) override { return files_->append(decomposed(p), data); }
    Status writeAt(const std::string& p, std::uint64_t offset, ByteView data) override { return files_->writeAt(decomposed(p), offset, data); }
    Result<FileInfo> stat(const std::string& p, bool follow) override { return files_->stat(decomposed(p), follow); }
    Result<std::string> linkTarget(const std::string& p) override { return files_->linkTarget(decomposed(p)); }
    Result<std::vector<FolderEntry>> list(const std::string& p) override { return files_->list(decomposed(p)); }
    Status visit(const std::string& p, const std::function<bool(const std::string&, FileInfo::Type)>& each) override { return files_->visit(decomposed(p), each); }
    bool isExecutable(const std::string& p) override { return files_->isExecutable(decomposed(p)); }
    Status makeFolder(const std::string& p, bool parents, bool isPrivate) override { return files_->makeFolder(decomposed(p), parents, isPrivate); }
    Status rename(const std::string& from, const std::string& to, bool replace) override { return files_->rename(decomposed(from), decomposed(to), replace); }
    Status replaceFile(const std::string& from, const std::string& to) override { return files_->replaceFile(decomposed(from), decomposed(to)); }
    Status copy(const std::string& from, const std::string& to) override { return files_->copy(decomposed(from), decomposed(to)); }
    Status remove(const std::string& p) override { return files_->remove(decomposed(p)); }
    Status removeTree(const std::string& p) override { return files_->removeTree(decomposed(p)); }
    Status setModified(const std::string& p, WallTime t) override { return files_->setModified(decomposed(p), t); }
    Result<std::uint64_t> freeSpace(const std::string& p) override { return files_->freeSpace(decomposed(p)); }
    Result<std::string> realPath(const std::string& p) override { return files_->realPath(decomposed(p)); }

private:
    const std::shared_ptr<Files> files_;
};

class DecomposingProcesses final : public Processes {
public:
    explicit DecomposingProcesses(std::shared_ptr<Processes> processes) : processes_(std::move(processes)) {}

    Result<std::shared_ptr<RunningProcess>> start(ProcessSpec spec, std::function<void(ProcessResult)> done) override {
        for (std::string& argument : spec.arguments) argument = decomposed(argument);
        return processes_->start(std::move(spec), std::move(done));
    }
    bool isAlive(ProcessId id) override { return processes_->isAlive(id); }
    std::optional<std::string> findProgram(std::string_view name) override { return processes_->findProgram(name); }

private:
    const std::shared_ptr<Processes> processes_;
};

}

std::shared_ptr<Files> decomposing(std::shared_ptr<Files> files) { return std::make_shared<DecomposingFiles>(std::move(files)); }
std::shared_ptr<Processes> decomposing(std::shared_ptr<Processes> processes) { return std::make_shared<DecomposingProcesses>(std::move(processes)); }
JL_END
