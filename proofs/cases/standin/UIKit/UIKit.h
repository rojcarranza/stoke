// The part of UIKit and QuartzCore that stoke's loader uses, declared for a small Mac program, so that R8.py compiles
// the loader as it ships and runs it without a simulator. screen.m implements it.

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

// The Mac has these two of its own, and one program cannot hold both.
#define CADisplayLink StandinDisplayLink
#define CALayer StandinLayer

double CACurrentMediaTime(void);

@interface CADisplayLink : NSObject
+ (instancetype)displayLinkWithTarget:(id)target selector:(SEL)selector;
- (void)addToRunLoop:(NSRunLoop *)loop forMode:(NSRunLoopMode)mode;
- (void)invalidate;
@end

typedef uint64_t UIAccessibilityTraits;
enum : UIAccessibilityTraits {
    UIAccessibilityTraitButton = 1 << 0,
    UIAccessibilityTraitLink = 1 << 1,
    UIAccessibilityTraitImage = 1 << 2,
    UIAccessibilityTraitStaticText = 1 << 3,
    UIAccessibilityTraitSearchField = 1 << 4,
    UIAccessibilityTraitKeyboardKey = 1 << 5,
    UIAccessibilityTraitAdjustable = 1 << 6,
    UIAccessibilityTraitHeader = 1 << 7,
    UIAccessibilityTraitToggleButton = 1 << 8,
};

@interface NSObject (UIAccessibility)
@property(nonatomic) BOOL isAccessibilityElement;
@property(nonatomic) BOOL accessibilityElementsHidden;
@property(nonatomic) BOOL accessibilityViewIsModal;
@property(nonatomic) UIAccessibilityTraits accessibilityTraits;
@property(nonatomic) CGRect accessibilityFrame;
@property(nonatomic, copy) NSString *accessibilityLabel;
@property(nonatomic, copy) NSArray *accessibilityElements;
- (NSInteger)accessibilityElementCount;
- (id)accessibilityElementAtIndex:(NSInteger)index;
@end

@interface UIAccessibilityElement : NSObject
@property(nonatomic, copy) NSString *accessibilityIdentifier;
@end

typedef struct {
    CGFloat top, left, bottom, right;
} UIEdgeInsets;
static const UIEdgeInsets UIEdgeInsetsZero = {0, 0, 0, 0};

@interface UIColor : NSObject
@property(class, readonly) UIColor *clearColor, *whiteColor, *systemRedColor, *systemOrangeColor, *systemGreenColor,
    *systemGrayColor;
@end

typedef CGFloat UIFontWeight;
static const UIFontWeight UIFontWeightSemibold = 0.3;
@interface UIFont : NSObject
+ (UIFont *)monospacedDigitSystemFontOfSize:(CGFloat)size weight:(UIFontWeight)weight;
@end

@interface CALayer : NSObject
@property(nonatomic) CGFloat cornerRadius;
@property(nonatomic) BOOL masksToBounds;
@end

@interface UIView : NSObject
@property(nonatomic, getter=isHidden) BOOL hidden;
@property(nonatomic) CGFloat alpha;
@property(nonatomic) CGRect frame;
@property(nonatomic) BOOL userInteractionEnabled;
@property(nonatomic, strong) UIColor *backgroundColor;
@property(nonatomic, readonly) CALayer *layer;
@property(nonatomic, readonly) NSArray<UIView *> *subviews;
@property(nonatomic, readonly) UIEdgeInsets safeAreaInsets;
@property(nonatomic, copy) NSString *accessibilityIdentifier;
- (void)addSubview:(UIView *)view;
- (CGSize)sizeThatFits:(CGSize)size;
@end

@interface UINavigationBar : UIView
@end
@interface UITabBar : UIView
@end
@interface UIToolbar : UIView
@end
@interface UIScrollView : UIView
@end
@interface UISwitch : UIView
@end
@interface UISlider : UIView
@end
@interface UITextView : UIScrollView
@end
@interface UITextField : UIView
@property(nonatomic, copy) NSString *placeholder;
@end

typedef NS_ENUM(NSInteger, NSTextAlignment) { NSTextAlignmentCenter };
@interface UILabel : UIView
@property(nonatomic, copy) NSString *text;
@property(nonatomic) NSTextAlignment textAlignment;
@property(nonatomic, strong) UIColor *textColor;
@property(nonatomic, strong) UIFont *font;
@end

typedef NS_ENUM(NSInteger, UISceneActivationState) { UISceneActivationStateForegroundActive, UISceneActivationStateBackground };
extern NSNotificationName const UISceneDidActivateNotification;
@interface UIScene : NSObject
@property(nonatomic, readonly) UISceneActivationState activationState;
@end

@interface UIScreen : NSObject
@property(nonatomic, readonly) CGRect bounds;
@end

@class UIWindow;
@interface UIWindowScene : UIScene
@property(nonatomic, readonly) UIScreen *screen;
// The scene is as large as its screen.
@property(nonatomic, readonly) UIScreen *coordinateSpace;
@property(nonatomic, readonly) NSArray<UIWindow *> *windows;
@end

typedef CGFloat UIWindowLevel;
static const UIWindowLevel UIWindowLevelStatusBar = 1000;
@interface UIWindow : UIView
- (instancetype)initWithWindowScene:(UIWindowScene *)scene;
@property(nonatomic) UIWindowLevel windowLevel;
@property(nonatomic, readonly) UIWindowScene *windowScene;
@property(nonatomic, readonly) BOOL isKeyWindow;
@end

@interface UIApplication : NSObject
@property(class, readonly) UIApplication *sharedApplication;
@property(nonatomic, readonly) NSSet<UIScene *> *connectedScenes;
@end
