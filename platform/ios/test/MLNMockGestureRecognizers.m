
#import "MLNMockGestureRecognizers.h"
#import "objc/runtime.h"

@implementation UIPinchGestureRecognizerMock
@synthesize velocity;
@synthesize state;
@synthesize enabledDidChange;
- (CGPoint)locationInView:(nullable UIView *)view { return self.locationInViewOverride; }
- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    if (self.enabledDidChange) self.enabledDidChange();
}
@end

@implementation UIRotationGestureRecognizerMock
- (CGPoint)locationInView:(nullable UIView*)view { return view.center; }
@synthesize velocity;
@synthesize state;
@synthesize enabledDidChange;
- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    if (self.enabledDidChange) self.enabledDidChange();
}
@end

@implementation UITapGestureRecognizerMock

+ (void)load {
    method_exchangeImplementations(class_getInstanceMethod(self, @selector(state)),
                                   class_getInstanceMethod(self, @selector(mockState)));
}

- (UIGestureRecognizerState)mockState {
    return UIGestureRecognizerStateRecognized;
}

- (UIView *)view {
    return self.mockTappedView;
}

- (CGPoint)locationInView:(UIView *)view {
    return self.mockTappedPoint;
}

@end

@implementation UILongPressGestureRecognizerMock
@synthesize state;
@synthesize enabledDidChange;

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    if (self.enabledDidChange) self.enabledDidChange();
}

- (CGPoint)locationInView:(UIView *)view {
    return self.mockTappedPoint;
}
@end

@implementation UIPanGestureRecognizerMock
@synthesize state;
@synthesize numberOfTouches;
@synthesize enabledDidChange;

- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    if (self.enabledDidChange) self.enabledDidChange();
}

- (CGPoint)velocityInView:(UIView *)view {
    return self.velocity;
}

- (CGPoint)translationInView:(UIView *)view {
    return self.translation;
}

- (void)setTranslation:(CGPoint)translation inView:(UIView *)view {
    self.translation = translation;
}

- (CGPoint)locationOfTouch:(NSUInteger)touchIndex inView:(UIView *)view {
    if (touchIndex) {
        return self.secondFingerPoint;
    }
    return self.firstFingerPoint;
}
@end
