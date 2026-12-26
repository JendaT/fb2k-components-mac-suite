// The folder of run files, in memory.
#pragma once
#include <map>
#include <set>
#include <string>
#include <vector>

#include "intake/IntakeExecuteTracker.h"

// One folder with files, and with others that are no files (folders, links).
struct RunFilesFake final : jl::intake::RunFileAccess {
    explicit RunFilesFake(std::string prefix = "/cache/") : folder(std::move(prefix)) {}

    std::string folder;
    std::map<std::string, std::string> files;
    std::set<std::string> others;
    std::string listError, writeError;
    std::vector<std::string> asked;  // isFile and remove

    void put(const std::string &name, const std::string &text) { files[folder + name] = text; }
    bool has(const std::string &name) const { return files.count(folder + name) != 0; }

    bool list(const std::string &, std::vector<std::string> &names, std::string &error) override {
        error = listError;
        if (!error.empty()) return false;
        // Last name first: the order of a folder says nothing.
        for (auto it = files.rbegin(); it != files.rend(); ++it) names.push_back(it->first.substr(folder.size()));
        for (const std::string &path : others) names.push_back(path.substr(folder.size()));
        return true;
    }
    bool exists(const std::string &path) override { return files.count(path) != 0 || others.count(path) != 0; }
    bool isFile(const std::string &path) override {
        asked.push_back(path);
        return files.count(path) != 0;
    }
    bool read(const std::string &path, size_t cap, std::string &text, std::string &error) override {
        text.clear();
        const auto it = files.find(path);
        if (it == files.end()) error = "cannot open";
        else if (it->second.size() > cap) error = "larger than " + std::to_string(cap) + " bytes";
        else text = it->second;
        return it != files.end() && it->second.size() <= cap;
    }
    bool replace(const std::string &dir, const std::string &path, const std::string &temp, const std::string &text,
                 std::string &error) override {
        asked = {dir, path, temp};
        error = writeError;
        if (error.empty()) files[path] = text;
        return error.empty();
    }
    bool remove(const std::string &path) override {
        asked.push_back(path);
        return files.erase(path) != 0;
    }
};
