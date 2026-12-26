//
//  SharedList.h
//  foo_simplaylist_mac
//
//  A list nobody changes once it's made, so a copy of it is a pointer. A layout's lists are these: an edit that leaves one
//  of them as it was hands on the same list, and whoever kept something by it can tell with same() that nothing in it
//  changed, without reading it.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <initializer_list>
#include <memory>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

template <class T>
class SharedList {
public:
    using value_type = T;
    using const_iterator = typename std::vector<T>::const_iterator;

    SharedList() = default;
    SharedList(std::vector<T> values) {
        if (!values.empty()) m_values = std::make_shared<const std::vector<T>>(std::move(values));
    }
    SharedList(std::initializer_list<T> values) : SharedList(std::vector<T>(values)) {}

    const std::vector<T> &values() const { return m_values ? *m_values : none(); }
    size_t size() const { return m_values ? m_values->size() : 0; }
    bool empty() const { return !m_values; }
    const T &operator[](size_t i) const { return (*m_values)[i]; }
    const T &front() const { return m_values->front(); }
    const T &back() const { return m_values->back(); }
    const_iterator begin() const { return values().begin(); }
    const_iterator end() const { return values().end(); }

    const std::shared_ptr<const std::vector<T>> &shared() const { return m_values; }  // null when there's nothing in it

    // The same list, not only an equal one. Two empty ones always are.
    bool same(const SharedList &other) const { return m_values == other.m_values; }
    friend bool operator==(const SharedList &a, const SharedList &b) { return a.same(b) || a.values() == b.values(); }

private:
    static const std::vector<T> &none() {
        static const std::vector<T> empty;
        return empty;
    }

    std::shared_ptr<const std::vector<T>> m_values;  // null when there's nothing in it
};

JL_COMPONENT_END
