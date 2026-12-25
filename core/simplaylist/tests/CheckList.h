//
//  CheckList.h
//  foo_simplaylist_mac
//
//  A check of a whole list, which prints both when they differ.
//

#pragma once

#include "TestHarness.h"

#include <cstdint>
#include <string>
#include <type_traits>
#include <vector>

template <class List>
std::string listText(const List &list) {
    std::string text = "{";
    for (const auto &value : list) {
        if (text.size() > 1) text += ", ";
        if constexpr (std::is_arithmetic_v<std::decay_t<decltype(value)>>) {
            char number[40];
            std::snprintf(number, sizeof number, "%.17g", (double)value);
            text += number;
        } else {
            text += '"' + value + '"';
        }
    }
    return text + "}";
}

template <class List>
void checkListImpl(const char *file, int line, const List &got, const std::vector<typename List::value_type> &want,
                   const char *what) {
    g_checks++;
    if (std::vector<typename List::value_type>(got.begin(), got.end()) != want) {
        FAIL_AT(file, line, "%s: got %s, expected %s", what, listText(got).c_str(), listText(want).c_str());
    }
}

template <class List, class Other>
    requires(!std::is_same_v<Other, std::vector<typename List::value_type>>)
void checkListImpl(const char *file, int line, const List &got, const Other &want, const char *what) {
    checkListImpl(file, line, got, std::vector<typename List::value_type>(want.begin(), want.end()), what);
}

// Variadic because a braced list holds bare commas, which the preprocessor would split.
#define checkList(...) checkListImpl(__FILE__, __LINE__, __VA_ARGS__)
