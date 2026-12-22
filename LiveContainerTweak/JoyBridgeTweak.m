#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreBluetooth/CoreBluetooth.h>
#import <GameController/GameController.h>
#import <os/log.h>
#import <objc/runtime.h>
#import <os/lock.h>

@class JBGuestController;

static GCController *JBInjectedController;
static os_unfair_lock JBInjectedControllerLock = OS_UNFAIR_LOCK_INIT;
static NSArray *(*JBOriginalControllerList)(id, SEL);

static NSArray *JBControllerListWithJoyBridge(id self, SEL command) {
    NSArray *controllers = JBOriginalControllerList ? JBOriginalControllerList(self, command) : @[];
    os_unfair_lock_lock(&JBInjectedControllerLock);
    GCController *injected = JBInjectedController;
    os_unfair_lock_unlock(&JBInjectedControllerLock);
    if (!injected || [controllers containsObject:injected]) return controllers;
    return [controllers arrayByAddingObject:injected];
}

static void JBInstallGameControllerListHook(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Method method = class_getClassMethod(GCController.class, @selector(controllers));
        if (!method) return;
        JBOriginalControllerList = (NSArray *(*)(id, SEL))method_getImplementation(method);
        method_setImplementation(method, (IMP)JBControllerListWithJoyBridge);
    });
}

@interface JBInputTesterView : UIView
@property(nonatomic,strong) NSMutableDictionary<NSString *, UILabel *> *buttonIndicators;
@property(nonatomic,strong) UIView *leftStick;
@property(nonatomic,strong) UIView *rightStick;
@property(nonatomic,strong) UIView *leftDot;
@property(nonatomic,strong) UIView *rightDot;
- (void)setButton:(NSString *)name pressed:(BOOL)pressed;
- (void)setLeftX:(CGFloat)lx y:(CGFloat)ly rightX:(CGFloat)rx y:(CGFloat)ry;
@end

@interface JBPairingViewController : UIViewController
@property(nonatomic,weak) JBGuestController *bridge;
@property(nonatomic,strong) UILabel *statusLabel;
@property(nonatomic,strong) UIStackView *deviceStack;
@property(nonatomic,strong) UIScrollView *deviceScrollView;
@property(nonatomic,strong) JBInputTesterView *testerView;
@property(nonatomic,strong) UIStackView *remapStack;
- (void)refreshRemapper;
- (void)calibratePressed;
@end

@interface JBGuestController : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate>
@property(nonatomic,strong) CBCentralManager *central;
@property(nonatomic,strong) NSMutableDictionary<NSUUID *, CBPeripheral *> *peripherals;
@property(nonatomic,strong) NSMutableSet<NSUUID *> *connecting;
@property(nonatomic,strong) NSMutableDictionary<NSUUID *, CBCharacteristic *> *inputCharacteristics;
@property(nonatomic,strong) NSMutableDictionary<NSUUID *, CBCharacteristic *> *commandCharacteristics;
@property(nonatomic,strong) NSMutableDictionary<NSUUID *, CBCharacteristic *> *responseCharacteristics;
@property(nonatomic,strong) NSMutableDictionary<NSUUID *, NSNumber *> *playerAssignments;
@property(nonatomic,strong) NSMutableSet<NSUUID *> *pendingLEDCommands;
@property(nonatomic,strong) NSMutableDictionary<NSUUID *, NSString *> *controllerRoles;
@property(nonatomic,strong) NSMutableDictionary<NSUUID *, NSData *> *latestInputReports;
@property(nonatomic,strong) NSMutableSet<NSString *> *mappedDirections;
@property(nonatomic,strong) NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *stickCalibrationSamples;
@property(nonatomic,assign) BOOL calibratingSticks;
@property(nonatomic,assign) CGFloat currentLeftX;
@property(nonatomic,assign) CGFloat currentLeftY;
@property(nonatomic,assign) CGFloat currentRightX;
@property(nonatomic,assign) CGFloat currentRightY;
@property(nonatomic,strong) GCController *virtualController;
@property(nonatomic,strong) GCExtendedGamepad *virtualGamepad;
@property(nonatomic,strong) os_log_t logger;
@property(nonatomic,strong) UIWindow *pairingWindow;
@property(nonatomic,weak) UIWindow *previousKeyWindow;
@property(nonatomic,assign) UIInterfaceOrientation previousInterfaceOrientation;
@property(nonatomic,strong) JBPairingViewController *pairingController;
@property(nonatomic,strong) CBPeripheral *connectedPeripheral;
@property(nonatomic,copy) NSString *connectionStatus;
- (void)refreshScan;
- (void)connectPeripheral:(CBPeripheral *)peripheral;
- (void)startGame;
- (void)refreshPairingUI;
- (void)installVirtualController;
- (void)updateVirtualControllerFromReport:(NSData *)data peripheral:(CBPeripheral *)peripheral;
- (void)removeVirtualController;
- (void)setMappedButton:(NSString *)source pressed:(BOOL)pressed;
- (NSString *)mappingForSource:(NSString *)source;
- (void)setMapping:(NSString *)target forSource:(NSString *)source;
- (void)startStickCalibration;
@end

@implementation JBInputTesterView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.045];
        self.layer.cornerRadius = 14;
        self.buttonIndicators = [NSMutableDictionary dictionary];
        NSArray *names = @[@"A",@"B",@"X",@"Y",@"L",@"R",@"ZL",@"ZR",@"−",@"＋",@"HOME",@"CAP",@"↑",@"↓",@"←",@"→"];
        UIStackView *grid = [UIStackView new];
        grid.axis = UILayoutConstraintAxisVertical; grid.spacing = 7;
        grid.translatesAutoresizingMaskIntoConstraints = NO;
        for (NSUInteger row = 0; row < 4; row++) {
            UIStackView *line = [UIStackView new];
            line.axis = UILayoutConstraintAxisHorizontal; line.spacing = 7;
            for (NSUInteger col = 0; col < 4; col++) {
                NSString *name = names[row * 4 + col];
                UILabel *indicator = [UILabel new];
                indicator.text = name; indicator.textAlignment = NSTextAlignmentCenter;
                indicator.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
                indicator.textColor = UIColor.whiteColor;
                indicator.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
                indicator.layer.cornerRadius = 9; indicator.layer.masksToBounds = YES;
                [line addArrangedSubview:indicator];
                self.buttonIndicators[name] = indicator;
            }
            [grid addArrangedSubview:line];
        }
        UILabel *sticksTitle = [UILabel new];
        sticksTitle.text = @"STICKS"; sticksTitle.textColor = [UIColor colorWithWhite:0.72 alpha:1];
        sticksTitle.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
        UIStackView *sticks = [UIStackView new];
        sticks.axis = UILayoutConstraintAxisHorizontal; sticks.distribution = UIStackViewDistributionEqualSpacing;
        UIView *leftDot = nil;
        UIView *rightDot = nil;
        self.leftStick = [self stickPadWithDot:&leftDot];
        self.rightStick = [self stickPadWithDot:&rightDot];
        self.leftDot = leftDot;
        self.rightDot = rightDot;
        [sticks addArrangedSubview:self.leftStick]; [sticks addArrangedSubview:self.rightStick];
        UIStackView *layout = [[UIStackView alloc] initWithArrangedSubviews:@[grid, sticksTitle, sticks]];
        layout.axis = UILayoutConstraintAxisVertical; layout.spacing = 12;
        layout.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:layout];
        [NSLayoutConstraint activateConstraints:@[
            [layout.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
            [layout.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
            [layout.topAnchor constraintEqualToAnchor:self.topAnchor constant:12],
            [layout.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-12],
            [grid.heightAnchor constraintEqualToConstant:112]
        ]];
    }
    return self;
}
- (UIView *)stickPadWithDot:(UIView **)dotOut {
    UIView *pad = [UIView new];
    pad.translatesAutoresizingMaskIntoConstraints = NO;
    pad.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    pad.layer.cornerRadius = 43; pad.layer.borderWidth = 1;
    pad.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.22].CGColor;
    UIView *dot = [UIView new];
    dot.backgroundColor = [UIColor colorWithRed:0.25 green:0.72 blue:1 alpha:1];
    dot.layer.cornerRadius = 9; dot.translatesAutoresizingMaskIntoConstraints = NO;
    [pad addSubview:dot]; *dotOut = dot;
    [NSLayoutConstraint activateConstraints:@[
        [pad.widthAnchor constraintEqualToConstant:112], [pad.heightAnchor constraintEqualToConstant:112],
        [dot.widthAnchor constraintEqualToConstant:22], [dot.heightAnchor constraintEqualToConstant:22],
        [dot.centerXAnchor constraintEqualToAnchor:pad.centerXAnchor],
        [dot.centerYAnchor constraintEqualToAnchor:pad.centerYAnchor]
    ]];
    return pad;
}
- (void)setButton:(NSString *)name pressed:(BOOL)pressed {
    UILabel *label = self.buttonIndicators[name];
    if (!label) return;
    label.backgroundColor = pressed ? [UIColor colorWithRed:0.10 green:0.68 blue:0.34 alpha:1] : [UIColor colorWithWhite:1 alpha:0.12];
}
- (void)moveDot:(UIView *)dot inPad:(UIView *)pad x:(CGFloat)x y:(CGFloat)y {
    CGFloat radius = 42;
    dot.transform = CGAffineTransformMakeTranslation(MAX(-1,MIN(1,x))*radius, -MAX(-1,MIN(1,y))*radius);
}
- (void)setLeftX:(CGFloat)lx y:(CGFloat)ly rightX:(CGFloat)rx y:(CGFloat)ry {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self layoutIfNeeded];
        [self moveDot:self.leftDot inPad:self.leftStick x:lx y:ly];
        [self moveDot:self.rightDot inPad:self.rightStick x:rx y:ry];
    });
}
@end

@implementation JBPairingViewController
- (void)loadView {
    UIView *root = [UIView new];
    root.backgroundColor = [UIColor colorWithRed:0.035 green:0.045 blue:0.075 alpha:0.98];
    self.view = root;

    UILabel *title = [UILabel new];
    title.text = @"JoyBridge";
    title.font = [UIFont systemFontOfSize:34 weight:UIFontWeightBold];
    title.textColor = UIColor.whiteColor;

    UILabel *subtitle = [UILabel new];
    subtitle.text = @"Scan nearby BLE devices. Pair both Joy-Con 2 halves separately. Classic Bluetooth HID controllers that iOS does not expose to apps cannot be read through CoreBluetooth.";
    subtitle.font = [UIFont systemFontOfSize:15];
    subtitle.textColor = [UIColor colorWithWhite:0.82 alpha:1];
    subtitle.numberOfLines = 0;

    self.statusLabel = [UILabel new];
    self.statusLabel.text = @"Bluetooth: waiting for permission…";
    self.statusLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    self.statusLabel.textColor = [UIColor colorWithRed:0.55 green:0.82 blue:1 alpha:1];
    self.statusLabel.numberOfLines = 0;

    UILabel *testerTitle = [UILabel new];
    testerTitle.text = @"LIVE INPUT TESTER";
    testerTitle.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    testerTitle.textColor = [UIColor colorWithWhite:0.65 alpha:1];
    self.testerView = [[JBInputTesterView alloc] initWithFrame:CGRectZero];

    UILabel *remapTitle = [UILabel new];
    remapTitle.text = @"BUTTON REMAPPER";
    remapTitle.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    remapTitle.textColor = [UIColor colorWithWhite:0.65 alpha:1];
    self.remapStack = [UIStackView new];
    self.remapStack.axis = UILayoutConstraintAxisVertical;
    self.remapStack.spacing = 6;

    UILabel *devicesTitle = [UILabel new];
    devicesTitle.text = @"AVAILABLE CONTROLLERS";
    devicesTitle.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    devicesTitle.textColor = [UIColor colorWithWhite:0.65 alpha:1];

    self.deviceStack = [[UIStackView alloc] init];
    self.deviceStack.axis = UILayoutConstraintAxisVertical;
    self.deviceStack.spacing = 10;
    self.deviceStack.alignment = UIStackViewAlignmentFill;

    UIButton *scan = [UIButton buttonWithType:UIButtonTypeSystem];
    [scan setTitle:@"Scan again" forState:UIControlStateNormal];
    scan.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [scan addTarget:self action:@selector(scanPressed) forControlEvents:UIControlEventTouchUpInside];

    UIButton *calibrate = [UIButton buttonWithType:UIButtonTypeSystem];
    [calibrate setTitle:@"CALIBRATE STICKS" forState:UIControlStateNormal];
    calibrate.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    [calibrate setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    calibrate.backgroundColor = [UIColor colorWithWhite:1 alpha:0.13];
    calibrate.layer.cornerRadius = 12;
    calibrate.contentEdgeInsets = UIEdgeInsetsMake(13, 22, 13, 22);
    [calibrate addTarget:self action:@selector(calibratePressed) forControlEvents:UIControlEventTouchUpInside];

    UIButton *start = [UIButton buttonWithType:UIButtonTypeSystem];
    [start setTitle:@"START APP" forState:UIControlStateNormal];
    start.titleLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    [start setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    start.backgroundColor = [UIColor colorWithRed:0.12 green:0.48 blue:0.92 alpha:1];
    start.layer.cornerRadius = 14;
    start.contentEdgeInsets = UIEdgeInsetsMake(16, 28, 16, 28);
    [start addTarget:self action:@selector(startPressed) forControlEvents:UIControlEventTouchUpInside];

    // Keep the controller list in its own bounded scroll view so long discovery
    // results remain reachable without pushing the Start button off-screen.
    self.deviceScrollView = [UIScrollView new];
    self.deviceScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.deviceScrollView.alwaysBounceVertical = YES;
    self.deviceScrollView.showsVerticalScrollIndicator = YES;
    self.deviceScrollView.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    self.deviceScrollView.layer.cornerRadius = 10;
    self.deviceScrollView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.045];
    [self.deviceScrollView addSubview:self.deviceStack];
    self.deviceStack.translatesAutoresizingMaskIntoConstraints = NO;

    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[title, subtitle, self.statusLabel, calibrate, testerTitle, self.testerView, remapTitle, self.remapStack, devicesTitle, self.deviceScrollView, scan, start]];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 18;
    content.translatesAutoresizingMaskIntoConstraints = NO;

    UIScrollView *pageScroll = [UIScrollView new];
    pageScroll.translatesAutoresizingMaskIntoConstraints = NO;
    pageScroll.alwaysBounceVertical = YES;
    pageScroll.showsVerticalScrollIndicator = YES;
    pageScroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [pageScroll addSubview:content];
    [root addSubview:pageScroll];

    UILayoutGuide *safe = root.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [pageScroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [pageScroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [pageScroll.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [pageScroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [content.leadingAnchor constraintEqualToAnchor:pageScroll.contentLayoutGuide.leadingAnchor constant:28],
        [content.trailingAnchor constraintEqualToAnchor:pageScroll.contentLayoutGuide.trailingAnchor constant:-28],
        [content.topAnchor constraintEqualToAnchor:pageScroll.contentLayoutGuide.topAnchor constant:24],
        [content.bottomAnchor constraintEqualToAnchor:pageScroll.contentLayoutGuide.bottomAnchor constant:-24],
        [content.widthAnchor constraintEqualToAnchor:pageScroll.frameLayoutGuide.widthAnchor constant:-56],
        [self.testerView.heightAnchor constraintEqualToConstant:270],
        [self.deviceScrollView.heightAnchor constraintEqualToConstant:220],
        [self.deviceStack.leadingAnchor constraintEqualToAnchor:self.deviceScrollView.contentLayoutGuide.leadingAnchor constant:10],
        [self.deviceStack.trailingAnchor constraintEqualToAnchor:self.deviceScrollView.contentLayoutGuide.trailingAnchor constant:-10],
        [self.deviceStack.topAnchor constraintEqualToAnchor:self.deviceScrollView.contentLayoutGuide.topAnchor constant:10],
        [self.deviceStack.bottomAnchor constraintEqualToAnchor:self.deviceScrollView.contentLayoutGuide.bottomAnchor constant:-10],
        [self.deviceStack.widthAnchor constraintEqualToAnchor:self.deviceScrollView.frameLayoutGuide.widthAnchor constant:-20]
    ]];
}
- (void)scanPressed { [self.bridge refreshScan]; }
- (void)calibratePressed { [self.bridge startStickCalibration]; }
- (void)startPressed { [self.bridge startGame]; }
- (void)showDevice:(CBPeripheral *)peripheral advertisedName:(NSString *)advertisedName manufacturer:(NSData *)manufacturer {
    NSString *name = advertisedName.length ? advertisedName : (peripheral.name.length ? peripheral.name : nil);
    if (!name.length && manufacturer.length >= 2) {
        const uint8_t *bytes = manufacturer.bytes;
        uint16_t companyID = (uint16_t)bytes[0] | ((uint16_t)bytes[1] << 8);
        if (companyID == 0x00D9) name = @"Voyetra Turtle Beach";
        else name = [NSString stringWithFormat:@"Manufacturer 0x%04X", companyID];
    }
    if (!name.length) name = @"Unknown Bluetooth device";

    UIButton *button = nil;
    for (UIView *view in self.deviceStack.arrangedSubviews) {
        if ([view.accessibilityIdentifier isEqualToString:peripheral.identifier.UUIDString]) {
            if ([view isKindOfClass:UIButton.class]) button = (UIButton *)view;
            break;
        }
    }
    if (!button) {
        button = [UIButton buttonWithType:UIButtonTypeSystem];
        button.accessibilityIdentifier = peripheral.identifier.UUIDString;
        [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            [self.bridge connectPeripheral:peripheral];
        }] forControlEvents:UIControlEventTouchUpInside];
        [self.deviceStack addArrangedSubview:button];
    }
    [button setTitle:[NSString stringWithFormat:@"＋  %@", name] forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    button.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    button.layer.cornerRadius = 10;
    button.contentEdgeInsets = UIEdgeInsetsMake(14, 14, 14, 14);
}
- (void)refreshRemapper {
    for (UIView *view in self.remapStack.arrangedSubviews) { [self.remapStack removeArrangedSubview:view]; [view removeFromSuperview]; }
    NSArray *sources = @[@"A",@"B",@"X",@"Y",@"L",@"R",@"ZL",@"ZR",@"Minus",@"Plus",@"Home",@"Capture",@"Up",@"Down",@"Left",@"Right"];
    for (NSString *source in sources) {
        UIButton *row = [UIButton buttonWithType:UIButtonTypeSystem];
        NSString *target = [self.bridge mappingForSource:source] ?: source;
        [row setTitle:[NSString stringWithFormat:@"%@  →  %@", source, target] forState:UIControlStateNormal];
        [row setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        row.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        row.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
        row.layer.cornerRadius = 8;
        row.contentEdgeInsets = UIEdgeInsetsMake(9, 12, 9, 12);
        [row addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
            UIAlertController *picker = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Map %@", source] message:@"Choose the output button" preferredStyle:UIAlertControllerStyleActionSheet];
            NSArray *targets = @[@"A",@"B",@"X",@"Y",@"L",@"R",@"ZL",@"ZR",@"Minus",@"Plus",@"Home",@"Capture",@"Up",@"Down",@"Left",@"Right",@"Unmapped"];
            for (NSString *choice in targets) {
                [picker addAction:[UIAlertAction actionWithTitle:choice style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                    [self.bridge setMapping:choice forSource:source];
                    [self refreshRemapper];
                }]];
            }
            [picker addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
            picker.popoverPresentationController.sourceView = row;
            picker.popoverPresentationController.sourceRect = row.bounds;
            [self presentViewController:picker animated:YES completion:nil];
        }] forControlEvents:UIControlEventTouchUpInside];
        [self.remapStack addArrangedSubview:row];
    }
}
- (void)removeAllDevices {
    for (UIView *view in self.deviceStack.arrangedSubviews) {
        [self.deviceStack removeArrangedSubview:view];
        [view removeFromSuperview];
    }
}
@end

@implementation JBGuestController
- (instancetype)init {
    if ((self = [super init])) {
        _peripherals = [NSMutableDictionary dictionary];
        _connecting = [NSMutableSet set];
        _inputCharacteristics = [NSMutableDictionary dictionary];
        _commandCharacteristics = [NSMutableDictionary dictionary];
        _responseCharacteristics = [NSMutableDictionary dictionary];
        _playerAssignments = [NSMutableDictionary dictionary];
        _pendingLEDCommands = [NSMutableSet set];
        _controllerRoles = [NSMutableDictionary dictionary];
        _latestInputReports = [NSMutableDictionary dictionary];
        _mappedDirections = [NSMutableSet set];
        _stickCalibrationSamples = [NSMutableDictionary dictionary];
        _logger = os_log_create("com.joybridge.livecontainer", "GuestTweak");
        _connectionStatus = @"Bluetooth: starting…";
        os_log_with_type(_logger, OS_LOG_TYPE_DEFAULT, "JoyBridge tweak loaded in guest: %{public}@", NSBundle.mainBundle.bundleIdentifier);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self installPairingGate];
            self.central = [[CBCentralManager alloc] initWithDelegate:self queue:dispatch_get_main_queue()];
        });
    }
    return self;
}
- (void)installVirtualController {
    if (self.virtualController) return;
    JBInstallGameControllerListHook();
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    GCController *controller = [GCController controllerWithExtendedGamepad];
#pragma clang diagnostic pop
    if (!controller || !controller.extendedGamepad) {
        os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "Could not create extended gamepad");
        return;
    }
    NSUInteger player = self.connectedPeripheral ? [self.playerAssignments[self.connectedPeripheral.identifier] unsignedIntegerValue] : 1;
    if (player < 1 || player > 8) player = 1;
    controller.playerIndex = (GCControllerPlayerIndex)(player - 1);
    self.virtualController = controller;
    self.virtualGamepad = controller.extendedGamepad;
    os_unfair_lock_lock(&JBInjectedControllerLock);
    JBInjectedController = controller;
    os_unfair_lock_unlock(&JBInjectedControllerLock);
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:GCControllerDidConnectNotification object:controller];
    });
    self.connectionStatus = @"Synthetic extended gamepad installed.";
    [self refreshPairingUI];
}

- (NSString *)mappingForSource:(NSString *)source {
    NSDictionary *defaults = @{@"A":@"A",@"B":@"B",@"X":@"X",@"Y":@"Y",@"L":@"L",@"R":@"R",@"ZL":@"ZL",@"ZR":@"ZR",@"Minus":@"Minus",@"Plus":@"Plus",@"Home":@"Home",@"Capture":@"Capture",@"Up":@"Up",@"Down":@"Down",@"Left":@"Left",@"Right":@"Right"};
    return [[NSUserDefaults standardUserDefaults] stringForKey:[@"JoyBridge.Remap." stringByAppendingString:source]] ?: defaults[source] ?: source;
}
- (void)setMapping:(NSString *)target forSource:(NSString *)source {
    [[NSUserDefaults standardUserDefaults] setObject:target forKey:[@"JoyBridge.Remap." stringByAppendingString:source]];
}
- (void)setMappedButton:(NSString *)source pressed:(BOOL)pressed {
    dispatch_async(dispatch_get_main_queue(), ^{ [self.pairingController.testerView setButton:source pressed:pressed]; });
    GCExtendedGamepad *pad = self.virtualGamepad;
    if (!pad) return;
    NSString *target = [self mappingForSource:source];
    // Forward the system/menu pair explicitly; do not depend on a dictionary
    // lookup whose optional GameController elements vary across iOS versions.
    if ([target isEqualToString:@"Minus"]) { [pad.buttonOptions setValue:pressed ? 1.0f : 0.0f]; return; }
    if ([target isEqualToString:@"Plus"]) { [pad.buttonMenu setValue:pressed ? 1.0f : 0.0f]; return; }
    if ([target isEqualToString:@"Capture"]) {
        [pad.leftThumbstickButton setValue:pressed ? 1.0f : 0.0f];
        return;
    }
    NSDictionary *buttons = @{@"A":pad.buttonA,@"B":pad.buttonB,@"X":pad.buttonX,@"Y":pad.buttonY,
        @"L":pad.leftShoulder,@"R":pad.rightShoulder,@"ZL":pad.leftTrigger,@"ZR":pad.rightTrigger,
        @"Minus":pad.buttonOptions,@"Plus":pad.buttonMenu,@"Home":pad.buttonHome ?: pad.buttonMenu};
    GCControllerButtonInput *button = buttons[target];
    if (button) [button setValue:pressed ? 1.0f : 0.0f];
    else if ([target isEqualToString:@"Minus"]) [pad.buttonOptions setValue:pressed ? 1.0f : 0.0f];
    else if ([target isEqualToString:@"Plus"]) [pad.buttonMenu setValue:pressed ? 1.0f : 0.0f];
    else if ([target isEqualToString:@"Home"]) {
        if (pad.buttonHome) [pad.buttonHome setValue:pressed ? 1.0f : 0.0f];
        else [pad.buttonMenu setValue:pressed ? 1.0f : 0.0f];
    }
    if ([target isEqualToString:@"Up"] || [target isEqualToString:@"Down"] || [target isEqualToString:@"Left"] || [target isEqualToString:@"Right"]) {
        if (pressed) [self.mappedDirections addObject:target]; else [self.mappedDirections removeObject:target];
        CGFloat dx = ([self.mappedDirections containsObject:@"Right"] ? 1.0 : 0.0) - ([self.mappedDirections containsObject:@"Left"] ? 1.0 : 0.0);
        CGFloat dy = ([self.mappedDirections containsObject:@"Up"] ? 1.0 : 0.0) - ([self.mappedDirections containsObject:@"Down"] ? 1.0 : 0.0);
        [pad.dpad setValueForXAxis:dx yAxis:dy];
    }
}
- (void)updateVirtualControllerFromReport:(NSData *)data peripheral:(CBPeripheral *)peripheral {
    if (data.length < 16) return;
    const uint8_t *b = data.bytes;
    // Switch 2 common input report 0x05: buttons are four bytes at offset 4;
    // axes are packed 12-bit values beginning at offset 10.
    // joy2con combines the latest input snapshot from both halves.
    uint8_t b0=0, b1=0, b2=0;
    for (NSData *report in self.latestInputReports.allValues) {
        if (report.length < 16) continue;
        const uint8_t *bytes = report.bytes;
        b0 |= bytes[4]; b1 |= bytes[5]; b2 |= bytes[6];
    }
    NSString *role = self.controllerRoles[peripheral.identifier] ?: @"unknown";
    BOOL isPro = [role isEqualToString:@"pro"];
    BOOL isLeft = [role isEqualToString:@"left"];
    BOOL isRight = [role isEqualToString:@"right"];
    if (!self.virtualController) [self installVirtualController];
    NSArray *sources = @[
        @[@"ZR",@(b0 & 0x80)],@[@"R",@(b0 & 0x40)],@[@"A",@(b0 & 0x08)],@[@"B",@(b0 & 0x04)],@[@"X",@(b0 & 0x02)],@[@"Y",@(b0 & 0x01)],
        @[@"Minus",@(b1 & 0x01)],@[@"Plus",@(b1 & 0x02)],@[@"Home",@(b1 & 0x10)],@[@"Capture",@(b1 & 0x20)],
        @[@"ZL",@(b2 & 0x80)],@[@"L",@(b2 & 0x40)],@[@"Left",@(b2 & 0x08)],@[@"Right",@(b2 & 0x04)],@[@"Up",@(b2 & 0x02)],@[@"Down",@(b2 & 0x01)]
    ];
    for (NSArray *entry in sources) {
        NSString *source=entry[0];
        BOOL pressed=[entry[1] boolValue];
        [self setMappedButton:source pressed:pressed];
    }
    // The common report carries uncalibrated 12-bit stick values. Mapping the
    // entire 0..4095 range to -1..1 halves usable travel because the mechanical
    // stick range is centered near 2048 and spans roughly 1024 counts per side.
    uint16_t rawLX = (uint16_t)b[10] | ((uint16_t)(b[11] & 0x0F) << 8);
    uint16_t rawLY = (uint16_t)(b[11] >> 4) | ((uint16_t)b[12] << 4);
    uint16_t rawRX = (uint16_t)b[13] | ((uint16_t)(b[14] & 0x0F) << 8);
    uint16_t rawRY = (uint16_t)(b[14] >> 4) | ((uint16_t)b[15] << 4);
    if (self.calibratingSticks) {
        void (^sample)(NSString *, uint16_t) = ^(NSString *key, uint16_t value) {
            NSMutableArray<NSNumber *> *values = self.stickCalibrationSamples[key];
            if (values && values.count < 120) [values addObject:@(value)];
        };
        if (isPro || isLeft) { sample(@"leftX", rawLX); sample(@"leftY", rawLY); }
        if (isPro || isRight) { sample(@"rightX", rawRX); sample(@"rightY", rawRY); }
    }
    NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
    float centerLX = [prefs objectForKey:@"JoyBridge.StickCenter.leftX"] ? [prefs floatForKey:@"JoyBridge.StickCenter.leftX"] : 2048.0f;
    float centerLY = [prefs objectForKey:@"JoyBridge.StickCenter.leftY"] ? [prefs floatForKey:@"JoyBridge.StickCenter.leftY"] : 2048.0f;
    float centerRX = [prefs objectForKey:@"JoyBridge.StickCenter.rightX"] ? [prefs floatForKey:@"JoyBridge.StickCenter.rightX"] : 2048.0f;
    float centerRY = [prefs objectForKey:@"JoyBridge.StickCenter.rightY"] ? [prefs floatForKey:@"JoyBridge.StickCenter.rightY"] : 2048.0f;
    float lx = fmaxf(-1.0f, fminf(1.0f, ((float)rawLX - centerLX) / 1024.0f));
    float ly = fmaxf(-1.0f, fminf(1.0f, ((float)rawLY - centerLY) / 1024.0f));
    float rx = fmaxf(-1.0f, fminf(1.0f, ((float)rawRX - centerRX) / 1024.0f));
    float ry = fmaxf(-1.0f, fminf(1.0f, ((float)rawRY - centerRY) / 1024.0f));
    if (self.virtualController) {
        if (isPro || isLeft) {
            self.currentLeftX = lx; self.currentLeftY = ly;
            [self.virtualGamepad.leftThumbstick setValueForXAxis:lx yAxis:ly];
        }
        if (isPro || isRight) {
            self.currentRightX = rx; self.currentRightY = ry;
            [self.virtualGamepad.rightThumbstick setValueForXAxis:rx yAxis:ry];
        }
    }
    // Keep the other half's last known stick state. Reports arrive independently,
    // so repainting both sticks from each half makes the tester visibly alternate.
    if (isPro || isLeft) { self.currentLeftX = lx; self.currentLeftY = ly; }
    if (isPro || isRight) { self.currentRightX = rx; self.currentRightY = ry; }
    [self.pairingController.testerView setLeftX:self.currentLeftX y:self.currentLeftY rightX:self.currentRightX y:self.currentRightY];
    self.connectionStatus = [NSString stringWithFormat:@"INPUT ACTIVE  •  %@ connected  •  %@", self.playerAssignments.count > 1 ? @"Both Joy-Con halves" : (peripheral.name ?: @"Controller"), role];
    [self refreshPairingUI];
}

- (void)startStickCalibration {
    if (self.calibratingSticks) return;
    self.calibratingSticks = YES;
    self.stickCalibrationSamples = [NSMutableDictionary dictionaryWithDictionary:@{
        @"leftX":[NSMutableArray array], @"leftY":[NSMutableArray array],
        @"rightX":[NSMutableArray array], @"rightY":[NSMutableArray array]
    }];
    UIAlertController *progress = [UIAlertController alertControllerWithTitle:@"Calibrating sticks" message:@"Keep both sticks completely centered and untouched for 2 seconds. Connect both Joy-Con halves first to calibrate both sticks." preferredStyle:UIAlertControllerStyleAlert];
    [progress addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        self.calibratingSticks = NO;
        self.stickCalibrationSamples = [NSMutableDictionary dictionary];
    }]];
    [self.pairingController presentViewController:progress animated:YES completion:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.calibratingSticks) return;
        self.calibratingSticks = NO;
        NSUserDefaults *prefs = NSUserDefaults.standardUserDefaults;
        NSArray *keys = @[@"leftX", @"leftY", @"rightX", @"rightY"];
        NSUInteger saved = 0;
        for (NSString *key in keys) {
            NSArray<NSNumber *> *values = self.stickCalibrationSamples[key];
            if (values.count < 5) continue;
            double total = 0;
            for (NSNumber *value in values) total += value.doubleValue;
            double center = total / values.count;
            [prefs setFloat:(float)center forKey:[@"JoyBridge.StickCenter." stringByAppendingString:key]];
            saved++;
        }
        self.stickCalibrationSamples = [NSMutableDictionary dictionary];
        [progress dismissViewControllerAnimated:YES completion:^{
            NSString *message = saved == 4 ? @"Both sticks calibrated and saved." : (saved ? @"Calibration saved for the connected stick axes. Connect the other Joy-Con half and calibrate again for the remaining stick." : @"No stick reports were received. Connect a controller and try again.");
            UIAlertController *result = [UIAlertController alertControllerWithTitle:@"Calibration complete" message:message preferredStyle:UIAlertControllerStyleAlert];
            [result addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            [self.pairingController presentViewController:result animated:YES completion:nil];
        }];
    });
}

- (void)removeVirtualController {
    if (!self.virtualController) return;
    GCController *controller = self.virtualController;
    os_unfair_lock_lock(&JBInjectedControllerLock);
    if (JBInjectedController == controller) JBInjectedController = nil;
    os_unfair_lock_unlock(&JBInjectedControllerLock);
    self.virtualController = nil;
    self.virtualGamepad = nil;
    if (controller) [[NSNotificationCenter defaultCenter] postNotificationName:GCControllerDidDisconnectNotification object:controller];
}

- (void)applyInterfaceOrientation:(UIInterfaceOrientation)orientation {
    if (orientation == UIInterfaceOrientationUnknown) return;
    // UIKit's public scene geometry request is preferred; the UIDevice
    // orientation request is retained as a compatibility fallback for hosts
    // whose scene does not accept a geometry update from an injected window.
    UIWindowScene *scene = self.pairingWindow.windowScene;
    if (@available(iOS 16.0, *)) {
        UIInterfaceOrientationMask mask = (orientation == UIInterfaceOrientationPortrait) ? UIInterfaceOrientationMaskPortrait :
            (orientation == UIInterfaceOrientationPortraitUpsideDown) ? UIInterfaceOrientationMaskPortraitUpsideDown :
            (orientation == UIInterfaceOrientationLandscapeLeft) ? UIInterfaceOrientationMaskLandscapeLeft : UIInterfaceOrientationMaskLandscapeRight;
        [scene requestGeometryUpdateWithPreferences:[[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:mask] errorHandler:^(NSError *error) {
            os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "Orientation request rejected: %{public}@", error.localizedDescription);
        }];
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [[UIDevice currentDevice] setValue:@(orientation) forKey:@"orientation"];
    [UIViewController attemptRotationToDeviceOrientation];
#pragma clang diagnostic pop
}
- (void)installPairingGate {
    if (self.pairingWindow) return;
    UIWindowScene *scene = nil;
    for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
        if (candidate.activationState == UISceneActivationStateForegroundActive && [candidate isKindOfClass:UIWindowScene.class]) {
            scene = (UIWindowScene *)candidate;
            break;
        }
    }
    self.previousKeyWindow = UIApplication.sharedApplication.keyWindow;
    self.previousInterfaceOrientation = scene ? scene.interfaceOrientation : UIInterfaceOrientationUnknown;
    self.pairingWindow = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.pairingWindow.windowLevel = UIWindowLevelAlert + 2;
    self.pairingController = [JBPairingViewController new];
    self.pairingController.bridge = self;
    self.pairingWindow.rootViewController = self.pairingController;
    [self.pairingWindow makeKeyAndVisible];
    // Present the pairing/launch gate in portrait regardless of the guest
    // app's normal orientation; restore that exact orientation on Start.
    [self applyInterfaceOrientation:UIInterfaceOrientationPortrait];
}
- (void)startGame {
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "User dismissed JoyBridge launch gate");
    self.pairingWindow.hidden = YES;
    self.pairingWindow.rootViewController = nil;
    [self.previousKeyWindow makeKeyWindow];
    UIInterfaceOrientation restoreOrientation = self.previousInterfaceOrientation;
    self.pairingWindow = nil;
    if (restoreOrientation != UIInterfaceOrientationUnknown) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self applyInterfaceOrientation:restoreOrientation];
        });
    }
    self.pairingController = nil;
    // The guest app was launched by LiveContainer already. Hiding this
    // launch gate reveals the running app; it does not relaunch the guest.
}
- (void)refreshPairingUI {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.pairingController.statusLabel.text = self.connectionStatus ?: @"Bluetooth: scanning…";
    });
}
- (void)refreshScan {
    if (self.central.state != CBManagerStatePoweredOn) {
        self.connectionStatus = @"Bluetooth is unavailable. Enable Bluetooth and allow access, then scan again.";
        [self refreshPairingUI];
        return;
    }
    [self.peripherals removeAllObjects];
    [self.pairingController removeAllDevices];
    self.connectionStatus = @"Scanning for nearby Bluetooth LE devices…";
    [self refreshPairingUI];
    [self.central stopScan];
    [self.central scanForPeripheralsWithServices:nil options:@{CBCentralManagerScanOptionAllowDuplicatesKey:@NO}];
}
- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "BLE state=%{public}ld", (long)central.state);
    if (central.state == CBManagerStatePoweredOn) {
        self.connectionStatus = @"Bluetooth ready. Searching for nearby BLE devices…";
        [self refreshPairingUI];
        [self refreshScan];
    } else {
        self.connectionStatus = @"Bluetooth is off or unavailable.";
        [self refreshPairingUI];
    }
}
- (BOOL)isJoyConCandidate:(NSString *)name manufacturer:(NSData *)manufacturer {
    BOOL named = [name localizedCaseInsensitiveContainsString:@"Joy-Con 2"] ||
                 [name localizedCaseInsensitiveContainsString:@"Joycon 2"] ||
                 [name localizedCaseInsensitiveContainsString:@"Joy-Con"] ||
                 [name localizedCaseInsensitiveContainsString:@"Pro Controller"] ||
                 [name localizedCaseInsensitiveContainsString:@"Nintendo Switch 2 Pro"];
    const uint8_t prefix[] = {0x01, 0x00, 0x03, 0x7E};
    BOOL advertised = manufacturer.length >= sizeof(prefix) &&
        memcmp(manufacturer.bytes, prefix, sizeof(prefix)) == 0;
    return named || advertised;
}
- (void)centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)p
 advertisementData:(NSDictionary<NSString *,id> *)ad RSSI:(NSNumber *)RSSI {
    NSString *name = ad[CBAdvertisementDataLocalNameKey] ?: p.name ?: @"Unnamed BLE device";
    NSData *manufacturer = ad[CBAdvertisementDataManufacturerDataKey];
    // Do not discard devices by name/manufacturer. Third-party controllers often
    // advertise a generic product name or omit manufacturer data entirely.
    self.peripherals[p.identifier] = p;
    p.delegate = self;
    NSString *lowerName = name.lowercaseString;
    if ([lowerName containsString:@"pro controller"] || [lowerName containsString:@"switch 2 pro"]) self.controllerRoles[p.identifier] = @"pro";
    else if ([lowerName containsString:@"(l)"] || [lowerName hasSuffix:@" l"] || [lowerName containsString:@"left"]) self.controllerRoles[p.identifier] = @"left";
    else if ([lowerName containsString:@"(r)"] || [lowerName hasSuffix:@" r"] || [lowerName containsString:@"right"]) self.controllerRoles[p.identifier] = @"right";
    else if (!self.controllerRoles[p.identifier].length) {
        // Assign unnamed Joy-Con halves once, not on every advertisement. Repeated
        // discoveries must never flip an already assigned half from L to R or R to L.
        BOOL hasLeft = NO, hasRight = NO;
        for (NSUUID *knownID in self.controllerRoles) {
            if ([knownID isEqual:p.identifier]) continue;
            NSString *knownRole = self.controllerRoles[knownID];
            hasLeft |= [knownRole isEqualToString:@"left"];
            hasRight |= [knownRole isEqualToString:@"right"];
        }
        if (!hasLeft) self.controllerRoles[p.identifier] = @"left";
        else if (!hasRight) self.controllerRoles[p.identifier] = @"right";
        else self.controllerRoles[p.identifier] = @"unknown";
    }
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "BLE peripheral %{public}@ RSSI=%{public}@ manufacturer=%{public}@", name, RSSI, manufacturer);
    [self.pairingController showDevice:p advertisedName:ad[CBAdvertisementDataLocalNameKey] manufacturer:manufacturer];
    if (!self.connectedPeripheral) {
        self.connectionStatus = [NSString stringWithFormat:@"Found %@. Tap a device to inspect/connect.", name];
        [self refreshPairingUI];
    }
}
- (void)connectPeripheral:(CBPeripheral *)p {
    if (!p || self.central.state != CBManagerStatePoweredOn) return;
    self.connectionStatus = [NSString stringWithFormat:@"Connecting to %@…", p.name ?: @"Joy-Con 2"];
    [self refreshPairingUI];
    // Keep scanning while a peripheral connects so the other Joy-Con half
    // can still be discovered and paired without requiring a second scan.
    [self.connecting addObject:p.identifier];
    [self.central connectPeripheral:p options:nil];
}
- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)p {
    if (!self.connectedPeripheral) self.connectedPeripheral = p;
    [self.connecting removeObject:p.identifier];
    NSString *role = self.controllerRoles[p.identifier] ?: @"unknown";
    NSUInteger player = 0;
    if ([role isEqualToString:@"left"] || [role isEqualToString:@"right"]) {
        // The left and right Joy-Con halves share one player slot and therefore
        // become one logical extended gamepad instead of Player 1 + Player 2.
        NSString *opposite = [role isEqualToString:@"left"] ? @"right" : @"left";
        for (NSUUID *knownID in self.playerAssignments) {
            if ([self.controllerRoles[knownID] isEqualToString:opposite]) {
                player = [self.playerAssignments[knownID] unsignedIntegerValue];
                break;
            }
        }
    }
    if (player == 0) player = [self nextAvailablePlayerNumber];
    if (player == 0) {
        self.connectionStatus = @"All eight player slots are occupied.";
        [self refreshPairingUI];
        [central cancelPeripheralConnection:p];
        return;
    }
    self.playerAssignments[p.identifier] = @(player);
    self.connectionStatus = [NSString stringWithFormat:@"Connected. Automatically assigning Player %lu…", (unsigned long)player];
    [self refreshPairingUI];
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "Connected %{public}@; auto-assigned player %lu", p.name, (unsigned long)player);
    // Enumerate all GATT services. Some third-party BLE devices use different
    // service UUIDs; report their layout instead of silently filtering them.
    [p discoverServices:nil];
}
- (NSUInteger)nextAvailablePlayerNumber {
    NSMutableSet<NSNumber *> *used = [NSMutableSet setWithArray:self.playerAssignments.allValues];
    for (NSUInteger number = 1; number <= 8; number++) {
        if (![used containsObject:@(number)]) return number;
    }
    return 0;
}
- (void)centralManager:(CBCentralManager *)central didFailToConnectPeripheral:(CBPeripheral *)p error:(NSError *)error {
    [self.connecting removeObject:p.identifier];
    self.connectionStatus = [NSString stringWithFormat:@"Connection failed: %@", error.localizedDescription ?: @"unknown error"];
    [self refreshPairingUI];
    os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "BLE connect failed: %{public}@", error.localizedDescription);
}
- (void)centralManager:(CBCentralManager *)central didDisconnectPeripheral:(CBPeripheral *)p error:(NSError *)error {
    [self.latestInputReports removeObjectForKey:p.identifier];
    [self.controllerRoles removeObjectForKey:p.identifier];
    if (self.connectedPeripheral == p) {
        self.connectedPeripheral = nil;
        for (CBPeripheral *candidate in self.peripherals.allValues) {
            if (candidate != p && self.playerAssignments[candidate.identifier]) { self.connectedPeripheral = candidate; break; }
        }
    }
    BOOL anotherInputSource = NO;
    for (NSUUID *identifier in self.inputCharacteristics) {
        if (![identifier isEqual:p.identifier] && self.playerAssignments[identifier]) { anotherInputSource = YES; break; }
    }
    if (!anotherInputSource) [self removeVirtualController];
    [self.inputCharacteristics removeObjectForKey:p.identifier];
    [self.commandCharacteristics removeObjectForKey:p.identifier];
    [self.responseCharacteristics removeObjectForKey:p.identifier];
    [self.pendingLEDCommands removeObject:p.identifier];
    [self.playerAssignments removeObjectForKey:p.identifier];
    self.connectionStatus = @"Controller disconnected. Scan again to reconnect.";
    [self refreshPairingUI];
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "BLE disconnected: %{public}@", error.localizedDescription);
}
- (void)peripheral:(CBPeripheral *)p didDiscoverServices:(NSError *)error {
    if (error) { os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "Service discovery: %{public}@", error.localizedDescription); return; }
    for (CBService *s in p.services) [p discoverCharacteristics:nil forService:s];
}
- (void)peripheral:(CBPeripheral *)p didDiscoverCharacteristicsForService:(CBService *)s error:(NSError *)error {
    if (error) { os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "Characteristic discovery: %{public}@", error.localizedDescription); return; }
    for (CBCharacteristic *c in s.characteristics) {
        NSString *uuid = c.UUID.UUIDString.uppercaseString;
        if ([uuid isEqualToString:@"649D4AC9-8EB7-4E6C-AF44-1EA54FE5F005"]) {
            self.commandCharacteristics[p.identifier] = c;
        } else if ([uuid isEqualToString:@"C765A961-D9D8-4D36-A20A-5315B111836A"]) {
            self.responseCharacteristics[p.identifier] = c;
        } else if ([uuid isEqualToString:@"AB7DE9BE-89FE-49AD-828F-118F09DF7FD2"]) {
            self.inputCharacteristics[p.identifier] = c;
        }
    }
    CBCharacteristic *response = self.responseCharacteristics[p.identifier];
    CBCharacteristic *input = self.inputCharacteristics[p.identifier];
    if (response) [p setNotifyValue:YES forCharacteristic:response];
    if (input && !response) {
        self.connectionStatus = @"Input characteristic found; enabling input notifications (no command-response characteristic).";
        [self refreshPairingUI];
        [p setNotifyValue:YES forCharacteristic:input];
    } else if (!input) {
        NSMutableArray *uuids = [NSMutableArray array];
        for (CBService *service in p.services) {
            for (CBCharacteristic *characteristic in service.characteristics) {
                [uuids addObject:characteristic.UUID.UUIDString];
            }
        }
        self.connectionStatus = [NSString stringWithFormat:@"Connected to %@, but no known Joy-Con input characteristic was found. GATT: %@", p.name ?: @"BLE device", uuids.count ? [uuids componentsJoinedByString:@", "] : @"no characteristics"];
        [self refreshPairingUI];
        os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "Unknown GATT layout for %{public}@: %{public}@", p.name, uuids);
    }
}
- (void)sendPlayerLEDCommandToPeripheral:(CBPeripheral *)p {
    NSNumber *assigned = self.playerAssignments[p.identifier];
    CBCharacteristic *command = self.commandCharacteristics[p.identifier];
    if (!assigned || !command) {
        self.connectionStatus = @"Connected. No player-LED command characteristic; enabling input directly.";
        [self refreshPairingUI];
        CBCharacteristic *input = self.inputCharacteristics[p.identifier];
        if (input) [p setNotifyValue:YES forCharacteristic:input];
        return;
    }
    static const uint8_t patterns[8] = {0x01,0x03,0x07,0x0F,0x09,0x05,0x0D,0x06};
    NSUInteger player = assigned.unsignedIntegerValue;
    uint8_t dataBytes[] = {patterns[player - 1],0x00,0x00,0x00};
    uint8_t header[] = {0x09,0x91,0x01,0x07,0x00,0x04,0x00,0x00};
    NSMutableData *payload = [NSMutableData dataWithBytes:header length:sizeof(header)];
    [payload appendBytes:dataBytes length:sizeof(dataBytes)];
    [self.pendingLEDCommands addObject:p.identifier];
    [p writeValue:payload forCharacteristic:command type:CBCharacteristicWriteWithoutResponse];
    self.connectionStatus = [NSString stringWithFormat:@"Assigning Player %lu indicator…", (unsigned long)player];
    [self refreshPairingUI];
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "Sent player LED pattern 0x%02X for player %lu", patterns[player - 1], (unsigned long)player);
}
- (void)peripheral:(CBPeripheral *)p didUpdateNotificationStateForCharacteristic:(CBCharacteristic *)c error:(NSError *)error {
    if (error) {
        self.connectionStatus = [NSString stringWithFormat:@"Could not enable Joy-Con notifications: %@", error.localizedDescription];
        [self refreshPairingUI];
        os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "Notify setup failed: %{public}@", error.localizedDescription);
        return;
    }
    if ([c.UUID.UUIDString.uppercaseString isEqualToString:@"C765A961-D9D8-4D36-A20A-5315B111836A"] && c.isNotifying) {
        [self sendPlayerLEDCommandToPeripheral:p];
    }
    if ([c.UUID.UUIDString.uppercaseString isEqualToString:@"AB7DE9BE-89FE-49AD-828F-118F09DF7FD2"] && c.isNotifying) {
        [self installVirtualController];
        os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "Controller input notifications enabled; synthetic gamepad is available to guest");
    }
}
- (void)peripheral:(CBPeripheral *)p didUpdateValueForCharacteristic:(CBCharacteristic *)c error:(NSError *)error {
    if (error) { os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "Notify error: %{public}@", error.localizedDescription); return; }
    NSData *d = c.value ?: [NSData data];
    if ([c.UUID.UUIDString.uppercaseString isEqualToString:@"AB7DE9BE-89FE-49AD-828F-118F09DF7FD2"]) {
        [self.latestInputReports setObject:d forKey:p.identifier];
        [self updateVirtualControllerFromReport:d peripheral:p];
    }
    NSString *uuid = c.UUID.UUIDString.uppercaseString;
    if ([uuid isEqualToString:@"C765A961-D9D8-4D36-A20A-5315B111836A"] && [self.pendingLEDCommands containsObject:p.identifier]) {
        [self.pendingLEDCommands removeObject:p.identifier];
        NSNumber *player = self.playerAssignments[p.identifier];
        self.connectionStatus = [NSString stringWithFormat:@"Player %@ indicator assigned. Start the app when ready.", player ?: @1];
        [self refreshPairingUI];
        os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "Joy-Con acknowledged player LED assignment: %@", player);
        CBCharacteristic *input = self.inputCharacteristics[p.identifier];
        if (input) [p setNotifyValue:YES forCharacteristic:input];
        return;
    }
    const unsigned char *b = d.bytes;
    NSMutableString *hex = [NSMutableString string];
    for (NSUInteger i=0; i<d.length; i++) [hex appendFormat:@"%02X ", b[i]];
    // Raw reports remain in the device log for protocol diagnostics. The parsed
    // button/stick state is forwarded to the synthetic extended-gamepad snapshot.
    os_log_with_type(self.logger, OS_LOG_TYPE_DEBUG, "Joy-Con report (%{public}lu bytes): %{public}@", (unsigned long)d.length, hex);
}
@end

static JBGuestController *JBControllerInstance;
__attribute__((constructor))
static void JoyBridgeTweakEntry(void) {
    @autoreleasepool {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!JBControllerInstance) JBControllerInstance = [JBGuestController new];
        });
    }
}
