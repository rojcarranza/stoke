// The app of R5.py: stoke's loader as it ships, on the stand-in for UIKit in screen.m, whose own `main` R5.sh renames.
// It draws a frame only when it is told to, so a replay chooses what happens between two frames.
//
// Each line it reads is one step: `activate`, `frame`, or `end`, which it answers when the steps before it are over. It
// prints what the loader does, in order: `unload` and `load` when the app is asked to take its screen down and to bring
// it back, `open <bundle>` for new code, `looked <bundles>` after the loader read a folder with these in the drop
// folder, and each frame and end.

#undef dlopen
#undef dispatch_source_set_event_handler
#import <UIKit/UIKit.h>

void *standin_dlopen(const char *path, int mode);

@interface CADisplayLink (Standin)
+ (void)drawFrame;
@end

void *recorded_dlopen(const char *path, int mode) {
    if (strstr(path, "/drop/") != NULL) printf("open %s\n", strrchr(path, '/') + 1);
    return standin_dlopen(path, mode);
}

// The kernel tells the loader about a new bundle in its own time, so a replay waits for `looked`.
void recorded_set_event_handler(dispatch_source_t source, dispatch_block_t handler) {
    NSString *drop = [NSProcessInfo.processInfo.environment[@"STOKE_SESSION"] stringByAppendingPathComponent:@"drop"];
    dispatch_source_set_event_handler(source, ^{
        // Read first: the loader can only see more than this.
        NSArray<NSString *> *there = [NSFileManager.defaultManager contentsOfDirectoryAtPath:drop error:nil];
        handler();
        printf("looked %s\n", [there componentsJoinedByString:@" "].UTF8String);
    });
}

static void Step(NSString *step) {
    if ([step isEqualToString:@"activate"]) {
        [NSNotificationCenter.defaultCenter postNotificationName:UISceneDidActivateNotification object:nil];
    } else if ([step isEqualToString:@"frame"]) {
        printf("frame\n");
        [CADisplayLink drawFrame];
    }
}

int main(void) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    NSString *redraw = NSProcessInfo.processInfo.environment[@"STOKE_REDRAW_NOTIFICATION"];
    [NSNotificationCenter.defaultCenter addObserverForName:redraw object:nil queue:nil usingBlock:^(NSNotification *note) {
        printf("%s\n", [note.userInfo[@"phase"] UTF8String]);
    }];
    [NSThread detachNewThreadWithBlock:^{
        char line[64];
        while (fgets(line, sizeof line, stdin) != NULL) {
            NSString *step = [@(line) stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
            dispatch_async(dispatch_get_main_queue(), ^{
                Step(step);
                printf("did %s\n", step.UTF8String);
            });
        }
        exit(0);
    }];
    [NSRunLoop.mainRunLoop run];
}
