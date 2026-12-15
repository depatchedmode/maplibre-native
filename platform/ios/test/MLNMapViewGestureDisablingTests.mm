#import <MapLibre.h>
#import <XCTest/XCTest.h>

#import "MLNMockGestureRecognizers.h"

@interface MLNMapView (MLNMapViewGestureDisablingTests)
@property (nonatomic) BOOL isRotating;
@end

/// A continuous gesture whose type a test disables. For each: MLNMapView's recognizer and handler,
/// the property that enables its type, and its camera change reason.
typedef NS_ENUM(NSUInteger, MLNTestGesture) {
  MLNTestGesturePan,
  MLNTestGesturePinch,
  MLNTestGestureRotate,
  MLNTestGestureQuickZoom,
  MLNTestGestureTwoFingerDrag,
  MLNTestGestureCount,
};
static NSString *const MLNTestRecognizerKeys[] = {@"pan", @"pinch", @"rotate", @"quickZoom",
                                                  @"twoFingerDrag"};
static NSString *const MLNTestHandlers[] = {
    @"handlePanGesture:", @"handlePinchGesture:", @"handleRotateGesture:",
    @"handleQuickZoomGesture:", @"handleTwoFingerDragGesture:"};
static NSString *const MLNTestTypeKeys[] = {@"scrollEnabled", @"zoomEnabled", @"rotateEnabled",
                                            @"zoomEnabled", @"pitchEnabled"};
static const MLNCameraChangeReason MLNTestReasons[] = {
    MLNCameraChangeReasonGesturePan, MLNCameraChangeReasonGesturePinch,
    MLNCameraChangeReasonGestureRotate, MLNCameraChangeReasonGestureOneFingerZoom,
    MLNCameraChangeReasonGestureTilt};

/// When a test disables a gesture's type, after the gesture began. If that is inside one of the
/// gesture's actions, UIKit cancels the gesture once the action returns.
typedef NS_ENUM(NSUInteger, MLNTestTiming) {
  /// UIKit cancels the gesture from the setter.
  MLNTestTimingBetweenActions,
  MLNTestTimingRegionWillChange,
  MLNTestTimingRegionIsChanging,
  MLNTestTimingShouldChangeAccepting,
  MLNTestTimingShouldChangeRejecting,
  /// Disabled and enabled again in -mapView:regionIsChangingWithReason:. UIKit still cancels it.
  MLNTestTimingOffAndOn,
  MLNTestTimingCount,
};
static NSString *const MLNTestTimingNames[] = {
    @"between actions",
    @"in regionWillChange",
    @"in regionIsChanging",
    @"in an accepting shouldChange",
    @"in a rejecting shouldChange",
    @"and enabled again in regionIsChanging",
};

/// An event such as `will pan|pinch`.
static NSString *MLNTestEvent(NSString *kind, MLNCameraChangeReason reason) {
  NSArray<NSString *> *names = @[
    @"programmatic", @"resetNorth", @"pan", @"pinch", @"rotate", @"oneFingerZoom", @"tilt",
    @"transitionCancelled"
  ];
  MLNCameraChangeReason bits[] = {
      MLNCameraChangeReasonProgrammatic,  MLNCameraChangeReasonResetNorth,
      MLNCameraChangeReasonGesturePan,    MLNCameraChangeReasonGesturePinch,
      MLNCameraChangeReasonGestureRotate, MLNCameraChangeReasonGestureOneFingerZoom,
      MLNCameraChangeReasonGestureTilt,   MLNCameraChangeReasonTransitionCancelled};
  NSMutableArray<NSString *> *present = [NSMutableArray array];
  for (NSUInteger i = 0; i < names.count; i++) {
    if (reason & bits[i]) [present addObject:names[i]];
    reason &= ~bits[i];
  }
  if (reason) [present addObject:[NSString stringWithFormat:@"0x%lx", (unsigned long)reason]];
  return [NSString stringWithFormat:@"%@ %@", kind, [present componentsJoinedByString:@"|"]];
}

@class MLNMapViewGestureDisablingTests;
/// The running test, which the mocks below tell when they are enabled or disabled.
static __weak MLNMapViewGestureDisablingTests *MLNTestCurrent;

@interface MLNMapViewGestureDisablingTests : XCTestCase <MLNMapViewDelegate>
- (void)recognizerDidSetEnabled:(UIGestureRecognizer *)recognizer;
@end

@interface MLNTestPanMock : UIPanGestureRecognizerMock
@property (nonatomic) CGPoint translation;
@property (nonatomic) CGPoint velocity;
@end
@implementation MLNTestPanMock
- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  [MLNTestCurrent recognizerDidSetEnabled:self];
}
- (CGPoint)translationInView:(UIView *)view {
  return self.translation;
}
- (void)setTranslation:(CGPoint)translation inView:(UIView *)view {
  self.translation = translation;
}
- (CGPoint)velocityInView:(UIView *)view {
  return self.velocity;
}
@end

@interface MLNTestPinchMock : UIPinchGestureRecognizerMock
@end
@implementation MLNTestPinchMock
- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  [MLNTestCurrent recognizerDidSetEnabled:self];
}
@end

@interface MLNTestRotationMock : UIRotationGestureRecognizerMock
@property (nonatomic, readwrite) CGFloat velocity;
@end
@implementation MLNTestRotationMock
@synthesize velocity;
- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  [MLNTestCurrent recognizerDidSetEnabled:self];
}
@end

@interface MLNTestLongPressMock : UILongPressGestureRecognizerMock
@end
@implementation MLNTestLongPressMock
- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  [MLNTestCurrent recognizerDidSetEnabled:self];
}
@end

/// Checks what happens when a continuous gesture's type is disabled while the gesture is in
/// progress. The tests send actions to MLNMapView's handlers as UIKit would, including the
/// cancellation that UIKit sends when a recognizer in progress is disabled.
@interface MLNMapViewGestureDisablingTests ()
@property (nonatomic) MLNMapView *mapView;
@property (nonatomic) UIWindow *window;
@property (nonatomic) XCTestExpectation *styleLoadingExpectation;
/// Each region will-change, is-changing and did-change, such as `will pan`, and markers that tests
/// add, such as `disable`.
@property (nonatomic) NSMutableArray<NSString *> *events;
/// Called once, at the next `will`, `changing` or `did` event.
@property (nonatomic) NSMutableDictionary<NSString *, dispatch_block_t> *nextEventHandlers;
/// Called once, from the next -mapView:shouldChangeFromCamera:toCamera:reason:, and returns its
/// answer. Otherwise the delegate accepts every change.
@property (nonatomic, copy, nullable) BOOL (^shouldChange)(void);
/// Another target of every recognizer, called after MLNMapView's.
@property (nonatomic, copy, nullable) dispatch_block_t otherTarget;
/// Whether disabling a recognizer in progress cancels its gesture, as UIKit does. Off, a test calls
/// the handlers as upstream's MLNMapViewZoomTests does.
@property (nonatomic) BOOL cancelsDisabledGestures;
/// The recognizers whose actions are being sent, and those whose cancellations wait for that.
@property (nonatomic) NSMutableSet<UIGestureRecognizer *> *sendingRecognizers;
@property (nonatomic) NSMutableSet<UIGestureRecognizer *> *heldCancellations;
@end

@implementation MLNMapViewGestureDisablingTests

- (void)setUp {
  [super setUp];
  [MLNSettings setApiKey:@"pk.feedcafedeadbeefbadebede"];
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  [self.window makeKeyAndVisible];
  MLNTestCurrent = self;
  [self resetMapView];
}

- (void)tearDown {
  MLNTestCurrent = nil;
  self.mapView = nil;
  self.window = nil;
  [MLNSettings setApiKey:nil];
  [super tearDown];
}

/// Replaces the map view, and forgets all events, handlers and targets.
- (void)resetMapView {
  [self.mapView removeFromSuperview];
  NSURL *styleURL = [[NSBundle bundleForClass:[self class]] URLForResource:@"one-liner"
                                                             withExtension:@"json"];
  self.mapView = [[MLNMapView alloc] initWithFrame:self.window.bounds styleURL:styleURL];
  self.mapView.zoomLevel = 16;
  self.mapView.delegate = self;
  [self.window addSubview:self.mapView];
  if (!self.mapView.style) {
    self.styleLoadingExpectation = [self expectationWithDescription:@"The style should load."];
    [self waitForExpectations:@[ self.styleLoadingExpectation ] timeout:10];
  }
  self.events = [NSMutableArray array];
  self.nextEventHandlers = [NSMutableDictionary dictionary];
  self.shouldChange = nil;
  self.otherTarget = nil;
  self.cancelsDisabledGestures = YES;
  self.sendingRecognizers = [NSMutableSet set];
  self.heldCancellations = [NSMutableSet set];
}

// MARK: Tests

- (void)testDisablingAGestureTypeEndsItsGesture {
  for (NSUInteger gesture = 0; gesture < MLNTestGestureCount; gesture++) {
    [self assertDisablingEndsGesture:(MLNTestGesture)gesture];
  }
}

/// MLNMapViewZoomTests' testZoomEnabled, for each gesture and through its end: while the type is
/// disabled, an update is ignored; enabled again, the gesture goes on and ends once. Then a gesture
/// that begins while the type is disabled is ignored through its end.
- (void)testAnUpdateWhileTheTypeIsDisabledIsIgnored {
  for (NSUInteger i = 0; i < MLNTestGestureCount; i++) {
    MLNTestGesture gesture = (MLNTestGesture)i;
    NSString *context = MLNTestRecognizerKeys[gesture];
    [self resetMapView];
    self.cancelsDisabledGestures = NO;
    [self installGesture:gesture];
    [self send:UIGestureRecognizerStateBegan to:gesture];
    [self setType:gesture enabled:NO];
    NSString *camera = [self cameraDescription];
    [self send:UIGestureRecognizerStateChanged to:gesture];
    XCTAssertEqualObjects([self cameraDescription], camera, @"%@", context);

    [self setType:gesture enabled:YES];
    [self send:UIGestureRecognizerStateChanged to:gesture];
    XCTAssertNotEqualObjects([self cameraDescription], camera, @"%@", context);
    [self send:UIGestureRecognizerStateEnded to:gesture];
    XCTAssertEqualObjects([self delimiters], ([self willAndDid:MLNTestReasons[gesture]]), @"%@",
                          context);
    XCTAssertFalse(self.mapView.isGestureInProgress, @"%@", context);

    // A gesture that begins while the type is disabled is ignored, including its end.
    [self setType:gesture enabled:NO];
    [self.events removeAllObjects];
    [self send:UIGestureRecognizerStateBegan to:gesture];
    [self send:UIGestureRecognizerStateCancelled to:gesture];
    XCTAssertEqualObjects(self.events, @[], @"%@: began while disabled", context);
    XCTAssertFalse(self.mapView.isGestureInProgress, @"%@: began while disabled", context);
  }
}

/// The pinch's cancellation comes from inside the setter, and its did-change enables zooming again.
- (void)testEnablingZoomingFromThePinchCancellationEnablesEveryZoomRecognizer {
  [self installGesture:MLNTestGesturePinch];
  [self send:UIGestureRecognizerStateBegan to:MLNTestGesturePinch];
  [self send:UIGestureRecognizerStateChanged to:MLNTestGesturePinch];
  __weak MLNMapViewGestureDisablingTests *weakSelf = self;
  self.nextEventHandlers[@"did"] = ^{
    [weakSelf.events addObject:@"enable"];
    weakSelf.mapView.zoomEnabled = YES;
  };
  [self.events addObject:@"disable"];
  self.mapView.zoomEnabled = NO;

  XCTAssertEqualObjects([self eventsAfter:@"disable"], (@[ @"did pinch", @"enable" ]));
  XCTAssertTrue(self.mapView.zoomEnabled);
  for (NSString *key in @[ @"pinch", @"doubleTap", @"quickZoom", @"twoFingerTap" ]) {
    XCTAssertTrue([[self.mapView valueForKey:key] isEnabled], @"%@", key);
  }
  [self assertGestureStillWorks:MLNTestGesturePinch context:@"enabled again"];
}

/// A map view decoded from a storyboard has no recognizers until -awakeFromNib, and Interface
/// Builder can set allowsZooming before then.
- (void)testSettingZoomEnabledBeforeTheRecognizersExist {
  NSError *error;
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:[[UIView alloc] init]
                                       requiringSecureCoding:NO
                                                       error:&error];
  XCTAssertNotNil(data, @"%@", error);
  NSKeyedUnarchiver *coder = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:&error];
  XCTAssertNotNil(coder, @"%@", error);
  coder.requiresSecureCoding = NO;
  [coder setClass:MLNMapView.class forClassName:@"UIView"];
  MLNMapView *mapView = [coder decodeObjectForKey:NSKeyedArchiveRootObjectKey];
  [coder finishDecoding];
  XCTAssertNil([mapView valueForKey:@"pinch"]);

  XCTAssertNoThrow(mapView.zoomEnabled = NO);
  XCTAssertFalse(mapView.zoomEnabled);
}

- (void)testDisablingZoomingMidPinchSnapsToNorth {
  for (NSNumber *timing in @[ @(MLNTestTimingBetweenActions), @(MLNTestTimingRegionIsChanging) ]) {
    NSString *context = MLNTestTimingNames[timing.unsignedIntegerValue];
    [self resetMapView];
    self.mapView.direction = 5;
    [self.events removeAllObjects];
    [self installGesture:MLNTestGesturePinch];
    [self disableGesture:MLNTestGesturePinch timing:(MLNTestTiming)timing.unsignedIntegerValue];

    XCTAssertEqualObjects([self delimiters],
                          (@[ @"will pinch", @"did pinch", @"will programmatic|resetNorth" ]),
                          @"%@", context);
    XCTestExpectation *snapped = [self expectationWithDescription:@"The map snaps to north."];
    self.nextEventHandlers[@"did"] = ^{
      [snapped fulfill];
    };
    [self waitForExpectations:@[ snapped ] timeout:5];
    XCTAssertEqual(self.mapView.direction, 0, @"%@", context);
  }
}

- (void)testDisablingRotationForgetsItsProgressTowardTheThreshold {
  for (NSNumber *enablesAgain in @[ @NO, @YES ]) {
    [self resetMapView];
    UIPinchGestureRecognizerMock *pinch = (id)[self installGesture:MLNTestGesturePinch];
    UIRotationGestureRecognizerMock *rotate = (id)[self installGesture:MLNTestGestureRotate];
    // Faster than the rotation, so the pinch zooms, and a rotation must reach 3° to begin.
    pinch.velocity = 5;
    [self send:UIGestureRecognizerStateBegan to:MLNTestGesturePinch];
    // A target of the rotation disables rotation, and maybe enables it again, before UIKit cancels
    // the rotation.
    __weak MLNMapViewGestureDisablingTests *weakSelf = self;
    self.otherTarget = ^{
      weakSelf.otherTarget = nil;
      weakSelf.mapView.rotateEnabled = NO;
      weakSelf.mapView.rotateEnabled = enablesAgain.boolValue;
    };
    rotate.state = UIGestureRecognizerStateBegan;
    rotate.rotation = MLNRadiansFromDegrees(2);
    [self sendActionTo:MLNTestGestureRotate];

    // 2.5° in all, which stays under the threshold if the first 2° are forgotten.
    self.mapView.rotateEnabled = YES;
    rotate.state = UIGestureRecognizerStateBegan;
    rotate.rotation = MLNRadiansFromDegrees(2);
    [self sendActionTo:MLNTestGestureRotate];
    rotate.state = UIGestureRecognizerStateChanged;
    rotate.rotation = MLNRadiansFromDegrees(0.5);
    [self sendActionTo:MLNTestGestureRotate];

    XCTAssertFalse(self.mapView.isRotating, @"enabled again: %@", enablesAgain);
    XCTAssertEqual(self.mapView.direction, 0, @"enabled again: %@", enablesAgain);
  }
}

// MARK: Assertions

/// Disables the gesture's type at each time, and checks that the gesture ends once, at once.
- (void)assertDisablingEndsGesture:(MLNTestGesture)gesture {
  for (NSUInteger i = 0; i < MLNTestTimingCount; i++) {
    MLNTestTiming timing = (MLNTestTiming)i;
    NSString *context =
        [NSString stringWithFormat:@"%@, type disabled %@", MLNTestRecognizerKeys[gesture],
                                   MLNTestTimingNames[timing]];
    [self resetMapView];
    [self installGesture:gesture];
    // A gesture that decelerates would report its did-change later.
    [self setFast:YES gesture:gesture];
    NSString *camera = [self disableGesture:gesture timing:timing];

    MLNCameraChangeReason reason = MLNTestReasons[gesture];
    NSArray<NSString *> *expected = @[ MLNTestEvent(@"did", reason) ];
    BOOL asksShouldChange = timing == MLNTestTimingShouldChangeAccepting ||
                            timing == MLNTestTimingShouldChangeRejecting;
    if (timing == MLNTestTimingOffAndOn) {
      expected = @[ @"enable", MLNTestEvent(@"did", reason) ];
    } else if (asksShouldChange || (timing == MLNTestTimingRegionWillChange &&
                                    gesture == MLNTestGestureTwoFingerDrag)) {
      // The action completes. A two-finger drag's first action also updates the camera.
      expected = @[ MLNTestEvent(@"changing", reason), MLNTestEvent(@"did", reason) ];
    }
    XCTAssertEqualObjects([self eventsAfter:@"disable"], expected, @"%@", context);
    XCTAssertEqualObjects([self delimiters], [self willAndDid:reason], @"%@", context);
    XCTAssertFalse(self.mapView.isGestureInProgress, @"%@", context);
    if (asksShouldChange) {
      XCTAssertEqual(![[self cameraDescription] isEqualToString:camera],
                     timing == MLNTestTimingShouldChangeAccepting,
                     @"%@: the update applies only if the delegate accepts it.", context);
    }
    [self assertGestureStillWorks:gesture context:context];
  }
}

/// Checks that a new gesture from the same recognizer, then a programmatic camera change, report
/// their changes.
- (void)assertGestureStillWorks:(MLNTestGesture)gesture context:(NSString *)context {
  [self setType:gesture enabled:YES];
  [self setFast:NO gesture:gesture];
  [self.events removeAllObjects];
  [self send:UIGestureRecognizerStateBegan to:gesture];
  [self send:UIGestureRecognizerStateChanged to:gesture];
  [self send:UIGestureRecognizerStateEnded to:gesture];
  MLNCameraChangeReason reason = MLNTestReasons[gesture];
  NSMutableArray *expected = [[self willAndDid:reason] mutableCopy];
  [expected insertObject:MLNTestEvent(@"changing", reason) atIndex:1];
  if (gesture == MLNTestGestureTwoFingerDrag) {
    // Its first action also updates the camera.
    [expected insertObject:MLNTestEvent(@"changing", reason) atIndex:1];
  }
  XCTAssertEqualObjects(self.events, expected, @"%@: a later gesture", context);

  [self.events removeAllObjects];
  CLLocationCoordinate2D center = self.mapView.centerCoordinate;
  [self.mapView
      setCenterCoordinate:CLLocationCoordinate2DMake(center.latitude + 1, center.longitude)
                 animated:NO];
  XCTAssertEqualObjects([self delimiters], [self willAndDid:MLNCameraChangeReasonProgrammatic],
                        @"%@: a later programmatic change", context);
}

// MARK: Gestures

/// Begins and updates the gesture, disabling its type at the time, and returns the camera from
/// before the update.
- (NSString *)disableGesture:(MLNTestGesture)gesture timing:(MLNTestTiming)timing {
  __weak MLNMapViewGestureDisablingTests *weakSelf = self;
  dispatch_block_t disable = ^{
    [weakSelf.events addObject:@"disable"];
    [weakSelf setType:gesture enabled:NO];
    if (timing == MLNTestTimingOffAndOn) {
      [weakSelf.events addObject:@"enable"];
      [weakSelf setType:gesture enabled:YES];
    }
  };
  if (timing == MLNTestTimingRegionWillChange) self.nextEventHandlers[@"will"] = disable;
  [self send:UIGestureRecognizerStateBegan to:gesture];
  if (timing == MLNTestTimingRegionIsChanging || timing == MLNTestTimingOffAndOn) {
    self.nextEventHandlers[@"changing"] = disable;
  } else if (timing == MLNTestTimingShouldChangeAccepting ||
             timing == MLNTestTimingShouldChangeRejecting) {
    self.shouldChange = ^BOOL {
      disable();
      return timing == MLNTestTimingShouldChangeAccepting;
    };
  }
  NSString *camera = [self cameraDescription];
  [self send:UIGestureRecognizerStateChanged to:gesture];
  if (timing == MLNTestTimingBetweenActions) disable();
  return camera;
}

/// Replaces the map view's recognizer for the gesture with a mock, and returns it.
- (UIGestureRecognizer *)installGesture:(MLNTestGesture)gesture {
  CGPoint center = [self mapCenter];
  UIGestureRecognizer *recognizer;
  if (gesture == MLNTestGesturePan) {
    recognizer = [[MLNTestPanMock alloc] initWithTarget:nil action:nil];
  } else if (gesture == MLNTestGesturePinch) {
    MLNTestPinchMock *pinch = [[MLNTestPinchMock alloc] initWithTarget:nil action:nil];
    pinch.locationInViewOverride = center;
    recognizer = pinch;
  } else if (gesture == MLNTestGestureRotate) {
    recognizer = [[MLNTestRotationMock alloc] initWithTarget:nil action:nil];
  } else if (gesture == MLNTestGestureQuickZoom) {
    recognizer = [[MLNTestLongPressMock alloc] initWithTarget:nil action:nil];
  } else {
    MLNTestPanMock *drag = [[MLNTestPanMock alloc] initWithTarget:nil action:nil];
    drag.numberOfTouches = 2;
    drag.firstFingerPoint = CGPointMake(center.x - 50, center.y);
    drag.secondFingerPoint = CGPointMake(center.x + 50, center.y);
    recognizer = drag;
  }
  [self.mapView setValue:recognizer forKey:MLNTestRecognizerKeys[gesture]];
  return recognizer;
}

/// Moves the gesture to the state, with an input that changes the camera, and sends its action.
- (void)send:(UIGestureRecognizerState)state to:(MLNTestGesture)gesture {
  id recognizer = [self.mapView valueForKey:MLNTestRecognizerKeys[gesture]];
  // UIKit sends no actions from a disabled recognizer.
  if (self.cancelsDisabledGestures && ![recognizer isEnabled]) return;
  [recognizer setState:state];
  BOOL began = state == UIGestureRecognizerStateBegan;
  CGPoint center = [self mapCenter];
  if (gesture == MLNTestGesturePan) {
    [(MLNTestPanMock *)recognizer setTranslation:began ? CGPointZero : CGPointMake(40, 0)];
  } else if (gesture == MLNTestGesturePinch) {
    [(MLNTestPinchMock *)recognizer setScale:began ? 1 : 2];
  } else if (gesture == MLNTestGestureRotate) {
    [(MLNTestRotationMock *)recognizer setRotation:began ? 0 : 0.5];
  } else if (gesture == MLNTestGestureQuickZoom) {
    [(MLNTestLongPressMock *)recognizer
        setMockTappedPoint:began ? center : CGPointMake(center.x, center.y + 75)];
  } else {
    [(MLNTestPanMock *)recognizer setTranslation:began ? CGPointZero : CGPointMake(0, -20)];
  }
  [self sendActionTo:gesture];
}

/// Sends the gesture's action to MLNMapView, then to the other target, then sends any cancellation
/// held back meanwhile.
- (void)sendActionTo:(MLNTestGesture)gesture {
  id recognizer = [self.mapView valueForKey:MLNTestRecognizerKeys[gesture]];
  [self.sendingRecognizers addObject:recognizer];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
  [self.mapView performSelector:NSSelectorFromString(MLNTestHandlers[gesture])
                     withObject:recognizer];
#pragma clang diagnostic pop
  if (self.otherTarget) self.otherTarget();
  [self.sendingRecognizers removeObject:recognizer];
  if ([self.heldCancellations containsObject:recognizer]) {
    [self.heldCancellations removeObject:recognizer];
    [recognizer setState:UIGestureRecognizerStateCancelled];
    [self sendActionTo:gesture];
  }
}

/// Like UIKit, cancels a gesture in progress when its recognizer is disabled: at once, or, if its
/// action is being sent, once that action returns, even if it is enabled again meanwhile.
- (void)recognizerDidSetEnabled:(UIGestureRecognizer *)recognizer {
  if (!self.cancelsDisabledGestures || recognizer.enabled ||
      (recognizer.state != UIGestureRecognizerStateBegan &&
       recognizer.state != UIGestureRecognizerStateChanged)) {
    return;
  }
  if ([self.sendingRecognizers containsObject:recognizer]) {
    [self.heldCancellations addObject:recognizer];
    return;
  }
  [(id)recognizer setState:UIGestureRecognizerStateCancelled];
  for (NSUInteger gesture = 0; gesture < MLNTestGestureCount; gesture++) {
    if ([self.mapView valueForKey:MLNTestRecognizerKeys[gesture]] == recognizer) {
      [self sendActionTo:(MLNTestGesture)gesture];
    }
  }
}

/// Gives the gesture a velocity that decelerates when it ends, or none.
- (void)setFast:(BOOL)fast gesture:(MLNTestGesture)gesture {
  id recognizer = [self.mapView valueForKey:MLNTestRecognizerKeys[gesture]];
  if (gesture == MLNTestGesturePan) {
    ((MLNTestPanMock *)recognizer).velocity = fast ? CGPointMake(1000, 0) : CGPointZero;
  } else if (gesture == MLNTestGesturePinch) {
    ((MLNTestPinchMock *)recognizer).velocity = fast ? 5 : 0;
  } else if (gesture == MLNTestGestureRotate) {
    ((MLNTestRotationMock *)recognizer).velocity = fast ? 10 : 0;
  }
}

- (void)setType:(MLNTestGesture)gesture enabled:(BOOL)enabled {
  [self.mapView setValue:@(enabled) forKey:MLNTestTypeKeys[gesture]];
}

// MARK: Events

- (void)mapView:(MLNMapView *)mapView didFinishLoadingStyle:(MLNStyle *)style {
  [self.styleLoadingExpectation fulfill];
}

- (void)mapView:(MLNMapView *)mapView
    regionWillChangeWithReason:(MLNCameraChangeReason)reason
                      animated:(BOOL)animated {
  [self record:@"will" reason:reason];
}

- (void)mapView:(MLNMapView *)mapView regionIsChangingWithReason:(MLNCameraChangeReason)reason {
  [self record:@"changing" reason:reason];
}

- (void)mapView:(MLNMapView *)mapView
    regionDidChangeWithReason:(MLNCameraChangeReason)reason
                     animated:(BOOL)animated {
  [self record:@"did" reason:reason];
}

- (BOOL)mapView:(MLNMapView *)mapView
    shouldChangeFromCamera:(MLNMapCamera *)oldCamera
                  toCamera:(MLNMapCamera *)newCamera
                    reason:(MLNCameraChangeReason)reason {
  BOOL (^shouldChange)(void) = self.shouldChange;
  self.shouldChange = nil;
  return shouldChange ? shouldChange() : YES;
}

- (void)record:(NSString *)kind reason:(MLNCameraChangeReason)reason {
  [self.events addObject:MLNTestEvent(kind, reason)];
  dispatch_block_t handler = self.nextEventHandlers[kind];
  [self.nextEventHandlers removeObjectForKey:kind];
  if (handler) handler();
}

- (NSArray<NSString *> *)willAndDid:(MLNCameraChangeReason)reason {
  return @[ MLNTestEvent(@"will", reason), MLNTestEvent(@"did", reason) ];
}

- (NSArray<NSString *> *)eventsAfter:(NSString *)marker {
  NSUInteger index = [self.events indexOfObject:marker];
  if (index == NSNotFound) return @[ @"(no marker)" ];
  return [self.events subarrayWithRange:NSMakeRange(index + 1, self.events.count - index - 1)];
}

/// Every will-change and did-change event.
- (NSArray<NSString *> *)delimiters {
  return [self.events
      filteredArrayUsingPredicate:
          [NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'will ' OR SELF BEGINSWITH 'did '"]];
}

- (NSString *)cameraDescription {
  MLNMapCamera *camera = self.mapView.camera;
  return
      [NSString stringWithFormat:@"%.6f,%.6f z%.4f %.3f° %.3f°", camera.centerCoordinate.latitude,
                                 camera.centerCoordinate.longitude, self.mapView.zoomLevel,
                                 camera.heading, camera.pitch];
}

- (CGPoint)mapCenter {
  return CGPointMake(CGRectGetMidX(self.mapView.bounds), CGRectGetMidY(self.mapView.bounds));
}

@end
