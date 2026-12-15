
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// A continuous recognizer whose state a test sets.
@protocol MLNMockContinuousGestureRecognizer <NSObject>
@property (nonatomic, readwrite) UIGestureRecognizerState state;
@property (nonatomic, getter=isEnabled) BOOL enabled;
/// Called after `enabled` is set, so a test can cancel the gesture as UIKit would.
@property (nonatomic, copy, nullable) void (^enabledDidChange)(void);
@end

@interface UIPinchGestureRecognizerMock
    : UIPinchGestureRecognizer <MLNMockContinuousGestureRecognizer>
@property (nonatomic, readwrite) CGFloat velocity;
@property (nonatomic) CGPoint locationInViewOverride;
@property (nonatomic, readwrite) UIGestureRecognizerState state;
@end

@interface UIRotationGestureRecognizerMock
    : UIRotationGestureRecognizer <MLNMockContinuousGestureRecognizer>
@property (nonatomic, readwrite) CGFloat velocity;
@property (nonatomic, readwrite) UIGestureRecognizerState state;
@end

@interface UITapGestureRecognizerMock : UITapGestureRecognizer
@property (strong, nonatomic) UIView *mockTappedView;
@property (assign) CGPoint mockTappedPoint;
@end

@interface UILongPressGestureRecognizerMock
    : UILongPressGestureRecognizer <MLNMockContinuousGestureRecognizer>
@property (nonatomic, readwrite) UIGestureRecognizerState state;
@property (assign) CGPoint mockTappedPoint;
@end

@interface UIPanGestureRecognizerMock : UIPanGestureRecognizer <MLNMockContinuousGestureRecognizer>
@property (nonatomic, readwrite) UIGestureRecognizerState state;
@property (nonatomic) CGPoint velocity;
@property (nonatomic) CGPoint translation;
@property (assign) CGPoint firstFingerPoint;
@property (assign) CGPoint secondFingerPoint;
@property (nonatomic, readwrite) NSUInteger numberOfTouches;
@end

NS_ASSUME_NONNULL_END
