//
//  ListColumns.h
//  foo_plorg_mac
//
//  The columns of a list in a dialog.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "plorg/LinkModel.h"

#include <span>

inline void addColumns(NSTableView *table, std::span<const jl::plorg::ListColumn> columns) {
    using Sizing = jl::plorg::ListColumn::Sizing;
    for (const auto &c : columns) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@(c.id)];
        column.title = @(c.title);
        column.width = c.width;
        column.minWidth = c.minWidth;
        if (c.sizing == Sizing::User) column.resizingMask = NSTableColumnUserResizingMask;
        if (c.sizing == Sizing::Fixed) column.resizingMask = NSTableColumnNoResizing;
        [table addTableColumn:column];
    }
}
