//
//  ConfigStore.cpp
//  foo_simplaylist_mac
//

#include "ConfigStore.h"

JL_COMPONENT_BEGIN(simplaylist)
namespace simplaylist_config {

ConfigIO configIO() {
    ConfigIO io;
    io.read = [](const char* key, std::string& out) { return readConfigString(key, out); };
    io.write = [](const char* key, const std::string& value) { return setConfigStringChecked(key, value.c_str()); };
    io.readInt = [](const char* key, std::int64_t fallback) { return getConfigInt(key, fallback); };
    io.writeIntConfirmed = [](const char* key, std::int64_t value) { return setConfigIntConfirmed(key, value); };
    io.log = [](const std::string& line) { FB2K_console_formatter() << "[SimPlaylist] " << line.c_str(); };
    return io;
}

}  // namespace simplaylist_config
JL_COMPONENT_END
