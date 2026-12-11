// stoke's loader. `stoke start` compiles this file for the simulator and inserts the library into the app at launch
// with SIMCTL_CHILD_DYLD_INSERT_LIBRARIES, so no app target ever links it and a normal build cannot carry it.
//
// It reads two variables from the launch environment: STOKE_SESSION, the session folder on the Mac, and
// STOKE_REDRAW_NOTIFICATION, the notification the app's hook observes. Without STOKE_SESSION it does nothing.
//
// Session folder, shared with the CLI (the simulator sees the Mac's file system):
//   drop/gen-<N>.bundle  one bundle per generation, renamed into place whole by the CLI
//   drop/gen-<N>.json    written before the bundle: the edited file and the views it replaces
//   control.json         pill state the CLI knows (compile error, refused edit, back to the running code), pill
//                        visibility for `shot`, and a request for the screen's elements
//   tree.json            the screen's accessibility elements, written for the last request
//   events.jsonl         one JSON object per line; the loader writes ready, reloaded, rebuild, pill-hidden and tree
//
// Everything runs on the main queue, so the state below needs no lock.

#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/time.h>
#include <unistd.h>

// StokeTree.m
void StokeEnableAccessibility(void);
BOOL StokeAccessibilityReady(void);
NSArray<NSDictionary *> *StokeScreenElements(UIWindowScene *scene, UIWindow *excluded);

static NSString *sessionPath;
static NSString *redrawName;
static NSInteger loadedGeneration;   // highest generation tried, loaded or not; a failed load is never retried
static NSInteger goodGeneration;     // highest generation that loaded, which the app runs
static NSInteger appliedStateSeq = -1;
static NSInteger appliedPillSeq = -1;
static NSInteger appliedTreeSeq;     // control.json starts at 0, which asks for nothing
static dispatch_source_t dropWatch;
static dispatch_source_t sessionWatch;
static UIWindow *pillWindow;
static UILabel *pillLabel;
static BOOL pillWanted = YES;

static double StokeNow(void) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (double)tv.tv_sec + (double)tv.tv_usec / 1e6;
}

// One write() per line with O_APPEND, so lines from the loader and the CLI never interleave.
static void StokeAppendEvent(NSDictionary *fields) {
    NSMutableDictionary *event = [fields mutableCopy];
    event[@"t"] = @(StokeNow());
    NSJSONWritingOptions options = NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes;
    NSData *json = [NSJSONSerialization dataWithJSONObject:event options:options error:nil];
    if (json == nil) return;
    NSMutableData *line = [json mutableCopy];
    [line appendBytes:"\n" length:1];
    NSString *path = [sessionPath stringByAppendingPathComponent:@"events.jsonl"];
    int fd = open(path.fileSystemRepresentation, O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (fd < 0) return;
    write(fd, line.bytes, line.length);
    close(fd);
}

// Runs a block once the screen has shown `count` more frames, so an event written from it means the redraw or the
// hidden pill is already on screen and a screenshot taken after reading the event shows it.
@interface StokeFrameWaiter : NSObject
@property(nonatomic) NSInteger remaining;
@property(nonatomic, copy) void (^done)(void);
@property(nonatomic, strong) CADisplayLink *link;
@end

@implementation StokeFrameWaiter
+ (void)afterFrames:(NSInteger)count run:(void (^)(void))done {
    StokeFrameWaiter *waiter = [StokeFrameWaiter new];
    waiter.remaining = count;
    waiter.done = done;
    waiter.link = [CADisplayLink displayLinkWithTarget:waiter selector:@selector(tick:)];
    [waiter.link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)tick:(CADisplayLink *)link {
    if (--self.remaining > 0) return;
    [link invalidate];  // the run loop's reference to the link was the only one keeping this waiter alive
    self.done();
}
@end

#pragma mark - Status pill

static UIWindowScene *StokeActiveScene(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class] && scene.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)scene;
        }
    }
    return nil;
}

// The pill's window is only as large as the pill and takes no touches, so the app below works as before and the
// app's own windows keep deciding the status bar.
static void StokeLayoutPill(void) {
    if (pillWindow == nil) return;
    UIWindowScene *scene = pillWindow.windowScene;
    CGRect bounds = scene.coordinateSpace.bounds;
    UIEdgeInsets safe = UIEdgeInsetsZero;
    for (UIWindow *window in scene.windows) {
        if (window != pillWindow && window.isKeyWindow) safe = window.safeAreaInsets;
    }
    CGSize text = [pillLabel sizeThatFits:CGSizeMake(bounds.size.width - 32, 28)];
    CGFloat width = MIN(text.width + 24, bounds.size.width - 32);
    CGFloat height = 28;
    pillWindow.frame = CGRectMake((bounds.size.width - width) / 2, bounds.size.height - safe.bottom - 8 - height, width, height);
    pillLabel.frame = CGRectMake(0, 0, width, height);
}

static void StokeShowState(NSString *text, UIColor *color) {
    if (pillWindow == nil) {
        UIWindowScene *scene = StokeActiveScene();
        if (scene == nil) return;
        pillWindow = [[UIWindow alloc] initWithWindowScene:scene];
        pillWindow.windowLevel = UIWindowLevelStatusBar + 1;
        pillWindow.userInteractionEnabled = NO;
        pillWindow.backgroundColor = UIColor.clearColor;
        pillLabel = [UILabel new];
        pillLabel.textAlignment = NSTextAlignmentCenter;
        pillLabel.textColor = UIColor.whiteColor;
        pillLabel.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightSemibold];
        pillLabel.layer.cornerRadius = 14;
        pillLabel.layer.masksToBounds = YES;
        pillLabel.accessibilityIdentifier = @"stoke-pill";
        [pillWindow addSubview:pillLabel];
    }
    pillLabel.text = text;
    pillLabel.backgroundColor = color;
    StokeLayoutPill();
    pillWindow.hidden = !pillWanted;
}

// The state of the code the app runs: the last generation that loaded, or idle before any.
static void StokeShowCurrent(void) {
    if (goodGeneration > 0) {
        StokeShowState([NSString stringWithFormat:@"stoke  gen %ld", (long)goodGeneration], UIColor.systemGreenColor);
    } else {
        StokeShowState(@"stoke  idle", UIColor.systemGrayColor);
    }
}

#pragma mark - Screen tree

static void StokeWriteTree(NSInteger seq) {
    UIWindowScene *scene = StokeActiveScene();
    NSMutableDictionary *event = [@{@"event" : @"tree", @"seq" : @(seq)} mutableCopy];
    if (scene == nil) {
        event[@"reason"] = @"the app has no active scene";
    } else {
        NSArray *elements = StokeScreenElements(scene, pillWindow);
        NSData *json = [NSJSONSerialization dataWithJSONObject:elements options:0 error:nil];
        NSString *path = [sessionPath stringByAppendingPathComponent:@"tree.json"];
        if (![json writeToFile:path atomically:YES]) event[@"reason"] = @"the screen's elements could not be written";
    }
    StokeAppendEvent(event);
}

// The two frames let a redraw that is still pending reach the screen before it is read.
static void StokeAnswerTree(NSInteger seq) {
    [StokeFrameWaiter afterFrames:2 run:^{
        if (StokeAccessibilityReady()) {
            StokeWriteTree(seq);
        } else {
            StokeAnswerTree(seq);
        }
    }];
}

static void StokeApplyControl(void) {
    NSString *path = [sessionPath stringByAppendingPathComponent:@"control.json"];
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data == nil) return;
    NSDictionary *control = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![control isKindOfClass:NSDictionary.class]) return;

    NSInteger stateSeq = [control[@"stateSeq"] integerValue];
    if (stateSeq != appliedStateSeq) {
        appliedStateSeq = stateSeq;
        NSString *state = control[@"state"];
        if ([state isEqualToString:@"compile-error"]) {
            StokeShowState(@"stoke  compile error", UIColor.systemRedColor);
        } else if ([state isEqualToString:@"rebuild"]) {
            StokeShowState(@"stoke  rebuild needed", UIColor.systemOrangeColor);
        } else if ([state isEqualToString:@"current"]) {
            StokeShowCurrent();
        }
    }

    NSInteger treeSeq = [control[@"treeSeq"] integerValue];
    if (treeSeq > appliedTreeSeq) {
        appliedTreeSeq = treeSeq;
        StokeAnswerTree(treeSeq);
    }

    NSInteger pillSeq = [control[@"pillSeq"] integerValue];
    if (pillSeq != appliedPillSeq) {
        appliedPillSeq = pillSeq;
        pillWanted = ![control[@"pill"] isEqualToString:@"hidden"];
        pillWindow.hidden = !pillWanted;
        if (!pillWanted) {
            [StokeFrameWaiter afterFrames:2 run:^{
                StokeAppendEvent(@{@"event" : @"pill-hidden", @"seq" : @(pillSeq)});
            }];
        }
    }
}

#pragma mark - Loading

// Loads one bundle and returns its event, reloaded or rebuild, which the caller writes once the screen is back. The app
// must not be showing any view whose code the bundle replaces: see StokeScanDrop.
static NSMutableDictionary *StokeLoadGeneration(NSInteger generation, NSString *bundlePath) {
    NSString *sidecar = [[bundlePath stringByDeletingPathExtension] stringByAppendingPathExtension:@"json"];
    NSDictionary *info = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:sidecar] ?: [NSData data]
                                                         options:0
                                                           error:nil];
    if (![info isKindOfClass:NSDictionary.class]) info = @{};
    NSMutableDictionary *event = [NSMutableDictionary dictionary];
    event[@"generation"] = @(generation);
    if (info[@"file"]) event[@"file"] = info[@"file"];
    if (info[@"digest"]) event[@"digest"] = info[@"digest"];
    if (info[@"views"]) event[@"views"] = info[@"views"];

    double start = StokeNow();
    void *handle = dlopen(bundlePath.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    double ms = (StokeNow() - start) * 1000;
    if (handle == NULL) {
        // RTLD_NOW fails the whole load on an unresolved symbol, so none of the bundle's replacements took effect
        // and the app keeps running the last good code.
        const char *error = dlerror();
        NSString *message = error ? @(error) : @"unknown load error";
        message = [[message componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
            componentsJoinedByString:@" "];
        event[@"event"] = @"rebuild";
        event[@"reason"] = [@"load failed: " stringByAppendingString:message];
        return event;
    }
    goodGeneration = generation;
    event[@"event"] = @"reloaded";
    // A decimal number prints as written; a double such as 2.3 prints as 2.2999999999999998.
    event[@"ms"] = [NSDecimalNumber decimalNumberWithString:[NSString stringWithFormat:@"%.1f", ms]];
    return event;
}

static void StokePostRedraw(NSString *phase) {
    if (redrawName.length == 0) return;
    [NSNotificationCenter.defaultCenter postNotificationName:redrawName object:nil userInfo:@{@"phase" : phase}];
}

static BOOL loading;      // between the unload notification and the load
static BOOL rescanWanted;  // a bundle arrived while loading

// Loads every new generation in order, with the app's screen torn down around the loads. On iOS 27.0 SwiftUI aborts
// when a view it already shows runs a replaced body whose type changed, such as one with an added modifier
// (DebugReplaceableViewChild.updateValue fails a cast), and the root's new identity alone does not stop that: a tab's
// own hosting view can update in place first. So the hook first drops the whole screen ("unload") while the app still
// runs the old code, and only once two frames have drawn the empty screen are the bundles loaded and the screen built
// again ("load"). A hook that reads no phase redraws on both notifications, as before.
static void StokeScanDrop(void) {
    if (loading) {
        rescanWanted = YES;
        return;
    }
    NSString *drop = [sessionPath stringByAppendingPathComponent:@"drop"];
    NSArray<NSString *> *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:drop error:nil] ?: @[];
    NSMutableArray<NSNumber *> *generations = [NSMutableArray array];
    for (NSString *name in names) {
        if (![name hasPrefix:@"gen-"] || ![name.pathExtension isEqualToString:@"bundle"]) continue;
        NSInteger generation = [[name substringWithRange:NSMakeRange(4, name.length - 11)] integerValue];
        if (generation > loadedGeneration) [generations addObject:@(generation)];
    }
    if (generations.count == 0) return;
    [generations sortUsingSelector:@selector(compare:)];
    loadedGeneration = generations.lastObject.integerValue;
    loading = YES;
    StokePostRedraw(@"unload");
    [StokeFrameWaiter afterFrames:2 run:^{
        NSMutableArray<NSDictionary *> *events = [NSMutableArray array];
        for (NSNumber *generation in generations) {
            NSString *name = [NSString stringWithFormat:@"gen-%ld.bundle", (long)generation.integerValue];
            [events addObject:StokeLoadGeneration(generation.integerValue, [drop stringByAppendingPathComponent:name])];
        }
        StokePostRedraw(@"load");
        if ([events.lastObject[@"event"] isEqualToString:@"rebuild"]) {
            StokeShowState(@"stoke  rebuild needed", UIColor.systemOrangeColor);
        } else {
            StokeShowCurrent();
        }
        // Each answer is written once the rebuilt screen is drawn, so a screenshot taken after reading it shows the
        // screen, never the empty one in between.
        [StokeFrameWaiter afterFrames:2 run:^{
            for (NSDictionary *event in events) StokeAppendEvent(event);
            loading = NO;
            if (rescanWanted) {
                rescanWanted = NO;
                StokeScanDrop();
            }
        }];
    }];
}

static dispatch_source_t StokeWatchFolder(NSString *path, void (^handler)(void)) {
    int fd = open(path.fileSystemRepresentation, O_EVTONLY);
    if (fd < 0) return nil;
    dispatch_source_t source =
        dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)fd, DISPATCH_VNODE_WRITE, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, handler);
    dispatch_source_set_cancel_handler(source, ^{
        close(fd);
    });
    dispatch_resume(source);
    return source;
}

static NSString *StokeSourceID(void) {
    NSString *path = [NSBundle.mainBundle pathForResource:@"stoke-source-id" ofType:nil];
    NSString *value = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}

static void StokeStart(void) {
    if (dropWatch != nil) return;
    NSString *drop = [sessionPath stringByAppendingPathComponent:@"drop"];
    dropWatch = StokeWatchFolder(drop, ^{
        StokeScanDrop();
    });
    sessionWatch = StokeWatchFolder(sessionPath, ^{
        StokeApplyControl();
    });
    StokeShowCurrent();
    StokeApplyControl();
    StokeAppendEvent(@{@"event" : @"ready", @"sourceId" : StokeSourceID(), @"pid" : @(getpid()), @"generation" : @0});
    StokeScanDrop();
}

__attribute__((constructor)) static void StokeLoaderInit(void) {
    NSDictionary *environment = NSProcessInfo.processInfo.environment;
    sessionPath = environment[@"STOKE_SESSION"];
    if (sessionPath.length == 0) return;
    redrawName = environment[@"STOKE_REDRAW_NOTIFICATION"];
    // At launch, so the accessibility bundles this makes the system load are in as early as they can be.
    StokeEnableAccessibility();
    // The first active scene is the earliest moment the pill has a screen to sit on and the app can redraw.
    [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
                                                    StokeStart();
                                                }];
}
