// The app of R8.py: it shows the screen that `screen.json` in its folder describes, in the words of UIKit, to the
// loader linked into it. It draws nothing. `stoke-source-id` lies beside the executable, as in an app.
//
// `frames` in the same folder holds the frames back while it is there, and says how many of the loader's waits stand.

// R8.sh has the loader's dlopen call this program's own, below.
#undef dlopen
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <fcntl.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <sys/stat.h>

NSNotificationName const UISceneDidActivateNotification = @"UISceneDidActivateNotification";
static NSString *folder;
static BOOL isLoading;
// Set where the case is about the first read after a launch: the system's accessibility bundles come late, and until
// the last is in, controls have no elements.
static BOOL awaitsBundles;
static UIWindow *pill;

static NSDictionary *StandinScreen(void) {
    NSData *data = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"screen.json"]];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : @{};
}

// The loader turns accessibility on through this library. Here that would do so for the whole Mac.
void *standin_dlopen(const char *path, int mode) {
    return strncmp(path, "/usr/", 5) == 0 ? NULL : dlopen(path, mode);
}

double CACurrentMediaTime(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }

#pragma mark - Frames

@implementation CADisplayLink {
    id target;
    SEL selector;
}
static NSMutableArray<CADisplayLink *> *links;

+ (void)initialize { links = [NSMutableArray array]; }
+ (instancetype)displayLinkWithTarget:(id)target selector:(SEL)selector {
    CADisplayLink *link = [CADisplayLink new];
    link->target = target;
    link->selector = selector;
    return link;
}
- (void)addToRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode { [links addObject:self]; }
- (void)invalidate { [links removeObject:self]; }

+ (void)drawFrame {
    // Opened without O_CREAT: R8.py deletes the file to let the frames go on, and a write that made it again would hold
    // them for good.
    int held = open([folder stringByAppendingPathComponent:@"frames"].fileSystemRepresentation, O_WRONLY | O_TRUNC);
    if (held >= 0) {
        dprintf(held, "%lu", (unsigned long)links.count);
        close(held);
        return;
    }
    for (CADisplayLink *link in [links copy]) {
        ((void (*)(id, SEL, CADisplayLink *))objc_msgSend)(link->target, link->selector, link);
    }
}
@end

#pragma mark - Views

@implementation NSObject (UIAccessibility)
#define KEPT(type, name, setter, box, unbox) \
    - (type)name { return [objc_getAssociatedObject(self, @selector(name)) unbox]; } \
    - (void)setter:(type)value { objc_setAssociatedObject(self, @selector(name), box, OBJC_ASSOCIATION_RETAIN); }
KEPT(BOOL, isAccessibilityElement, setIsAccessibilityElement, @(value), boolValue)
KEPT(BOOL, accessibilityElementsHidden, setAccessibilityElementsHidden, @(value), boolValue)
KEPT(BOOL, accessibilityViewIsModal, setAccessibilityViewIsModal, @(value), boolValue)
KEPT(UIAccessibilityTraits, accessibilityTraits, setAccessibilityTraits, @(value), unsignedLongLongValue)
KEPT(CGRect, accessibilityFrame, setAccessibilityFrame, [NSValue valueWithRect:value], rectValue)
KEPT(NSString *, accessibilityLabel, setAccessibilityLabel, value, self)
KEPT(NSArray *, accessibilityElements, setAccessibilityElements, value, self)

// What a container answers that hands its elements out one by one.
static char countedKey;
- (NSInteger)accessibilityElementCount {
    NSArray *counted = objc_getAssociatedObject(self, &countedKey);
    return counted ? (NSInteger)counted.count : NSNotFound;
}
- (id)accessibilityElementAtIndex:(NSInteger)index { return objc_getAssociatedObject(self, &countedKey)[index]; }
@end

@implementation UIAccessibilityElement
@end
@implementation CALayer
@end
@implementation UIFont
+ (UIFont *)monospacedDigitSystemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight { return [UIFont new]; }
@end
@implementation UIColor
+ (UIColor *)clearColor { return [UIColor new]; }
+ (UIColor *)whiteColor { return [UIColor new]; }
+ (UIColor *)systemRedColor { return [UIColor new]; }
+ (UIColor *)systemOrangeColor { return [UIColor new]; }
+ (UIColor *)systemGreenColor { return [UIColor new]; }
+ (UIColor *)systemGrayColor { return [UIColor new]; }
@end

@implementation UIView {
    NSMutableArray<UIView *> *held;
}
- (instancetype)init {
    self = [super init];
    _alpha = 1;
    held = [NSMutableArray array];
    return self;
}
- (NSArray<UIView *> *)subviews { return held; }
- (void)addSubview:(UIView *)view { [held addObject:view]; }
- (CGSize)sizeThatFits:(CGSize)size { return CGSizeMake(80, 20); }
@end
@implementation UINavigationBar
@end
@implementation UITabBar
@end
@implementation UIToolbar
@end
@implementation UIScrollView
@end
@implementation UISwitch
@end
@implementation UISlider
@end
@implementation UITextView
@end
@implementation UITextField
@end
@implementation UILabel
@end

/// Makes a view or an element from its description, with what it holds.
static id StandinView(NSDictionary *described) {
    id node = [NSClassFromString(described[@"class"]) new];
    [node setValuesForKeysWithDictionary:described[@"values"]];
    NSArray<NSNumber *> *frame = described[@"frame"];
    if (frame != nil && !awaitsBundles) {
        [node setIsAccessibilityElement:YES];
        [node setAccessibilityFrame:CGRectMake(frame[0].doubleValue, frame[1].doubleValue, frame[2].doubleValue, frame[3].doubleValue)];
    }
    NSMutableArray *children = [NSMutableArray array];
    for (NSDictionary *child in described[@"children"]) [children addObject:StandinView(child)];
    if ([described[@"holds"] isEqualToString:@"listed"]) {
        [node setAccessibilityElements:children];
    } else if ([described[@"holds"] isEqualToString:@"counted"]) {
        objc_setAssociatedObject(node, &countedKey, children, OBJC_ASSOCIATION_RETAIN);
    } else {
        for (UIView *child in children) [node addSubview:child];
    }
    return node;
}

#pragma mark - The scene

@implementation UIScreen
- (CGRect)bounds { return CGRectMake(0, 0, 393, 852); }
@end

@implementation UIScene
- (UISceneActivationState)activationState {
    return [StandinScreen()[@"inactive"] boolValue] ? UISceneActivationStateBackground : UISceneActivationStateForegroundActive;
}
@end

@implementation UIWindowScene
- (UIScreen *)screen { return [UIScreen new]; }
- (UIScreen *)coordinateSpace { return [UIScreen new]; }
- (NSArray<UIWindow *> *)windows {
    NSDictionary *screen = StandinScreen();
    // The loader writes the screen's elements right after this, and nobody may then read them.
    umask([screen[@"unreadable"] boolValue] ? 0777 : 022);
    NSMutableArray *windows = [NSMutableArray array];
    // The hook takes the content of every window down for a load.
    for (NSDictionary *window in screen[@"windows"]) [windows addObject:isLoading ? [UIWindow new] : StandinView(window)];
    if (pill != nil) [windows addObject:pill];
    return windows;
}
@end

@implementation UIWindow
- (instancetype)initWithWindowScene:(UIWindowScene *)scene {
    self = [self init];
    _windowScene = scene;
    pill = self;
    return self;
}
@end

@implementation UIApplication
+ (UIApplication *)sharedApplication { return [UIApplication new]; }
- (NSSet<UIScene *> *)connectedScenes { return [NSSet setWithObject:[UIWindowScene new]]; }
@end

int main(int count, char **arguments) {
    @autoreleasepool {
        folder = @(arguments[1]);
        NSString *bundles = [@(arguments[0]) stringByDeletingLastPathComponent];
        void (^load)(NSString *) = ^(NSString *name) {
            if (dlopen([bundles stringByAppendingPathComponent:name].fileSystemRepresentation, RTLD_NOW) == NULL) abort();
        };
        awaitsBundles = count > 2;
        if (awaitsBundles) {
            [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:NO block:^(NSTimer *timer) { load(@"UIKit.axbundle/UIKit"); }];
            [NSTimer scheduledTimerWithTimeInterval:1.2 repeats:NO block:^(NSTimer *timer) {
                load(@"Last.axbundle/Last");
                awaitsBundles = NO;
            }];
        } else {
            load(@"UIKit.axbundle/UIKit");
        }
        NSString *redraw = NSProcessInfo.processInfo.environment[@"STOKE_REDRAW_NOTIFICATION"];
        [NSNotificationCenter.defaultCenter addObserverForName:redraw object:nil queue:nil usingBlock:^(NSNotification *note) {
            isLoading = [note.userInfo[@"phase"] isEqualToString:@"unload"];
        }];
        [NSTimer scheduledTimerWithTimeInterval:0.005 repeats:YES block:^(NSTimer *timer) { [CADisplayLink drawFrame]; }];
        [NSNotificationCenter.defaultCenter postNotificationName:UISceneDidActivateNotification object:nil];
        [NSRunLoop.mainRunLoop run];
    }
}
