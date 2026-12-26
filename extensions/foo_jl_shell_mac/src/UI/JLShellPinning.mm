//
//  JLShellPinning.mm
//  foo_jl_shell
//
//  The view helpers of JLShellHost.h, apart from the SDK so that the tests
//  of the views can link them.
//

#import "JLShellHost.h"

void JLShellMakeFlexible(NSView* view) {
    [view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    [view setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view setContentCompressionResistancePriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
}

void JLShellPinEdges(NSView* view, NSView* target) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    NSArray<NSLayoutConstraint*>* edges = @[
        [view.leadingAnchor constraintEqualToAnchor:target.leadingAnchor],
        [view.trailingAnchor constraintEqualToAnchor:target.trailingAnchor],
        [view.topAnchor constraintEqualToAnchor:target.topAnchor],
        [view.bottomAnchor constraintEqualToAnchor:target.bottomAnchor],
    ];
    for (NSLayoutConstraint* constraint in edges) constraint.priority = 999;
    [NSLayoutConstraint activateConstraints:edges];
}

void JLShellPinView(NSView* view, NSView* container) {
    if (view.superview != container) [container addSubview:view];
    JLShellPinEdges(view, container);
}
