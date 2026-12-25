//
//  TraktorProcess.h
//  foo_plorg_mac
//
//  Telling Traktor from other processes.
//

#pragma once

#include <string>

namespace plorg_link {

// The executable of a Traktor application.
bool isTraktorExecutable(const std::string &path);

} // namespace plorg_link
