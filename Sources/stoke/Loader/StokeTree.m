// The loader's screen reader, for `stoke tree` and `stoke wait --check`: it lists the accessibility elements on the
// screen from inside the app. Compiled into the loader dylib with StokeLoader.m.

#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>

static double enabledAt;
static double lastBundleAt;
static BOOL kitBundleLoaded;

static void StokeImageAdded(const struct mach_header *header, intptr_t slide) {
    Dl_info info;
    if (!dladdr(header, &info) || info.dli_fname == NULL || strstr(info.dli_fname, ".axbundle/") == NULL) return;
    lastBundleAt = CACurrentMediaTime();
    if (strstr(info.dli_fname, "/UIKit.axbundle/") != NULL) kitBundleLoaded = YES;
}

// SwiftUI builds its accessibility elements only while something asks for them. The automation switch is what UI test
// runners set; it is not public, and it stays set on the simulator after the app ends.
void StokeEnableAccessibility(void) {
    enabledAt = CACurrentMediaTime();
    _dyld_register_func_for_add_image(StokeImageAdded);
    void *library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LOCAL);
    if (library == NULL) return;
    void (*enable)(BOOL) = (void (*)(BOOL))dlsym(library, "_AXSSetAutomationEnabled");
    if (enable != NULL) enable(YES);
}

// Turning accessibility on makes the system load its accessibility bundles over the next seconds, and until the last
// is in a UIKit control such as a stepper can have no elements. No call says the load is over, so it counts as over
// once UIKit's own bundle has loaded and a second passed with no further one. The five seconds are only for a system
// that names the bundles differently: a busy computer is still loading them by then.
BOOL StokeAccessibilityReady(void) {
    double now = CACurrentMediaTime();
    return kitBundleLoaded ? now - lastBundleAt > 1 : now - enabledAt > 5;
}

static NSString *StokeRole(id element) {
    UIAccessibilityTraits traits = [element accessibilityTraits];
    if ([element isKindOfClass:UISwitch.class]) return @"switch";
    if ([element isKindOfClass:UITextField.class] || [element isKindOfClass:UITextView.class]) return @"textfield";
    if ([element isKindOfClass:UISlider.class]) return @"slider";
    if (traits & UIAccessibilityTraitKeyboardKey) return @"key";
    if (@available(iOS 17.0, *)) {
        if (traits & UIAccessibilityTraitToggleButton) return @"switch";
    }
    if (traits & UIAccessibilityTraitSearchField) return @"searchfield";
    if (traits & UIAccessibilityTraitAdjustable) return @"adjustable";
    if (traits & UIAccessibilityTraitLink) return @"link";
    if (traits & UIAccessibilityTraitButton) return @"button";
    if (traits & UIAccessibilityTraitHeader) return @"header";
    if (traits & UIAccessibilityTraitImage) return @"image";
    if (traits & UIAccessibilityTraitStaticText) return @"text";
    return @"element";
}

typedef struct {
    BOOL inBar;     // part of a navigation bar, tab bar or toolbar
    BOOL scrolls;   // inside a scroll view, so it can pass under a bar
} StokePlace;

static BOOL StokeIsUnseen(UIView *view) { return view.hidden || view.alpha < 0.01; }

static void StokeWalk(id node, StokePlace place, CGRect screen, NSHashTable *seen, NSMutableArray *out) {
    if (node == nil || [seen containsObject:node]) return;
    [seen addObject:node];
    if ([node isKindOfClass:UIView.class]) {
        UIView *view = node;
        if (StokeIsUnseen(view)) return;
        if ([view isKindOfClass:UINavigationBar.class] || [view isKindOfClass:UITabBar.class] ||
            [view isKindOfClass:UIToolbar.class]) {
            place.inBar = YES;
        }
        if ([view isKindOfClass:UIScrollView.class]) place.scrolls = YES;
    }
    if ([node accessibilityElementsHidden]) return;

    if ([node isAccessibilityElement]) {
        CGRect frame = [node accessibilityFrame];
        if (CGRectIsEmpty(CGRectIntersection(frame, screen))) return;
        NSString *identifier = [node respondsToSelector:@selector(accessibilityIdentifier)]
            ? [node accessibilityIdentifier]
            : nil;
        NSString *label = [node accessibilityLabel];
        // VoiceOver reads an unlabeled text field by its placeholder.
        if (label.length == 0 && [node isKindOfClass:UITextField.class]) label = [(UITextField *)node placeholder];
        [out addObject:@{
            @"role" : StokeRole(node),
            @"label" : label ?: @"",
            @"identifier" : identifier ?: @"",
            @"x" : @(frame.origin.x),
            @"y" : @(frame.origin.y),
            @"width" : @(frame.size.width),
            @"height" : @(frame.size.height),
            @"inBar" : @(place.inBar),
            @"scrolls" : @(place.scrolls),
        }];
        return;
    }

    NSArray *children = [node accessibilityElements];
    if (children == nil) {
        NSInteger count = [node accessibilityElementCount];
        if (count != NSNotFound && count > 0) {
            NSMutableArray *found = [NSMutableArray arrayWithCapacity:count];
            for (NSInteger index = 0; index < count; index++) {
                id child = [node accessibilityElementAtIndex:index];
                if (child != nil) [found addObject:child];
            }
            children = found;
        } else if ([node isKindOfClass:UIView.class]) {
            children = [(UIView *)node subviews];
        }
    }
    // A modal view hides what lies under it from assistive technology. What lies over it stays: a sheet's dimming
    // layer is modal, and the sheet's content sits above it. One that nobody sees, such as an overlay faded out to an
    // alpha of 0, hides nothing.
    for (NSInteger index = (NSInteger)children.count - 1; index > 0; index--) {
        id child = children[index];
        if ([child isKindOfClass:UIView.class] && [child accessibilityViewIsModal] && !StokeIsUnseen(child)) {
            children = [children subarrayWithRange:NSMakeRange(index, children.count - index)];
            break;
        }
    }
    for (id child in children) StokeWalk(child, place, screen, seen, out);
}

NSArray<NSDictionary *> *StokeScreenElements(UIWindowScene *scene, UIWindow *excluded) {
    NSMutableArray *out = [NSMutableArray array];
    NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    if (scene == nil) return out;
    CGRect screen = scene.screen.bounds;
    for (UIWindow *window in scene.windows) {
        if (window == excluded || window.hidden) continue;
        StokeWalk(window, (StokePlace){NO, NO}, screen, seen, out);
    }
    return out;
}
