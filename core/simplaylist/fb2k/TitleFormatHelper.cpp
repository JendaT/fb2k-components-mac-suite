//
//  TitleFormatHelper.cpp
//  foo_simplaylist_mac
//

#include "TitleFormatHelper.h"

JL_COMPONENT_BEGIN(simplaylist)

std::unordered_map<std::string, titleformat_object::ptr> &TitleFormatHelper::s_cache = *new std::unordered_map<std::string, titleformat_object::ptr>;
std::mutex &TitleFormatHelper::s_cacheMutex = *new std::mutex;

JL_COMPONENT_END
