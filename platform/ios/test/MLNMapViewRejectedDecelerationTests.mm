#import <MapLibre.h>
#import <XCTest/XCTest.h>

#import "MLNMockGestureRecognizers.h"

@interface MLNMapView (MLNMapViewRejectedDecelerationTests)
- (void)handlePanGesture:(UIPanGestureRecognizer *)pan;
- (void)handleRotateGesture:(UIRotationGestureRecognizer *)rotate;
@end

/// A pan fast enough to decelerate when it ends.
@interface MLNFastPanGestureRecognizerMock : UIPanGestureRecognizerMock
@end

@implementation MLNFastPanGestureRecognizerMock
- (CGPoint)velocityInView:(UIView *)view {
  return CGPointMake(1000, 0);
}
@end

/// A rotation fast enough to decelerate when it ends.
@interface MLNFastRotationGestureRecognizerMock : UIRotationGestureRecognizerMock
@end

@implementation MLNFastRotationGestureRecognizerMock
- (CGFloat)velocity {
  return 10;
}
@end

/// Checks that a gesture whose deceleration the delegate rejects still ends.
@interface MLNMapViewRejectedDecelerationTests : XCTestCase <MLNMapViewDelegate>
@property (nonatomic) MLNMapView *mapView;
@property (nonatomic) UIWindow *window;
@property (nonatomic) XCTestExpectation *styleLoadingExpectation;
/// Each region will-change and did-change, such as `will pan` and `did pan`.
@property (nonatomic) NSMutableArray<NSString *> *events;
/// Whether the delegate rejects camera changes from gestures.
@property (nonatomic) BOOL rejectsChanges;
@end

@implementation MLNMapViewRejectedDecelerationTests

- (void)setUp {
  [super setUp];
  [MLNSettings setApiKey:@"pk.feedcafedeadbeefbadebede"];
  NSURL *styleURL = [[NSBundle bundleForClass:[self class]] URLForResource:@"one-liner"
                                                             withExtension:@"json"];
  self.mapView = [[MLNMapView alloc] initWithFrame:UIScreen.mainScreen.bounds styleURL:styleURL];
  self.mapView.zoomLevel = 16;
  self.mapView.delegate = self;
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  [self.window addSubview:self.mapView];
  [self.window makeKeyAndVisible];
  if (!self.mapView.style) {
    self.styleLoadingExpectation = [self expectationWithDescription:@"The style should load."];
    [self waitForExpectationsWithTimeout:10 handler:nil];
  }
  self.events = [NSMutableArray array];
}

- (void)tearDown {
  self.mapView = nil;
  self.window = nil;
  [MLNSettings setApiKey:nil];
  [super tearDown];
}

- (void)mapView:(MLNMapView *)mapView didFinishLoadingStyle:(MLNStyle *)style {
  [self.styleLoadingExpectation fulfill];
}

- (void)mapView:(MLNMapView *)mapView
    regionWillChangeWithReason:(MLNCameraChangeReason)reason
                      animated:(BOOL)animated {
  [self.events addObject:[@"will " stringByAppendingString:[self nameOfReason:reason]]];
}

- (void)mapView:(MLNMapView *)mapView
    regionDidChangeWithReason:(MLNCameraChangeReason)reason
                     animated:(BOOL)animated {
  [self.events addObject:[@"did " stringByAppendingString:[self nameOfReason:reason]]];
}

- (BOOL)mapView:(MLNMapView *)mapView
    shouldChangeFromCamera:(MLNMapCamera *)oldCamera
                  toCamera:(MLNMapCamera *)newCamera
                    reason:(MLNCameraChangeReason)reason {
  return !self.rejectsChanges;
}

- (void)testRejectingThePanDecelerationEndsThePan {
  UIPanGestureRecognizerMock *pan = [[MLNFastPanGestureRecognizerMock alloc] initWithTarget:nil
                                                                                     action:nil];
  [self.mapView setValue:pan forKey:@"pan"];
  for (NSNumber *state in @[
         @(UIGestureRecognizerStateBegan), @(UIGestureRecognizerStateChanged),
         @(UIGestureRecognizerStateEnded)
       ]) {
    pan.state = (UIGestureRecognizerState)state.integerValue;
    // Reject only the deceleration.
    self.rejectsChanges = pan.state == UIGestureRecognizerStateEnded;
    [self.mapView handlePanGesture:pan];
  }
  [self assertGestureEndedWithReason:@"pan"];
}

- (void)testRejectingTheRotationDecelerationEndsTheRotation {
  UIRotationGestureRecognizerMock *rotate =
      [[MLNFastRotationGestureRecognizerMock alloc] initWithTarget:nil action:nil];
  [self.mapView setValue:rotate forKey:@"rotate"];
  for (NSNumber *state in @[
         @(UIGestureRecognizerStateBegan), @(UIGestureRecognizerStateChanged),
         @(UIGestureRecognizerStateEnded)
       ]) {
    rotate.state = (UIGestureRecognizerState)state.integerValue;
    rotate.rotation = 0.5;
    // Reject only the deceleration.
    self.rejectsChanges = rotate.state == UIGestureRecognizerStateEnded;
    [self.mapView handleRotateGesture:rotate];
  }
  [self assertGestureEndedWithReason:@"rotate"];
}

/// Checks that the gesture reported its did-change at once, without
/// deceleration, and that the map view still reports a programmatic camera
/// change.
- (void)assertGestureEndedWithReason:(NSString *)reason {
  XCTAssertEqualObjects(
      self.events,
      (@[ [@"will " stringByAppendingString:reason], [@"did " stringByAppendingString:reason] ]));
  XCTAssertFalse(self.mapView.isGestureInProgress);

  [self.events removeAllObjects];
  [self.mapView setCenterCoordinate:CLLocationCoordinate2DMake(10, 10) animated:NO];
  XCTAssertEqualObjects(self.events, (@[ @"will programmatic", @"did programmatic" ]));
}

/// The reason's bits, such as `pan`, or `pan|4096` for a bit without a name here.
- (NSString *)nameOfReason:(MLNCameraChangeReason)reason {
  NSMutableArray<NSString *> *names = [NSMutableArray array];
  if (reason & MLNCameraChangeReasonProgrammatic) [names addObject:@"programmatic"];
  if (reason & MLNCameraChangeReasonGesturePan) [names addObject:@"pan"];
  if (reason & MLNCameraChangeReasonGestureRotate) [names addObject:@"rotate"];
  MLNCameraChangeReason others =
      reason & ~(MLNCameraChangeReasonProgrammatic | MLNCameraChangeReasonGesturePan |
                 MLNCameraChangeReasonGestureRotate);
  if (others || !names.count)
    [names addObject:[NSString stringWithFormat:@"%lu", (unsigned long)others]];
  return [names componentsJoinedByString:@"|"];
}

@end
