#import <MapLibre.h>
#import <XCTest/XCTest.h>

#import "../../darwin/src/MLNGeometry_Private.h"
#import "MLNMapView_Private.h"
#import "MLNMockGestureRecognizers.h"

#include <mln/map/camera.hpp>
#include <mln/map/map.hpp>

@interface MLNMapView (MLNMapViewGestureRecognizerTests)

@property (nonatomic) UIPanGestureRecognizer *pan;
@property (nonatomic) UIPinchGestureRecognizer *pinch;
@property (nonatomic) UIRotationGestureRecognizer *rotate;
@property (nonatomic) UILongPressGestureRecognizer *quickZoom;
@property (nonatomic) UIPanGestureRecognizer *twoFingerDrag;
@property (nonatomic) BOOL isZooming;
@property (nonatomic) BOOL isRotating;
@property (nonatomic) CGFloat rotationThresholdWhileZooming;

- (void)handlePanGesture:(UIPanGestureRecognizer *)pan;
- (void)handlePinchGesture:(UIPinchGestureRecognizer *)pinch;
- (void)handleRotateGesture:(UIRotationGestureRecognizer *)rotate;
- (void)handleDoubleTapGesture:(UITapGestureRecognizer *)doubleTap;
- (void)handleTwoFingerTapGesture:(UITapGestureRecognizer *)twoFingerTap;
- (void)handleQuickZoomGesture:(UILongPressGestureRecognizer *)quickZoom;
- (void)handleTwoFingerDragGesture:(UIPanGestureRecognizer *)twoFingerDrag;

@end

/// A continuous gesture that MLNMapView handles, and so a gesture type it can disable.
typedef NS_ENUM(NSUInteger, MLNTestGesture) {
  MLNTestGesturePan,
  MLNTestGesturePinch,
  MLNTestGestureRotate,
  MLNTestGestureQuickZoom,
  MLNTestGestureTwoFingerDrag,
};

/// When a test disables a gesture's type.
typedef NS_ENUM(NSUInteger, MLNTestDisableTiming) {
  /// Between two of the gesture's actions, as from a button or a later main-queue turn. UIKit
  /// sends the cancellation before -setEnabled: returns.
  MLNTestDisableTimingBetweenActions,
  /// From -mapView:regionWillChangeWithReason:animated:, inside the action that begins the
  /// gesture. UIKit sends the cancellation after that action returns.
  MLNTestDisableTimingRegionWillChange,
  /// From -mapView:regionIsChangingWithReason:, inside an action that moves the camera. UIKit
  /// sends the cancellation after that action returns.
  MLNTestDisableTimingRegionIsChanging,
};

static NSString *MLNTestStringFromCameraChangeReason(MLNCameraChangeReason reason) {
  NSMutableArray<NSString *> *names = [NSMutableArray array];
  if (reason & MLNCameraChangeReasonProgrammatic) [names addObject:@"programmatic"];
  if (reason & MLNCameraChangeReasonResetNorth) [names addObject:@"resetNorth"];
  if (reason & MLNCameraChangeReasonGesturePan) [names addObject:@"pan"];
  if (reason & MLNCameraChangeReasonGesturePinch) [names addObject:@"pinch"];
  if (reason & MLNCameraChangeReasonGestureRotate) [names addObject:@"rotate"];
  if (reason & MLNCameraChangeReasonGestureZoomIn) [names addObject:@"zoomIn"];
  if (reason & MLNCameraChangeReasonGestureZoomOut) [names addObject:@"zoomOut"];
  if (reason & MLNCameraChangeReasonGestureOneFingerZoom) [names addObject:@"oneFingerZoom"];
  if (reason & MLNCameraChangeReasonGestureTilt) [names addObject:@"tilt"];
  if (reason & MLNCameraChangeReasonTransitionCancelled) [names addObject:@"transitionCancelled"];
  return names.count ? [names componentsJoinedByString:@"|"] : @"none";
}

@interface MLNMapViewGestureRecognizerTests : XCTestCase <MLNMapViewDelegate>

@property (nonatomic) MLNMapView *mapView;
@property (nonatomic) UIWindow *window;
@property (nonatomic) UIViewController *viewController;
@property (nonatomic) XCTestExpectation *styleLoadingExpectation;
@property (nonatomic) XCTestExpectation *twoFingerExpectation;
@property (nonatomic) XCTestExpectation *quickZoomExpectation;
@property (nonatomic) XCTestExpectation *doubleTapExpectation;
@property (nonatomic) XCTestExpectation *twoFingerDragExpectation;
@property (assign) CGRect screenBounds;

/// Each region will-change and did-change, with its reason, such as `will pan` or `did pan`.
@property (nonatomic) NSMutableArray<NSString *> *regionChanges;
@property (nonatomic, copy, nullable) void (^regionWillChange)(MLNCameraChangeReason reason);
@property (nonatomic, copy, nullable) void (^regionIsChanging)(MLNCameraChangeReason reason);
@property (nonatomic, copy, nullable) void (^regionDidChange)(MLNCameraChangeReason reason);
/// Whether the delegate rejects camera changes from gestures.
@property (nonatomic) BOOL vetoesGestures;
/// Whether a gesture's action is being sent, so UIKit would hold back any cancellation.
@property (nonatomic) BOOL isSendingAction;
@property (nonatomic) NSMutableArray<NSNumber *> *pendingCancellations;

@end

@implementation MLNMapViewGestureRecognizerTests

- (void)setUp {
  [super setUp];

  [MLNSettings setApiKey:@"pk.feedcafedeadbeefbadebede"];
  NSURL *styleURL = [[NSBundle bundleForClass:[self class]] URLForResource:@"one-liner"
                                                             withExtension:@"json"];
  self.screenBounds = UIScreen.mainScreen.bounds;
  self.mapView = [[MLNMapView alloc] initWithFrame:self.screenBounds styleURL:styleURL];
  self.mapView.zoomLevel = 16;
  self.mapView.delegate = self;
  self.regionChanges = [NSMutableArray array];
  self.pendingCancellations = [NSMutableArray array];

  self.viewController = [[UIViewController alloc] init];
  self.viewController.view = [[UIView alloc] initWithFrame:self.screenBounds];
  [self.viewController.view addSubview:self.mapView];
  self.window = [[UIWindow alloc] initWithFrame:self.screenBounds];
  [self.window addSubview:self.viewController.view];
  [self.window makeKeyAndVisible];

  if (!self.mapView.style) {
    _styleLoadingExpectation =
        [self expectationWithDescription:@"Map view should finish loading style."];
    [self waitForExpectationsWithTimeout:10 handler:nil];
  }
}

- (void)mapView:(MLNMapView *)mapView didFinishLoadingStyle:(MLNStyle *)style {
  XCTAssertNotNil(mapView.style);
  XCTAssertEqual(mapView.style, style);

  [_styleLoadingExpectation fulfill];
}

- (void)mapView:(MLNMapView *)mapView
    regionWillChangeWithReason:(MLNCameraChangeReason)reason
                      animated:(BOOL)animated {
  [self.regionChanges
      addObject:[@"will " stringByAppendingString:MLNTestStringFromCameraChangeReason(reason)]];
  if (self.regionWillChange) self.regionWillChange(reason);
}

- (void)mapView:(MLNMapView *)mapView regionIsChangingWithReason:(MLNCameraChangeReason)reason {
  if (self.regionIsChanging) self.regionIsChanging(reason);
}

- (void)mapView:(MLNMapView *)mapView
    regionDidChangeWithReason:(MLNCameraChangeReason)reason
                     animated:(BOOL)animated {
  [self.regionChanges
      addObject:[@"did " stringByAppendingString:MLNTestStringFromCameraChangeReason(reason)]];
  if (self.regionDidChange) self.regionDidChange(reason);
}

- (BOOL)mapView:(MLNMapView *)mapView
    shouldChangeFromCamera:(MLNMapCamera *)oldCamera
                  toCamera:(MLNMapCamera *)newCamera
                    reason:(MLNCameraChangeReason)reason {
  return !self.vetoesGestures || (reason & MLNCameraChangeReasonProgrammatic);
}

// MARK: Disabling a gesture type mid-gesture

- (void)testDisablingScrollingBetweenPanActionsEndsThePan {
  [self assertDisablingGesture:MLNTestGesturePan timing:MLNTestDisableTimingBetweenActions];
}

- (void)testDisablingScrollingInRegionWillChangeEndsThePan {
  [self assertDisablingGesture:MLNTestGesturePan timing:MLNTestDisableTimingRegionWillChange];
}

- (void)testDisablingScrollingInRegionIsChangingEndsThePan {
  [self assertDisablingGesture:MLNTestGesturePan timing:MLNTestDisableTimingRegionIsChanging];
}

- (void)testDisablingZoomingBetweenPinchActionsEndsThePinch {
  [self assertDisablingGesture:MLNTestGesturePinch timing:MLNTestDisableTimingBetweenActions];
}

- (void)testDisablingZoomingInRegionWillChangeEndsThePinch {
  [self assertDisablingGesture:MLNTestGesturePinch timing:MLNTestDisableTimingRegionWillChange];
}

- (void)testDisablingZoomingInRegionIsChangingEndsThePinch {
  [self assertDisablingGesture:MLNTestGesturePinch timing:MLNTestDisableTimingRegionIsChanging];
}

- (void)testDisablingZoomingBetweenQuickZoomActionsEndsTheQuickZoom {
  [self assertDisablingGesture:MLNTestGestureQuickZoom timing:MLNTestDisableTimingBetweenActions];
}

- (void)testDisablingZoomingInRegionWillChangeEndsTheQuickZoom {
  [self assertDisablingGesture:MLNTestGestureQuickZoom timing:MLNTestDisableTimingRegionWillChange];
}

- (void)testDisablingZoomingInRegionIsChangingEndsTheQuickZoom {
  [self assertDisablingGesture:MLNTestGestureQuickZoom timing:MLNTestDisableTimingRegionIsChanging];
}

- (void)testDisablingRotationBetweenRotateActionsEndsTheRotation {
  [self assertDisablingGesture:MLNTestGestureRotate timing:MLNTestDisableTimingBetweenActions];
}

- (void)testDisablingRotationInRegionWillChangeEndsTheRotation {
  [self assertDisablingGesture:MLNTestGestureRotate timing:MLNTestDisableTimingRegionWillChange];
}

- (void)testDisablingRotationInRegionIsChangingEndsTheRotation {
  [self assertDisablingGesture:MLNTestGestureRotate timing:MLNTestDisableTimingRegionIsChanging];
}

- (void)testDisablingPitchBetweenTwoFingerDragActionsEndsTheDrag {
  [self assertDisablingGesture:MLNTestGestureTwoFingerDrag
                        timing:MLNTestDisableTimingBetweenActions];
}

- (void)testDisablingPitchInRegionWillChangeEndsTheDrag {
  [self assertDisablingGesture:MLNTestGestureTwoFingerDrag
                        timing:MLNTestDisableTimingRegionWillChange];
}

- (void)testDisablingPitchInRegionIsChangingEndsTheDrag {
  [self assertDisablingGesture:MLNTestGestureTwoFingerDrag
                        timing:MLNTestDisableTimingRegionIsChanging];
}

- (void)testReenablingScrollingWhileDisablingItBetweenPanActions {
  [self assertReenablingScrollingWhileDisablingItWithTiming:MLNTestDisableTimingBetweenActions];
}

- (void)testReenablingScrollingWhileDisablingItInRegionIsChanging {
  [self assertReenablingScrollingWhileDisablingItWithTiming:MLNTestDisableTimingRegionIsChanging];
}

- (void)testDisablingScrollingMidPanAndPinchEndsOnlyThePan {
  [self installMockForGesture:MLNTestGesturePan];
  [self installMockForGesture:MLNTestGesturePinch];
  [self.regionChanges removeAllObjects];

  [self sendState:UIGestureRecognizerStateBegan toGesture:MLNTestGesturePan];
  [self sendState:UIGestureRecognizerStateBegan toGesture:MLNTestGesturePinch];
  self.mapView.scrollEnabled = NO;
  XCTAssertEqualObjects(self.regionChanges, @[ @"will pan" ],
                        @"The pinch should keep the region changing.");

  [self sendState:UIGestureRecognizerStateChanged toGesture:MLNTestGesturePinch];
  [self sendState:UIGestureRecognizerStateEnded toGesture:MLNTestGesturePinch];
  XCTAssertEqualObjects(self.regionChanges, (@[ @"will pan", @"did pan|pinch" ]));

  [self assertMapViewReportsLaterCameraChanges];
}

// MARK: Pinching and rotating together

- (void)testDisablingZoomingMidPinchDoesNotBeginTheRotationBelowTheThreshold {
  [self assertDisablingDuringPinchAndRotation:@[ @(MLNTestGesturePinch) ] rotationMetThreshold:NO];
}

- (void)testDisablingRotationMidPinchAndRotationEndsTheRotation {
  [self assertDisablingDuringPinchAndRotation:@[ @(MLNTestGestureRotate) ]
                         rotationMetThreshold:YES];
}

- (void)testDisablingZoomingThenRotationMidPinchBelowTheRotationThreshold {
  [self assertDisablingDuringPinchAndRotation:@[ @(MLNTestGesturePinch), @(MLNTestGestureRotate) ]
                         rotationMetThreshold:NO];
}

- (void)testDisablingRotationThenZoomingMidPinchBelowTheRotationThreshold {
  [self assertDisablingDuringPinchAndRotation:@[ @(MLNTestGestureRotate), @(MLNTestGesturePinch) ]
                         rotationMetThreshold:NO];
}

- (void)testDisablingZoomingThenRotationMidPinchAndRotation {
  [self assertDisablingDuringPinchAndRotation:@[ @(MLNTestGesturePinch), @(MLNTestGestureRotate) ]
                         rotationMetThreshold:YES];
}

- (void)testDisablingRotationThenZoomingMidPinchAndRotation {
  [self assertDisablingDuringPinchAndRotation:@[ @(MLNTestGestureRotate), @(MLNTestGesturePinch) ]
                         rotationMetThreshold:YES];
}

// MARK: Rejecting a gesture's camera change

- (void)testRejectedPanWithVelocityEndsThePan {
  UIPanGestureRecognizerMock *pan =
      (UIPanGestureRecognizerMock *)[self installMockForGesture:MLNTestGesturePan];
  self.vetoesGestures = YES;
  [self.regionChanges removeAllObjects];

  [self sendState:UIGestureRecognizerStateBegan toGesture:MLNTestGesturePan];
  [self sendState:UIGestureRecognizerStateChanged toGesture:MLNTestGesturePan];
  pan.velocity = CGPointMake(1000, 0);
  [self sendState:UIGestureRecognizerStateEnded toGesture:MLNTestGesturePan];
  XCTAssertEqualObjects(self.regionChanges, (@[ @"will pan", @"did pan" ]),
                        @"A pan whose deceleration is rejected should end without it.");

  self.vetoesGestures = NO;
  pan.velocity = CGPointZero;
  [self assertMapViewReportsLaterCameraChanges];
}

- (void)testRejectedRotationWithVelocityEndsTheRotation {
  UIRotationGestureRecognizerMock *rotate =
      (UIRotationGestureRecognizerMock *)[self installMockForGesture:MLNTestGestureRotate];
  self.vetoesGestures = YES;
  [self.regionChanges removeAllObjects];

  [self sendState:UIGestureRecognizerStateBegan toGesture:MLNTestGestureRotate];
  [self sendState:UIGestureRecognizerStateChanged toGesture:MLNTestGestureRotate];
  rotate.velocity = 10;
  [self sendState:UIGestureRecognizerStateEnded toGesture:MLNTestGestureRotate];
  XCTAssertEqualObjects(self.regionChanges, (@[ @"will rotate", @"did rotate" ]),
                        @"A rotation whose deceleration is rejected should end without it.");

  self.vetoesGestures = NO;
  rotate.velocity = 0;
  [self assertMapViewReportsLaterCameraChanges];
}

// MARK: Helpers

/// Disables the gesture's type mid-gesture, then checks that the gesture ended and that the map
/// view still reports later camera changes.
- (void)assertDisablingGesture:(MLNTestGesture)gesture timing:(MLNTestDisableTiming)timing {
  [self installMockForGesture:gesture];
  [self.regionChanges removeAllObjects];

  [self disableGesture:gesture timing:timing];

  NSString *reason = [self reasonForGesture:gesture];
  XCTAssertEqualObjects(
      self.regionChanges,
      (@[ [@"will " stringByAppendingString:reason], [@"did " stringByAppendingString:reason] ]),
      @"Disabling the gesture type should end the gesture once.");
  XCTAssertFalse([self isGestureEnabled:gesture]);
  XCTAssertFalse([self recognizerForGesture:gesture].enabled);

  [self assertMapViewReportsLaterCameraChanges];
}

- (void)assertReenablingScrollingWhileDisablingItWithTiming:(MLNTestDisableTiming)timing {
  [self installMockForGesture:MLNTestGesturePan];
  __weak MLNMapViewGestureRecognizerTests *weakSelf = self;
  self.regionDidChange = ^(MLNCameraChangeReason reason) {
    weakSelf.regionDidChange = nil;
    weakSelf.mapView.scrollEnabled = YES;
  };
  [self.regionChanges removeAllObjects];

  [self disableGesture:MLNTestGesturePan timing:timing];

  XCTAssertEqualObjects(self.regionChanges, (@[ @"will pan", @"did pan" ]));
  XCTAssertTrue(self.mapView.scrollEnabled, @"The delegate re-enabled scrolling.");
  XCTAssertTrue(self.mapView.pan.enabled,
                @"The pan recognizer should match the scrollEnabled property.");

  [self assertMapViewReportsLaterCameraChanges];
}

/// Pinches and rotates together, disables the given gesture types in order, then ends the
/// gestures that are still enabled.
- (void)assertDisablingDuringPinchAndRotation:(NSArray<NSNumber *> *)disabledGestures
                         rotationMetThreshold:(BOOL)rotationMetThreshold {
  self.mapView.rotationThresholdWhileZooming = 3;
  UIPinchGestureRecognizerMock *pinch =
      (UIPinchGestureRecognizerMock *)[self installMockForGesture:MLNTestGesturePinch];
  UIRotationGestureRecognizerMock *rotate =
      (UIRotationGestureRecognizerMock *)[self installMockForGesture:MLNTestGestureRotate];
  pinch.velocity = 5;
  [self.regionChanges removeAllObjects];

  [self sendState:UIGestureRecognizerStateBegan toGesture:MLNTestGesturePinch];
  XCTAssertTrue(self.mapView.isZooming);
  rotate.state = UIGestureRecognizerStateBegan;
  rotate.rotation = MLNRadiansFromDegrees(rotationMetThreshold ? 10 : 1);
  [self sendActionForGesture:MLNTestGestureRotate];
  [self sendState:UIGestureRecognizerStateChanged toGesture:MLNTestGesturePinch];
  rotate.state = UIGestureRecognizerStateChanged;
  // Far enough from north that ending the rotation does not snap back to north.
  rotate.rotation = MLNRadiansFromDegrees(rotationMetThreshold ? 30 : 1);
  [self sendActionForGesture:MLNTestGestureRotate];
  XCTAssertEqual(self.mapView.isRotating, rotationMetThreshold);

  // End without deceleration, so the did-change comes at once.
  pinch.velocity = 0;
  for (NSNumber *gesture in disabledGestures) {
    [self setGesture:(MLNTestGesture)gesture.unsignedIntegerValue enabled:NO];
  }
  for (NSNumber *gesture in @[ @(MLNTestGesturePinch), @(MLNTestGestureRotate) ]) {
    if ([self isGestureEnabled:(MLNTestGesture)gesture.unsignedIntegerValue]) {
      [self sendState:UIGestureRecognizerStateEnded
            toGesture:(MLNTestGesture)gesture.unsignedIntegerValue];
    }
  }

  XCTAssertEqualObjects(self.regionChanges, (@[ @"will pinch", @"did pinch|rotate" ]),
                        @"The pinch and the rotation should end as one camera change, and a "
                        @"rotation that never began should not begin to end.");
  XCTAssertFalse(self.mapView.isZooming);
  XCTAssertFalse(self.mapView.isRotating);

  [self assertMapViewReportsLaterCameraChanges];
}

/// Checks that a later pan and a later programmatic camera change each report one will-change and
/// one did-change, with their own reasons.
- (void)assertMapViewReportsLaterCameraChanges {
  self.mapView.scrollEnabled = YES;
  self.mapView.zoomEnabled = YES;
  self.mapView.rotateEnabled = YES;
  self.mapView.pitchEnabled = YES;
  UIPanGestureRecognizerMock *pan =
      (UIPanGestureRecognizerMock *)[self installMockForGesture:MLNTestGesturePan];
  pan.velocity = CGPointZero;
  [self.regionChanges removeAllObjects];

  [self sendState:UIGestureRecognizerStateBegan toGesture:MLNTestGesturePan];
  [self sendState:UIGestureRecognizerStateChanged toGesture:MLNTestGesturePan];
  [self sendState:UIGestureRecognizerStateEnded toGesture:MLNTestGesturePan];
  XCTAssertEqualObjects(self.regionChanges, (@[ @"will pan", @"did pan" ]),
                        @"A later pan should report its camera change.");

  [self.regionChanges removeAllObjects];
  [self.mapView setCenterCoordinate:CLLocationCoordinate2DMake(10, 10) animated:NO];
  XCTAssertEqualObjects(self.regionChanges, (@[ @"will programmatic", @"did programmatic" ]),
                        @"A later programmatic camera change should report its camera change.");
}

/// Begins the gesture and disables its type at the given time.
- (void)disableGesture:(MLNTestGesture)gesture timing:(MLNTestDisableTiming)timing {
  __weak MLNMapViewGestureRecognizerTests *weakSelf = self;
  switch (timing) {
    case MLNTestDisableTimingBetweenActions:
      [self sendState:UIGestureRecognizerStateBegan toGesture:gesture];
      [self sendState:UIGestureRecognizerStateChanged toGesture:gesture];
      [self setGesture:gesture enabled:NO];
      break;
    case MLNTestDisableTimingRegionWillChange: {
      self.regionWillChange = ^(MLNCameraChangeReason reason) {
        weakSelf.regionWillChange = nil;
        [weakSelf setGesture:gesture enabled:NO];
      };
      [self sendState:UIGestureRecognizerStateBegan toGesture:gesture];
      break;
    }
    case MLNTestDisableTimingRegionIsChanging: {
      self.regionIsChanging = ^(MLNCameraChangeReason reason) {
        weakSelf.regionIsChanging = nil;
        [weakSelf setGesture:gesture enabled:NO];
      };
      [self sendState:UIGestureRecognizerStateBegan toGesture:gesture];
      [self sendState:UIGestureRecognizerStateChanged toGesture:gesture];
      break;
    }
  }
  XCTAssertNil(self.regionWillChange, @"The gesture never reported a region will-change.");
  XCTAssertNil(self.regionIsChanging, @"The gesture never reported a changing region.");
  XCTAssertEqual(self.pendingCancellations.count, 0u);
}

/// Replaces the map view's recognizer for the gesture with a mock, as UIKit would drive it.
- (UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *)installMockForGesture:
    (MLNTestGesture)gesture {
  CGPoint center =
      CGPointMake(CGRectGetMidX(self.mapView.bounds), CGRectGetMidY(self.mapView.bounds));
  UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *recognizer;
  switch (gesture) {
    case MLNTestGesturePan: {
      UIPanGestureRecognizerMock *pan = [[UIPanGestureRecognizerMock alloc] initWithTarget:nil
                                                                                    action:nil];
      self.mapView.pan = pan;
      recognizer = pan;
      break;
    }
    case MLNTestGesturePinch: {
      UIPinchGestureRecognizerMock *pinch =
          [[UIPinchGestureRecognizerMock alloc] initWithTarget:nil action:nil];
      pinch.locationInViewOverride = center;
      self.mapView.pinch = pinch;
      recognizer = pinch;
      break;
    }
    case MLNTestGestureRotate: {
      UIRotationGestureRecognizerMock *rotate =
          [[UIRotationGestureRecognizerMock alloc] initWithTarget:nil action:nil];
      self.mapView.rotate = rotate;
      recognizer = rotate;
      break;
    }
    case MLNTestGestureQuickZoom: {
      UILongPressGestureRecognizerMock *quickZoom =
          [[UILongPressGestureRecognizerMock alloc] initWithTarget:nil action:nil];
      self.mapView.quickZoom = quickZoom;
      recognizer = quickZoom;
      break;
    }
    case MLNTestGestureTwoFingerDrag: {
      UIPanGestureRecognizerMock *twoFingerDrag =
          [[UIPanGestureRecognizerMock alloc] initWithTarget:nil action:nil];
      twoFingerDrag.numberOfTouches = 2;
      twoFingerDrag.firstFingerPoint = CGPointMake(center.x - 50, center.y);
      twoFingerDrag.secondFingerPoint = CGPointMake(center.x + 50, center.y);
      self.mapView.twoFingerDrag = twoFingerDrag;
      recognizer = twoFingerDrag;
      break;
    }
  }

  // Like UIKit, cancel the gesture when its recognizer is disabled. UIKit cancels at once, unless
  // the recognizer is disabled while one of its actions is being sent. Then the recognizer keeps
  // its state until UIKit sends the cancellation, after that action returns.
  __weak MLNMapViewGestureRecognizerTests *weakSelf = self;
  __weak UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *weakRecognizer = recognizer;
  recognizer.enabledDidChange = ^{
    MLNMapViewGestureRecognizerTests *strongSelf = weakSelf;
    if (weakRecognizer.enabled || (weakRecognizer.state != UIGestureRecognizerStateBegan &&
                                   weakRecognizer.state != UIGestureRecognizerStateChanged)) {
      return;
    }
    if (strongSelf.isSendingAction) {
      if (![strongSelf.pendingCancellations containsObject:@(gesture)]) {
        [strongSelf.pendingCancellations addObject:@(gesture)];
      }
    } else {
      weakRecognizer.state = UIGestureRecognizerStateCancelled;
      [strongSelf sendActionForGesture:gesture];
    }
  };
  return recognizer;
}

/// Moves the gesture to the state, as UIKit would, and sends its action. A disabled recognizer
/// recognizes nothing.
- (void)sendState:(UIGestureRecognizerState)state toGesture:(MLNTestGesture)gesture {
  UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *recognizer =
      [self recognizerForGesture:gesture];
  if (!recognizer.enabled) return;
  recognizer.state = state;
  // Give each change an input that moves the camera.
  switch (gesture) {
    case MLNTestGesturePan:
      break;
    case MLNTestGesturePinch:
      ((UIPinchGestureRecognizerMock *)recognizer).scale =
          state == UIGestureRecognizerStateBegan ? 1 : 2;
      break;
    case MLNTestGestureRotate:
      ((UIRotationGestureRecognizerMock *)recognizer).rotation =
          state == UIGestureRecognizerStateBegan ? 0 : 0.5;
      break;
    case MLNTestGestureQuickZoom: {
      CGPoint center =
          CGPointMake(CGRectGetMidX(self.mapView.bounds), CGRectGetMidY(self.mapView.bounds));
      ((UILongPressGestureRecognizerMock *)recognizer).mockTappedPoint =
          state == UIGestureRecognizerStateBegan ? center : CGPointMake(center.x, center.y + 75);
      break;
    }
    case MLNTestGestureTwoFingerDrag:
      break;
  }
  [self sendActionForGesture:gesture];
}

/// Sends the gesture's action, then any cancellations UIKit held back while it was being sent.
- (void)sendActionForGesture:(MLNTestGesture)gesture {
  BOOL wasSendingAction = self.isSendingAction;
  self.isSendingAction = YES;
  UIGestureRecognizer *recognizer = [self recognizerForGesture:gesture];
  switch (gesture) {
    case MLNTestGesturePan:
      [self.mapView handlePanGesture:(UIPanGestureRecognizer *)recognizer];
      break;
    case MLNTestGesturePinch:
      [self.mapView handlePinchGesture:(UIPinchGestureRecognizer *)recognizer];
      break;
    case MLNTestGestureRotate:
      [self.mapView handleRotateGesture:(UIRotationGestureRecognizer *)recognizer];
      break;
    case MLNTestGestureQuickZoom:
      [self.mapView handleQuickZoomGesture:(UILongPressGestureRecognizer *)recognizer];
      break;
    case MLNTestGestureTwoFingerDrag:
      [self.mapView handleTwoFingerDragGesture:(UIPanGestureRecognizer *)recognizer];
      break;
  }
  self.isSendingAction = wasSendingAction;
  if (wasSendingAction) return;

  while (self.pendingCancellations.count) {
    MLNTestGesture cancelled =
        (MLNTestGesture)self.pendingCancellations.firstObject.unsignedIntegerValue;
    [self.pendingCancellations removeObjectAtIndex:0];
    [self recognizerForGesture:cancelled].state = UIGestureRecognizerStateCancelled;
    [self sendActionForGesture:cancelled];
  }
}

- (UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *)recognizerForGesture:
    (MLNTestGesture)gesture {
  switch (gesture) {
    case MLNTestGesturePan:
      return (UIPanGestureRecognizerMock *)self.mapView.pan;
    case MLNTestGesturePinch:
      return (UIPinchGestureRecognizerMock *)self.mapView.pinch;
    case MLNTestGestureRotate:
      return (UIRotationGestureRecognizerMock *)self.mapView.rotate;
    case MLNTestGestureQuickZoom:
      return (UILongPressGestureRecognizerMock *)self.mapView.quickZoom;
    case MLNTestGestureTwoFingerDrag:
      return (UIPanGestureRecognizerMock *)self.mapView.twoFingerDrag;
  }
}

- (NSString *)reasonForGesture:(MLNTestGesture)gesture {
  switch (gesture) {
    case MLNTestGesturePan:
      return @"pan";
    case MLNTestGesturePinch:
      return @"pinch";
    case MLNTestGestureRotate:
      return @"rotate";
    case MLNTestGestureQuickZoom:
      return @"oneFingerZoom";
    case MLNTestGestureTwoFingerDrag:
      return @"tilt";
  }
}

- (BOOL)isGestureEnabled:(MLNTestGesture)gesture {
  switch (gesture) {
    case MLNTestGesturePan:
      return self.mapView.scrollEnabled;
    case MLNTestGesturePinch:
    case MLNTestGestureQuickZoom:
      return self.mapView.zoomEnabled;
    case MLNTestGestureRotate:
      return self.mapView.rotateEnabled;
    case MLNTestGestureTwoFingerDrag:
      return self.mapView.pitchEnabled;
  }
}

- (void)setGesture:(MLNTestGesture)gesture enabled:(BOOL)enabled {
  switch (gesture) {
    case MLNTestGesturePan:
      self.mapView.scrollEnabled = enabled;
      break;
    case MLNTestGesturePinch:
    case MLNTestGestureQuickZoom:
      self.mapView.zoomEnabled = enabled;
      break;
    case MLNTestGestureRotate:
      self.mapView.rotateEnabled = enabled;
      break;
    case MLNTestGestureTwoFingerDrag:
      self.mapView.pitchEnabled = enabled;
      break;
  }
}

// MARK: Content insets

- (void)testHandlePinchGestureContentInset {
  UIEdgeInsets contentInset = UIEdgeInsetsMake(1, 1, 1, 1);
  self.mapView.contentInset = contentInset;
  mln::EdgeInsets padding = MLNEdgeInsetsFromNSEdgeInsets(self.mapView.contentInset);
  auto cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(padding, cameraPadding,
                 @"MLNMapView's contentInset property should match camera's padding.");
  XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  contentInset = UIEdgeInsetsMake(20, 20, 20, 20);
  [self.mapView setCamera:self.mapView.camera
                 withDuration:0.0
      animationTimingFunction:nil
                  edgePadding:contentInset
            completionHandler:nil];
  XCTAssertFalse(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertNotEqual(padding, cameraPadding);

  UIPinchGestureRecognizerMock *pinchGesture =
      [[UIPinchGestureRecognizerMock alloc] initWithTarget:nil action:nil];
  pinchGesture.state = UIGestureRecognizerStateBegan;
  pinchGesture.scale = 1.0;
  [self.mapView handlePinchGesture:pinchGesture];
  XCTAssertNotEqual(padding, cameraPadding);

  mln::EdgeInsets edgePadding = MLNEdgeInsetsFromNSEdgeInsets(contentInset) + padding;

  pinchGesture.state = UIGestureRecognizerStateChanged;
  [self.mapView handlePinchGesture:pinchGesture];
  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(edgePadding, cameraPadding,
                 @"When a gesture recognizer is performed camera paddings must not be changed.");

  pinchGesture.state = UIGestureRecognizerStateEnded;
  [self.mapView handlePinchGesture:pinchGesture];
  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(edgePadding, cameraPadding,
                 @"When a gesture recognizer is performed camera paddings must not be changed.");
}

- (void)testHandleRotateGestureContentInset {
  UIEdgeInsets contentInset = UIEdgeInsetsMake(1, 1, 1, 1);
  self.mapView.contentInset = contentInset;
  mln::EdgeInsets padding = MLNEdgeInsetsFromNSEdgeInsets(self.mapView.contentInset);
  auto cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(padding, cameraPadding,
                 @"MLNMapView's contentInset property should match camera's padding.");
  XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  contentInset = UIEdgeInsetsMake(20, 20, 20, 20);
  [self.mapView setCamera:self.mapView.camera
                 withDuration:0.0
      animationTimingFunction:nil
                  edgePadding:contentInset
            completionHandler:nil];
  XCTAssertFalse(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertNotEqual(padding, cameraPadding);

  UIRotationGestureRecognizerMock *rotateGesture =
      [[UIRotationGestureRecognizerMock alloc] initWithTarget:nil action:nil];
  rotateGesture.state = UIGestureRecognizerStateBegan;
  rotateGesture.rotation = 1;
  [self.mapView handleRotateGesture:rotateGesture];
  XCTAssertNotEqual(padding, cameraPadding);

  mln::EdgeInsets edgePadding = MLNEdgeInsetsFromNSEdgeInsets(contentInset) + padding;

  rotateGesture.state = UIGestureRecognizerStateChanged;
  [self.mapView handleRotateGesture:rotateGesture];
  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(edgePadding, cameraPadding,
                 @"When a gesture recognizer is performed camera paddings must not be changed.");

  rotateGesture.state = UIGestureRecognizerStateEnded;
  [self.mapView handleRotateGesture:rotateGesture];
  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(edgePadding, cameraPadding,
                 @"When a gesture recognizer is performed camera paddings must not be changed.");
}

- (void)testHandleDoubleTapGestureContentInset {
  UIEdgeInsets contentInset = UIEdgeInsetsMake(1, 1, 1, 1);
  self.mapView.contentInset = contentInset;
  mln::EdgeInsets padding = MLNEdgeInsetsFromNSEdgeInsets(self.mapView.contentInset);
  auto cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(padding, cameraPadding,
                 @"MLNMapView's contentInset property should match camera's padding.");
  XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  contentInset = UIEdgeInsetsMake(20, 20, 20, 20);
  [self.mapView setCamera:self.mapView.camera
                 withDuration:0.0
      animationTimingFunction:nil
                  edgePadding:contentInset
            completionHandler:nil];
  XCTAssertFalse(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertNotEqual(padding, cameraPadding);

  UITapGestureRecognizerMock *doubleTapGesture =
      [[UITapGestureRecognizerMock alloc] initWithTarget:nil action:nil];
  doubleTapGesture.mockTappedView = self.mapView;
  doubleTapGesture.mockTappedPoint = CGPointMake(1.0, 1.0);

  mln::EdgeInsets edgePadding = MLNEdgeInsetsFromNSEdgeInsets(contentInset) + padding;

  [self.mapView handleDoubleTapGesture:doubleTapGesture];
  _doubleTapExpectation = [self expectationWithDescription:@"Double tap gesture animation."];

  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
                   [self->_doubleTapExpectation fulfill];
                 });
  [self waitForExpectationsWithTimeout:10 handler:nil];

  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(edgePadding, cameraPadding,
                 @"When a gesture recognizer is performed camera paddings must not be changed.");
}

- (void)testHandleTwoFingerTapGesture {
  UIEdgeInsets contentInset = UIEdgeInsetsMake(1, 1, 1, 1);
  self.mapView.contentInset = contentInset;
  mln::EdgeInsets padding = MLNEdgeInsetsFromNSEdgeInsets(self.mapView.contentInset);
  auto cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(padding, cameraPadding,
                 @"MLNMapView's contentInset property should match camera's padding.");
  XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  contentInset = UIEdgeInsetsMake(20, 20, 20, 20);
  [self.mapView setCamera:self.mapView.camera
                 withDuration:0.0
      animationTimingFunction:nil
                  edgePadding:contentInset
            completionHandler:nil];
  XCTAssertFalse(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertNotEqual(padding, cameraPadding);

  UITapGestureRecognizerMock *twoFingerTap =
      [[UITapGestureRecognizerMock alloc] initWithTarget:nil action:nil];
  twoFingerTap.mockTappedView = self.mapView;
  twoFingerTap.mockTappedPoint = CGPointMake(1.0, 1.0);

  [self.mapView handleTwoFingerTapGesture:twoFingerTap];
  _twoFingerExpectation = [self expectationWithDescription:@"Two Finger tap gesture animation."];

  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
                   [self->_twoFingerExpectation fulfill];
                 });
  [self waitForExpectationsWithTimeout:10 handler:nil];

  mln::EdgeInsets edgePadding = MLNEdgeInsetsFromNSEdgeInsets(contentInset) + padding;
  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(edgePadding, cameraPadding,
                 @"When a gesture recognizer is performed camera paddings must not be changed.");
}

- (void)testHandleQuickZoomGesture {
  UIEdgeInsets contentInset = UIEdgeInsetsMake(1, 1, 1, 1);
  self.mapView.contentInset = contentInset;
  mln::EdgeInsets padding = MLNEdgeInsetsFromNSEdgeInsets(self.mapView.contentInset);
  auto cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(padding, cameraPadding,
                 @"MLNMapView's contentInset property should match camera's padding.");
  XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  contentInset = UIEdgeInsetsMake(20, 20, 20, 20);
  [self.mapView setCamera:self.mapView.camera
                 withDuration:0.0
      animationTimingFunction:nil
                  edgePadding:contentInset
            completionHandler:nil];
  XCTAssertFalse(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertNotEqual(padding, cameraPadding);

  UILongPressGestureRecognizerMock *quickZoom =
      [[UILongPressGestureRecognizerMock alloc] initWithTarget:nil action:nil];
  quickZoom.state = UIGestureRecognizerStateBegan;
  [self.mapView handleQuickZoomGesture:quickZoom];
  XCTAssertNotEqual(padding, cameraPadding);

  quickZoom.state = UIGestureRecognizerStateChanged;
  quickZoom.mockTappedPoint =
      CGPointMake(self.mapView.frame.size.width / 2, self.mapView.frame.size.height / 2);
  [self.mapView handleQuickZoomGesture:quickZoom];
  _quickZoomExpectation = [self expectationWithDescription:@"Quick zoom gesture animation."];

  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
                   [self->_quickZoomExpectation fulfill];
                 });
  [self waitForExpectationsWithTimeout:10 handler:nil];

  mln::EdgeInsets edgePadding = MLNEdgeInsetsFromNSEdgeInsets(contentInset) + padding;

  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(edgePadding, cameraPadding,
                 @"When a gesture recognizer is performed camera paddings must not be changed.");

  quickZoom.state = UIGestureRecognizerStateEnded;
  [self.mapView handleQuickZoomGesture:quickZoom];
  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(edgePadding, cameraPadding,
                 @"When a gesture recognizer is performed camera paddings must not be changed.");
}

- (void)testHandleTwoFingerDragGesture {
  UIEdgeInsets contentInset = UIEdgeInsetsMake(1, 1, 1, 1);
  self.mapView.contentInset = contentInset;
  mln::EdgeInsets padding = MLNEdgeInsetsFromNSEdgeInsets(self.mapView.contentInset);
  auto cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(padding, cameraPadding,
                 @"MLNMapView's contentInset property should match camera's padding.");
  XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  contentInset = UIEdgeInsetsMake(20, 20, 20, 20);
  [self.mapView setCamera:self.mapView.camera
                 withDuration:0.0
      animationTimingFunction:nil
                  edgePadding:contentInset
            completionHandler:nil];
  XCTAssertFalse(UIEdgeInsetsEqualToEdgeInsets(self.mapView.contentInset, contentInset));

  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertNotEqual(padding, cameraPadding);

  UIPanGestureRecognizerMock *twoFingerDrag =
      [[UIPanGestureRecognizerMock alloc] initWithTarget:nil action:nil];
  twoFingerDrag.state = UIGestureRecognizerStateBegan;
  twoFingerDrag.firstFingerPoint =
      CGPointMake(self.mapView.frame.size.width / 3, self.mapView.frame.size.height / 2);
  twoFingerDrag.secondFingerPoint =
      CGPointMake((self.mapView.frame.size.width / 2), self.mapView.frame.size.height / 2);
  twoFingerDrag.numberOfTouches = 2;
  [self.mapView handleTwoFingerDragGesture:twoFingerDrag];
  XCTAssertNotEqual(padding, cameraPadding);

  twoFingerDrag.state = UIGestureRecognizerStateChanged;
  twoFingerDrag.firstFingerPoint =
      CGPointMake(self.mapView.frame.size.width / 3, (self.mapView.frame.size.height / 2) - 10);
  twoFingerDrag.secondFingerPoint =
      CGPointMake((self.mapView.frame.size.width / 2), (self.mapView.frame.size.height / 2) - 10);
  [self.mapView handleTwoFingerDragGesture:twoFingerDrag];
  _twoFingerDragExpectation = [self expectationWithDescription:@"Quick zoom gesture animation."];

  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                 dispatch_get_main_queue(), ^{
                   [self->_twoFingerDragExpectation fulfill];
                 });
  [self waitForExpectationsWithTimeout:10 handler:nil];

  mln::EdgeInsets edgePadding = MLNEdgeInsetsFromNSEdgeInsets(contentInset) + padding;

  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(edgePadding, cameraPadding,
                 @"When a gesture recognizer is performed camera paddings must not be changed.");

  twoFingerDrag.state = UIGestureRecognizerStateEnded;
  [self.mapView handleTwoFingerDragGesture:twoFingerDrag];
  cameraPadding = self.mapView.mbglMap.getCameraOptions().padding;
  XCTAssertEqual(edgePadding, cameraPadding,
                 @"When a gesture recognizer is performed camera paddings must not be changed.");
}

@end
