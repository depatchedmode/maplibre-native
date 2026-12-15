#import <MapLibre.h>
#import <XCTest/XCTest.h>

#import "../../darwin/src/MLNGeometry_Private.h"
#import "MLNMapView_Private.h"
#import "MLNMockGestureRecognizers.h"

#include <mln/map/camera.hpp>
#include <mln/map/map.hpp>

@interface MLNMapView (MLNMapViewGestureRecognizerTests)

@property (nonatomic) BOOL isRotating;

- (void)handlePanGesture:(UIPanGestureRecognizer *)pan;
- (void)handlePinchGesture:(UIPinchGestureRecognizer *)pinch;
- (void)handleRotateGesture:(UIRotationGestureRecognizer *)rotate;
- (void)handleDoubleTapGesture:(UITapGestureRecognizer *)doubleTap;
- (void)handleTwoFingerTapGesture:(UITapGestureRecognizer *)twoFingerTap;
- (void)handleQuickZoomGesture:(UILongPressGestureRecognizer *)quickZoom;
- (void)handleTwoFingerDragGesture:(UIPanGestureRecognizer *)twoFingerDrag;

@end

/// A continuous gesture whose type MLNMapView can disable.
typedef NS_ENUM(NSUInteger, MLNTestGesture) {
  MLNTestGesturePan,
  MLNTestGesturePinch,
  MLNTestGestureRotate,
  MLNTestGestureQuickZoom,
  MLNTestGestureTwoFingerDrag,
};

/// When a test disables a gesture's type. Except between actions, it is inside one of the
/// gesture's actions, so the cancellation comes after that action returns.
typedef NS_ENUM(NSUInteger, MLNTestDisableTiming) {
  /// Between two actions, as from a button. UIKit cancels the gesture from the setter.
  MLNTestDisableTimingBetweenActions,
  /// In -mapView:regionWillChangeWithReason:animated:, from the action that begins the gesture.
  MLNTestDisableTimingRegionWillChange,
  MLNTestDisableTimingRegionIsChanging,
  /// In -mapView:shouldChangeFromCamera:toCamera:reason:, which then accepts the change.
  MLNTestDisableTimingShouldChangeAccepting,
  /// In -mapView:shouldChangeFromCamera:toCamera:reason:, which then rejects the change.
  MLNTestDisableTimingShouldChangeRejecting,
  /// In another target of the recognizer, after MLNMapView's.
  MLNTestDisableTimingRecognizerTarget,
  /// In -mapView:regionIsChangingWithReason:, which then enables the type again.
  MLNTestDisableTimingRegionIsChangingThenEnable,
  /// Between two actions, with no cancellation, and the next action is sent anyway, as when a test
  /// calls the handler directly.
  MLNTestDisableTimingWithoutCancellation,
  MLNTestDisableTimingCount,
};

static NSString *const MLNTestDisableTimingNames[] = {
    @"between actions",
    @"in regionWillChange",
    @"in regionIsChanging",
    @"in an accepting shouldChange",
    @"in a rejecting shouldChange",
    @"in a recognizer target",
    @"then enabled again in regionIsChanging",
    @"without a cancellation",
};

/// Each gesture's recognizer, reason, and the property that enables its type.
static NSString *const MLNTestRecognizerKeys[] = {@"pan", @"pinch", @"rotate", @"quickZoom",
                                                  @"twoFingerDrag"};
static NSString *const MLNTestReasons[] = {@"pan", @"pinch", @"rotate", @"oneFingerZoom", @"tilt"};
static NSString *const MLNTestEnabledKeys[] = {@"scrollEnabled", @"zoomEnabled", @"rotateEnabled",
                                               @"zoomEnabled", @"pitchEnabled"};

static NSString *MLNTestStringFromCameraChangeReason(MLNCameraChangeReason reason) {
  NSMutableArray<NSString *> *names = [NSMutableArray array];
  if (reason & MLNCameraChangeReasonProgrammatic) [names addObject:@"programmatic"];
  if (reason & MLNCameraChangeReasonResetNorth) [names addObject:@"resetNorth"];
  if (reason & MLNCameraChangeReasonGesturePan) [names addObject:@"pan"];
  if (reason & MLNCameraChangeReasonGesturePinch) [names addObject:@"pinch"];
  if (reason & MLNCameraChangeReasonGestureRotate) [names addObject:@"rotate"];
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

/// Each region will-change, is-changing and did-change, with its reason, such as `will pan`, and
/// markers for what a test does, such as `disable`.
@property (nonatomic) NSMutableArray<NSString *> *events;
/// Handlers for the next `will`, `changing` or `did` event, each called once.
@property (nonatomic) NSMutableDictionary<NSString *, void (^)(void)> *eventHandlers;
/// Called once, from the next call to -mapView:shouldChangeFromCamera:toCamera:reason:, and
/// returns its answer. Otherwise the delegate accepts every change.
@property (nonatomic, copy, nullable) BOOL (^onShouldChange)(void);
/// Another target of each gesture's recognizer, called after MLNMapView's.
@property (nonatomic)
    NSMutableDictionary<NSNumber *, void (^)(UIGestureRecognizerState)> *recognizerTargets;
@property (nonatomic) NSMutableSet<NSNumber *> *gesturesSendingActions;
/// The gestures whose cancellations UIKit holds back until their current action returns.
@property (nonatomic) NSMutableSet<NSNumber *> *heldCancellations;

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
  [self recordEvent:@"will" reason:reason];
}

- (void)mapView:(MLNMapView *)mapView regionIsChangingWithReason:(MLNCameraChangeReason)reason {
  [self recordEvent:@"changing" reason:reason];
}

- (void)mapView:(MLNMapView *)mapView
    regionDidChangeWithReason:(MLNCameraChangeReason)reason
                     animated:(BOOL)animated {
  [self recordEvent:@"did" reason:reason];
}

- (BOOL)mapView:(MLNMapView *)mapView
    shouldChangeFromCamera:(MLNMapCamera *)oldCamera
                  toCamera:(MLNMapCamera *)newCamera
                    reason:(MLNCameraChangeReason)reason {
  BOOL (^handler)(void) = self.onShouldChange;
  self.onShouldChange = nil;
  return handler ? handler() : YES;
}

// MARK: Disabling a gesture type mid-gesture

- (void)testDisablingScrollingEndsThePan {
  [self assertDisablingEndsGesture:MLNTestGesturePan];
}

- (void)testDisablingZoomingEndsThePinch {
  [self assertDisablingEndsGesture:MLNTestGesturePinch];
}

- (void)testDisablingZoomingEndsTheQuickZoom {
  [self assertDisablingEndsGesture:MLNTestGestureQuickZoom];
}

- (void)testDisablingRotationEndsTheRotation {
  [self assertDisablingEndsGesture:MLNTestGestureRotate];
}

- (void)testDisablingPitchEndsTheTwoFingerDrag {
  [self assertDisablingEndsGesture:MLNTestGestureTwoFingerDrag];
}

- (void)testEnablingZoomingFromThePinchCancellationEnablesEveryZoomRecognizer {
  [self resetMapView];
  [self installMockForGesture:MLNTestGesturePinch];
  [self sendState:UIGestureRecognizerStateBegan toGesture:MLNTestGesturePinch];
  [self sendState:UIGestureRecognizerStateChanged toGesture:MLNTestGesturePinch];
  __weak MLNMapViewGestureRecognizerTests *weakSelf = self;
  self.recognizerTargets[@(MLNTestGesturePinch)] = ^(UIGestureRecognizerState state) {
    [weakSelf.events addObject:@"enable"];
    weakSelf.mapView.zoomEnabled = YES;
  };

  [self.events addObject:@"disable"];
  self.mapView.zoomEnabled = NO;

  XCTAssertEqualObjects([self eventsAfter:@"disable"], (@[ @"did pinch", @"enable" ]), @"%@",
                        self.events);
  XCTAssertFalse(self.mapView.isGestureInProgress);
  for (NSString *key in @[ @"pinch", @"doubleTap", @"quickZoom", @"twoFingerTap" ]) {
    XCTAssertTrue([[self.mapView valueForKey:key] isEnabled], @"%@ should match zoomEnabled.", key);
  }
  [self.recognizerTargets removeAllObjects];
  [self assertGestureStillWorks:MLNTestGesturePinch context:@"pinch"];
}

- (void)testDisablingZoomingMidPinchSnapsToNorth {
  for (NSNumber *timing in
       @[ @(MLNTestDisableTimingBetweenActions), @(MLNTestDisableTimingRegionIsChanging) ]) {
    [self resetMapView];
    self.mapView.direction = 5;
    [self installMockForGesture:MLNTestGesturePinch];
    [self disableGesture:MLNTestGesturePinch
                  timing:(MLNTestDisableTiming)timing.unsignedIntegerValue];

    NSString *context = MLNTestDisableTimingNames[timing.unsignedIntegerValue];
    XCTAssertEqualObjects([self delimitersIn:[self eventsAfter:@"disable"]],
                          (@[ @"did pinch", @"will programmatic|resetNorth" ]), @"%@: %@", context,
                          self.events);
    NSPredicate *north = [NSPredicate predicateWithFormat:@"direction == 0"];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[ [[XCTNSPredicateExpectation alloc]
                                                      initWithPredicate:north
                                                                 object:self.mapView] ]
                                          timeout:5],
                   XCTWaiterResultCompleted, @"%@: direction %f", context, self.mapView.direction);
  }
}

- (void)testDisablingRotationForgetsARotationUnderTheThreshold {
  [self resetMapView];
  UIPinchGestureRecognizerMock *pinch =
      (UIPinchGestureRecognizerMock *)[self installMockForGesture:MLNTestGesturePinch];
  UIRotationGestureRecognizerMock *rotate =
      (UIRotationGestureRecognizerMock *)[self installMockForGesture:MLNTestGestureRotate];
  // Faster than the rotation, so the pinch zooms, and a rotation must reach 3° to begin.
  pinch.velocity = 5;
  [self sendState:UIGestureRecognizerStateBegan toGesture:MLNTestGesturePinch];
  rotate.state = UIGestureRecognizerStateBegan;
  rotate.rotation = MLNRadiansFromDegrees(2);
  [self sendActionForGesture:MLNTestGestureRotate];

  self.mapView.rotateEnabled = NO;
  self.mapView.rotateEnabled = YES;
  // 2.5° in all, which stays under the threshold if the first 2° are forgotten.
  rotate.state = UIGestureRecognizerStateBegan;
  rotate.rotation = MLNRadiansFromDegrees(2);
  [self sendActionForGesture:MLNTestGestureRotate];
  rotate.state = UIGestureRecognizerStateChanged;
  rotate.rotation = MLNRadiansFromDegrees(0.5);
  [self sendActionForGesture:MLNTestGestureRotate];

  XCTAssertFalse(self.mapView.isRotating, @"The second rotation should stay under the threshold.");
  XCTAssertEqualWithAccuracy(self.mapView.direction, 0, 0.001);
}

/// A deceleration that the delegate accepts runs, even if the delegate disables the gesture's type
/// while deciding.
- (void)testDisablingAGestureTypeWhileAcceptingItsDecelerationKeepsTheDeceleration {
  for (NSNumber *number in
       @[ @(MLNTestGesturePan), @(MLNTestGesturePinch), @(MLNTestGestureRotate) ]) {
    MLNTestGesture gesture = (MLNTestGesture)number.unsignedIntegerValue;
    NSString *reason = MLNTestReasons[gesture];
    [self resetMapView];
    [self installMockForGesture:gesture];
    [self sendState:UIGestureRecognizerStateBegan toGesture:gesture];
    [self sendState:UIGestureRecognizerStateChanged toGesture:gesture];
    NSString *camera = [self cameraDescription];
    XCTestExpectation *decelerated = [self expectationWithDescription:@"Deceleration ends"];
    __weak MLNMapViewGestureRecognizerTests *weakSelf = self;
    self.onShouldChange = ^BOOL {
      [weakSelf.events addObject:@"disable"];
      [weakSelf setGesture:gesture enabled:NO];
      weakSelf.eventHandlers[@"did"] = ^{
        [decelerated fulfill];
      };
      return YES;
    };
    [self setFast:YES gesture:gesture];
    [self sendState:UIGestureRecognizerStateEnded toGesture:gesture];
    [self waitForExpectations:@[ decelerated ] timeout:5];

    XCTAssertEqualObjects(
        [self delimitersIn:self.events],
        (@[ [@"will " stringByAppendingString:reason], [@"did " stringByAppendingString:reason] ]),
        @"%@: %@", reason, self.events);
    XCTAssertNotEqualObjects([self cameraDescription], camera, @"%@ should decelerate.", reason);
    XCTAssertFalse(self.mapView.isGestureInProgress);
    [self assertGestureStillWorks:gesture context:reason];
  }
}

/// Like any action of a gesture in progress, the cancellation cancels camera transitions.
- (void)testDisablingZoomingMidPinchCancelsTransitionsThatBeganDuringThePinch {
  // A pan's deceleration.
  [self resetMapView];
  [self installMockForGesture:MLNTestGesturePan];
  [self installMockForGesture:MLNTestGesturePinch];
  [self sendState:UIGestureRecognizerStateBegan toGesture:MLNTestGesturePan];
  [self sendState:UIGestureRecognizerStateBegan toGesture:MLNTestGesturePinch];
  [self sendState:UIGestureRecognizerStateChanged toGesture:MLNTestGesturePan];
  [self setFast:YES gesture:MLNTestGesturePan];
  [self sendState:UIGestureRecognizerStateEnded toGesture:MLNTestGesturePan];
  [self.events addObject:@"disable"];
  self.mapView.zoomEnabled = NO;
  [self runForSeconds:1.5];
  XCTAssertEqualObjects([self eventsAfter:@"disable"], @[ @"did pan|pinch" ], @"%@", self.events);

  // An animation from the callback that disables zooming.
  [self resetMapView];
  [self installMockForGesture:MLNTestGesturePinch];
  [self sendState:UIGestureRecognizerStateBegan toGesture:MLNTestGesturePinch];
  CLLocationCoordinate2D target = CLLocationCoordinate2DMake(10, 10);
  __weak MLNMapViewGestureRecognizerTests *weakSelf = self;
  self.eventHandlers[@"changing"] = ^{
    [weakSelf.events addObject:@"disable"];
    weakSelf.mapView.zoomEnabled = NO;
    [weakSelf.mapView setCenterCoordinate:target animated:YES];
  };
  [self sendState:UIGestureRecognizerStateChanged toGesture:MLNTestGesturePinch];
  [self runForSeconds:1.5];
  XCTAssertEqualObjects([self delimitersIn:[self eventsAfter:@"disable"]],
                        @[ @"did programmatic|pinch" ], @"%@", self.events);
  XCTAssertGreaterThan(fabs(self.mapView.centerCoordinate.latitude - target.latitude), 1,
                       @"The animation should be cancelled.");
}

// MARK: Helpers

/// Disables the gesture's type at each time, and checks that the gesture ends once, at the
/// expected point.
- (void)assertDisablingEndsGesture:(MLNTestGesture)gesture {
  for (NSUInteger timing = 0; timing < MLNTestDisableTimingCount; timing++) {
    NSString *context =
        [NSString stringWithFormat:@"%@ with its type disabled %@", MLNTestReasons[gesture],
                                   MLNTestDisableTimingNames[timing]];
    [XCTContext runActivityNamed:context
                           block:^(id<XCTActivity> activity) {
                             [self assertDisablingEndsGesture:gesture
                                                       timing:(MLNTestDisableTiming)timing
                                                      context:context];
                           }];
  }
}

- (void)assertDisablingEndsGesture:(MLNTestGesture)gesture
                            timing:(MLNTestDisableTiming)timing
                           context:(NSString *)context {
  NSString *reason = MLNTestReasons[gesture];
  NSString *changing = [@"changing " stringByAppendingString:reason];
  NSString *did = [@"did " stringByAppendingString:reason];
  BOOL enablesAgain = timing == MLNTestDisableTimingRegionIsChangingThenEnable;
  BOOL cancels = timing != MLNTestDisableTimingWithoutCancellation;
  [self resetMapView];
  UIGestureRecognizer *recognizer = [self installMockForGesture:gesture];
  // A gesture that decelerates would report its did-change later.
  [self setFast:!enablesAgain gesture:gesture];

  NSString *camera = [self disableGesture:gesture timing:timing];

  NSArray<NSString *> *expected = @[ did ];
  if (enablesAgain) {
    expected = @[ @"enable", did ];
  } else if (timing == MLNTestDisableTimingShouldChangeAccepting ||
             timing == MLNTestDisableTimingShouldChangeRejecting ||
             (timing == MLNTestDisableTimingRegionWillChange &&
              gesture == MLNTestGestureTwoFingerDrag)) {
    // The action that disables the type completes, reporting its change.
    expected = @[ changing, did ];
  }
  XCTAssertEqualObjects([self eventsAfter:@"disable"], expected, @"%@: %@", context, self.events);
  XCTAssertEqualObjects([self delimitersIn:self.events],
                        (@[ [@"will " stringByAppendingString:reason], did ]), @"%@: %@", context,
                        self.events);
  XCTAssertFalse(self.mapView.isGestureInProgress, @"%@", context);
  XCTAssertEqual([self isGestureEnabled:gesture], enablesAgain, @"%@", context);
  XCTAssertEqual(recognizer.enabled, enablesAgain || !cancels, @"%@", context);
  if (timing == MLNTestDisableTimingShouldChangeAccepting ||
      timing == MLNTestDisableTimingShouldChangeRejecting || !cancels) {
    XCTAssertEqual(![[self cameraDescription] isEqualToString:camera],
                   timing == MLNTestDisableTimingShouldChangeAccepting,
                   @"%@: the change should apply only if the delegate accepts it.", context);
  }
  [self assertGestureStillWorks:gesture context:context];
}

/// Begins the gesture, then disables its type at the time, and returns the camera from before the
/// gesture's next update.
- (NSString *)disableGesture:(MLNTestGesture)gesture timing:(MLNTestDisableTiming)timing {
  __weak MLNMapViewGestureRecognizerTests *weakSelf = self;
  void (^disable)(void) = ^{
    [weakSelf.events addObject:@"disable"];
    [weakSelf setGesture:gesture enabled:NO];
    if (timing == MLNTestDisableTimingRegionIsChangingThenEnable) {
      [weakSelf.events addObject:@"enable"];
      [weakSelf setGesture:gesture enabled:YES];
    }
  };
  if (timing == MLNTestDisableTimingRegionWillChange) self.eventHandlers[@"will"] = disable;
  [self sendState:UIGestureRecognizerStateBegan toGesture:gesture];
  if (timing == MLNTestDisableTimingRegionIsChanging ||
      timing == MLNTestDisableTimingRegionIsChangingThenEnable) {
    self.eventHandlers[@"changing"] = disable;
  } else if (timing == MLNTestDisableTimingShouldChangeAccepting ||
             timing == MLNTestDisableTimingShouldChangeRejecting) {
    self.onShouldChange = ^BOOL {
      disable();
      return timing == MLNTestDisableTimingShouldChangeAccepting;
    };
  } else if (timing == MLNTestDisableTimingRecognizerTarget) {
    self.recognizerTargets[@(gesture)] = ^(UIGestureRecognizerState state) {
      [weakSelf.recognizerTargets removeObjectForKey:@(gesture)];
      disable();
    };
  }
  if (timing == MLNTestDisableTimingWithoutCancellation) {
    UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *recognizer =
        [self recognizerForGesture:gesture];
    recognizer.enabledDidChange = nil;
    disable();
    recognizer.enabled = YES;
  }
  NSString *camera = [self cameraDescription];
  [self sendState:UIGestureRecognizerStateChanged toGesture:gesture];
  if (timing == MLNTestDisableTimingBetweenActions) disable();
  return camera;
}

/// Checks that the gesture, from the same recognizer, and then a programmatic camera change each
/// report their changes.
- (void)assertGestureStillWorks:(MLNTestGesture)gesture context:(NSString *)context {
  NSString *reason = MLNTestReasons[gesture];
  [self setGesture:gesture enabled:YES];
  [self setFast:NO gesture:gesture];
  [self.events removeAllObjects];
  [self sendState:UIGestureRecognizerStateBegan toGesture:gesture];
  [self sendState:UIGestureRecognizerStateChanged toGesture:gesture];
  [self sendState:UIGestureRecognizerStateEnded toGesture:gesture];
  NSArray<NSString *> *expected = @[
    [@"will " stringByAppendingString:reason], [@"changing " stringByAppendingString:reason],
    [@"did " stringByAppendingString:reason]
  ];
  XCTAssertEqualObjects([[NSOrderedSet orderedSetWithArray:self.events] array], expected,
                        @"%@: a later gesture: %@", context, self.events);

  [self.events removeAllObjects];
  [self.mapView setCenterCoordinate:CLLocationCoordinate2DMake(10, 10) animated:NO];
  XCTAssertEqualObjects([self delimitersIn:self.events],
                        (@[ @"will programmatic", @"did programmatic" ]),
                        @"%@: a later programmatic change", context);
}

/// Replaces the map view with a new one, and forgets all events, handlers and targets.
- (void)resetMapView {
  self.mapView.delegate = nil;
  [self.mapView removeFromSuperview];
  NSURL *styleURL = [[NSBundle bundleForClass:[self class]] URLForResource:@"one-liner"
                                                             withExtension:@"json"];
  self.mapView = [[MLNMapView alloc] initWithFrame:self.screenBounds styleURL:styleURL];
  self.mapView.zoomLevel = 16;
  self.mapView.delegate = self;
  [self.viewController.view addSubview:self.mapView];
  if (!self.mapView.style) {
    _styleLoadingExpectation =
        [self expectationWithDescription:@"Map view should finish loading style."];
    [self waitForExpectationsWithTimeout:10 handler:nil];
  }
  self.events = [NSMutableArray array];
  self.eventHandlers = [NSMutableDictionary dictionary];
  self.onShouldChange = nil;
  self.recognizerTargets = [NSMutableDictionary dictionary];
  self.gesturesSendingActions = [NSMutableSet set];
  self.heldCancellations = [NSMutableSet set];
}

- (void)recordEvent:(NSString *)kind reason:(MLNCameraChangeReason)reason {
  [self.events addObject:[NSString stringWithFormat:@"%@ %@", kind,
                                                    MLNTestStringFromCameraChangeReason(reason)]];
  void (^handler)(void) = self.eventHandlers[kind];
  [self.eventHandlers removeObjectForKey:kind];
  if (handler) handler();
}

/// Replaces the map view's recognizer for the gesture with a mock.
- (UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *)installMockForGesture:
    (MLNTestGesture)gesture {
  CGPoint center = [self mapCenter];
  UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *recognizer;
  switch (gesture) {
    case MLNTestGesturePan:
      recognizer = [[UIPanGestureRecognizerMock alloc] initWithTarget:nil action:nil];
      break;
    case MLNTestGesturePinch:
      recognizer = [[UIPinchGestureRecognizerMock alloc] initWithTarget:nil action:nil];
      ((UIPinchGestureRecognizerMock *)recognizer).locationInViewOverride = center;
      break;
    case MLNTestGestureRotate:
      recognizer = [[UIRotationGestureRecognizerMock alloc] initWithTarget:nil action:nil];
      break;
    case MLNTestGestureQuickZoom:
      recognizer = [[UILongPressGestureRecognizerMock alloc] initWithTarget:nil action:nil];
      break;
    case MLNTestGestureTwoFingerDrag: {
      UIPanGestureRecognizerMock *twoFingerDrag =
          [[UIPanGestureRecognizerMock alloc] initWithTarget:nil action:nil];
      twoFingerDrag.numberOfTouches = 2;
      twoFingerDrag.firstFingerPoint = CGPointMake(center.x - 50, center.y);
      twoFingerDrag.secondFingerPoint = CGPointMake(center.x + 50, center.y);
      recognizer = twoFingerDrag;
      break;
    }
  }
  [self.mapView setValue:recognizer forKey:MLNTestRecognizerKeys[gesture]];

  // Like UIKit, cancel the gesture when its recognizer is disabled: at once, or, if one of the
  // recognizer's actions is being sent, once that action returns.
  __weak MLNMapViewGestureRecognizerTests *weakSelf = self;
  __weak UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *weakRecognizer = recognizer;
  recognizer.enabledDidChange = ^{
    UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *disabled = weakRecognizer;
    if (disabled.enabled || (disabled.state != UIGestureRecognizerStateBegan &&
                             disabled.state != UIGestureRecognizerStateChanged)) {
      return;
    }
    if ([weakSelf.gesturesSendingActions containsObject:@(gesture)]) {
      [weakSelf.heldCancellations addObject:@(gesture)];
    } else {
      disabled.state = UIGestureRecognizerStateCancelled;
      [weakSelf sendActionForGesture:gesture];
    }
  };
  return recognizer;
}

/// Moves the gesture to the state with an input that changes the camera, and sends its action.
- (void)sendState:(UIGestureRecognizerState)state toGesture:(MLNTestGesture)gesture {
  UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *recognizer =
      [self recognizerForGesture:gesture];
  // UIKit sends no actions from a disabled recognizer.
  if (!recognizer.enabled) return;
  recognizer.state = state;
  BOOL began = state == UIGestureRecognizerStateBegan;
  CGPoint center = [self mapCenter];
  switch (gesture) {
    case MLNTestGesturePan:
      ((UIPanGestureRecognizerMock *)recognizer).translation =
          began ? CGPointZero : CGPointMake(40, 0);
      break;
    case MLNTestGesturePinch:
      ((UIPinchGestureRecognizerMock *)recognizer).scale = began ? 1 : 2;
      break;
    case MLNTestGestureRotate:
      ((UIRotationGestureRecognizerMock *)recognizer).rotation = began ? 0 : 0.5;
      break;
    case MLNTestGestureQuickZoom:
      ((UILongPressGestureRecognizerMock *)recognizer).mockTappedPoint =
          began ? center : CGPointMake(center.x, center.y + 75);
      break;
    case MLNTestGestureTwoFingerDrag:
      ((UIPanGestureRecognizerMock *)recognizer).translation =
          began ? CGPointZero : CGPointMake(0, -20);
      break;
  }
  [self sendActionForGesture:gesture];
}

/// Sends the gesture's action to MLNMapView and then to any other target, then sends any
/// cancellation held back while it did.
- (void)sendActionForGesture:(MLNTestGesture)gesture {
  UIGestureRecognizer *recognizer = [self recognizerForGesture:gesture];
  [self.gesturesSendingActions addObject:@(gesture)];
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
  void (^target)(UIGestureRecognizerState) = self.recognizerTargets[@(gesture)];
  if (target) target(recognizer.state);
  [self.gesturesSendingActions removeObject:@(gesture)];

  if ([self.heldCancellations containsObject:@(gesture)]) {
    [self.heldCancellations removeObject:@(gesture)];
    ((UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *)recognizer).state =
        UIGestureRecognizerStateCancelled;
    [self sendActionForGesture:gesture];
  }
}

/// Gives the gesture a velocity that decelerates when it ends, or none.
- (void)setFast:(BOOL)fast gesture:(MLNTestGesture)gesture {
  UIGestureRecognizer *recognizer = [self recognizerForGesture:gesture];
  switch (gesture) {
    case MLNTestGesturePan:
      ((UIPanGestureRecognizerMock *)recognizer).velocity =
          fast ? CGPointMake(1000, 0) : CGPointZero;
      break;
    case MLNTestGesturePinch:
      ((UIPinchGestureRecognizerMock *)recognizer).velocity = fast ? 5 : 0;
      break;
    case MLNTestGestureRotate:
      ((UIRotationGestureRecognizerMock *)recognizer).velocity = fast ? 10 : 0;
      break;
    case MLNTestGestureQuickZoom:
    case MLNTestGestureTwoFingerDrag:
      break;
  }
}

- (UIGestureRecognizer<MLNMockContinuousGestureRecognizer> *)recognizerForGesture:
    (MLNTestGesture)gesture {
  return [self.mapView valueForKey:MLNTestRecognizerKeys[gesture]];
}

- (BOOL)isGestureEnabled:(MLNTestGesture)gesture {
  return [[self.mapView valueForKey:MLNTestEnabledKeys[gesture]] boolValue];
}

- (void)setGesture:(MLNTestGesture)gesture enabled:(BOOL)enabled {
  [self.mapView setValue:@(enabled) forKey:MLNTestEnabledKeys[gesture]];
}

/// The events after the first one equal to the marker.
- (NSArray<NSString *> *)eventsAfter:(NSString *)marker {
  NSUInteger index = [self.events indexOfObject:marker];
  if (index == NSNotFound) return @[ @"(no marker)" ];
  return [self.events subarrayWithRange:NSMakeRange(index + 1, self.events.count - index - 1)];
}

/// The will-changes and did-changes among the events.
- (NSArray<NSString *> *)delimitersIn:(NSArray<NSString *> *)events {
  return [events
      filteredArrayUsingPredicate:
          [NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'will ' OR SELF BEGINSWITH 'did '"]];
}

- (NSString *)cameraDescription {
  MLNMapCamera *camera = self.mapView.camera;
  return [NSString stringWithFormat:@"%.6f,%.6f z%.4f %.3f° pitch %.3f°",
                                    camera.centerCoordinate.latitude,
                                    camera.centerCoordinate.longitude, self.mapView.zoomLevel,
                                    camera.heading, camera.pitch];
}

- (CGPoint)mapCenter {
  return CGPointMake(CGRectGetMidX(self.mapView.bounds), CGRectGetMidY(self.mapView.bounds));
}

- (void)runForSeconds:(NSTimeInterval)seconds {
  [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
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
