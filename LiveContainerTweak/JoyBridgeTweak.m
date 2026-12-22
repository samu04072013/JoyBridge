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

@interface JBPairingViewController : UIViewController
@property(nonatomic,weak) JBGuestController *bridge;
@property(nonatomic,strong) UILabel *statusLabel;
@property(nonatomic,strong) UIStackView *deviceStack;
@property(nonatomic,strong) UIScrollView *deviceScrollView;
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

    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[title, subtitle, self.statusLabel, devicesTitle, self.deviceScrollView, scan, start]];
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
        [self.deviceScrollView.heightAnchor constraintEqualToConstant:220],
        [self.deviceStack.leadingAnchor constraintEqualToAnchor:self.deviceScrollView.contentLayoutGuide.leadingAnchor constant:10],
        [self.deviceStack.trailingAnchor constraintEqualToAnchor:self.deviceScrollView.contentLayoutGuide.trailingAnchor constant:-10],
        [self.deviceStack.topAnchor constraintEqualToAnchor:self.deviceScrollView.contentLayoutGuide.topAnchor constant:10],
        [self.deviceStack.bottomAnchor constraintEqualToAnchor:self.deviceScrollView.contentLayoutGuide.bottomAnchor constant:-10],
        [self.deviceStack.widthAnchor constraintEqualToAnchor:self.deviceScrollView.frameLayoutGuide.widthAnchor constant:-20]
    ]];
}
- (void)scanPressed { [self.bridge refreshScan]; }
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
    if (@available(iOS 13.0, *)) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        GCController *snapshot = [GCController controllerWithExtendedGamepad];
#pragma clang diagnostic pop
        if (!snapshot || !snapshot.extendedGamepad) {
            os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "Could not create extended-gamepad snapshot");
            return;
        }
        NSUInteger assignedPlayer = self.connectedPeripheral ? [self.playerAssignments[self.connectedPeripheral.identifier] unsignedIntegerValue] : 1;
        if (assignedPlayer < 1 || assignedPlayer > 8) assignedPlayer = 1;
        snapshot.playerIndex = (GCControllerPlayerIndex)(assignedPlayer - 1);
        self.virtualController = snapshot;
        self.virtualGamepad = snapshot.extendedGamepad;
        os_unfair_lock_lock(&JBInjectedControllerLock);
        JBInjectedController = snapshot;
        os_unfair_lock_unlock(&JBInjectedControllerLock);
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:GCControllerDidConnectNotification object:snapshot];
        });
        os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "Installed synthetic extended-gamepad snapshot in GCController.controllers");
    }
}

- (void)updateVirtualControllerFromReport:(NSData *)data peripheral:(CBPeripheral *)peripheral {
    if (!self.virtualGamepad || data.length < 16) return;
    const uint8_t *b = data.bytes;
    uint32_t buttons = (uint32_t)b[4] | ((uint32_t)b[5] << 8) |
                       ((uint32_t)b[6] << 16) | ((uint32_t)b[7] << 24);
    GCExtendedGamepad *pad = self.virtualGamepad;
    NSString *role = self.controllerRoles[peripheral.identifier] ?: @"pro";
    BOOL isPro = [role isEqualToString:@"pro"];
    BOOL isLeft = [role isEqualToString:@"left"];
    // Provisional bit assignments; validate against captured Joy-Con 2 / Pro reports.
    if (isPro || !isLeft) [pad.buttonA setValue:(buttons & (1u << 0)) ? 1.0f : 0.0f];
    if (isPro || !isLeft) [pad.buttonB setValue:(buttons & (1u << 1)) ? 1.0f : 0.0f];
    if (isPro || !isLeft) [pad.buttonX setValue:(buttons & (1u << 2)) ? 1.0f : 0.0f];
    if (isPro || !isLeft) [pad.buttonY setValue:(buttons & (1u << 3)) ? 1.0f : 0.0f];
    if (isPro || isLeft) [pad.leftShoulder setValue:(buttons & (1u << 4)) ? 1.0f : 0.0f];
    if (isPro || !isLeft) [pad.rightShoulder setValue:(buttons & (1u << 5)) ? 1.0f : 0.0f];
    if (isPro || isLeft) [pad.leftTrigger setValue:(buttons & (1u << 6)) ? 1.0f : 0.0f];
    if (isPro || !isLeft) [pad.rightTrigger setValue:(buttons & (1u << 7)) ? 1.0f : 0.0f];
    if (isPro || isLeft) [pad.leftThumbstickButton setValue:(buttons & (1u << 12)) ? 1.0f : 0.0f];
    if (isPro || !isLeft) [pad.rightThumbstickButton setValue:(buttons & (1u << 13)) ? 1.0f : 0.0f];
    float lx = ((float)((uint16_t)b[10] | ((uint16_t)(b[11] & 0x0F) << 8)) / 4095.0f) * 2.0f - 1.0f;
    float ly = ((float)((uint16_t)(b[11] >> 4) | ((uint16_t)b[12] << 4)) / 4095.0f) * 2.0f - 1.0f;
    float rx = ((float)((uint16_t)b[13] | ((uint16_t)(b[14] & 0x0F) << 8)) / 4095.0f) * 2.0f - 1.0f;
    float ry = ((float)((uint16_t)(b[14] >> 4) | ((uint16_t)b[15] << 4)) / 4095.0f) * 2.0f - 1.0f;
    if (isPro || isLeft) [pad.leftThumbstick setValueForXAxis:lx yAxis:ly];
    if (isPro || !isLeft) [pad.rightThumbstick setValueForXAxis:rx yAxis:ry];
    float dx = ((buttons & (1u << 10)) ? -1.0f : 0.0f) + ((buttons & (1u << 11)) ? 1.0f : 0.0f);
    float dy = ((buttons & (1u << 8)) ? 1.0f : 0.0f) - ((buttons & (1u << 9)) ? 1.0f : 0.0f);
    if (isPro || isLeft) [pad.dpad setValueForXAxis:dx yAxis:dy];
    self.connectionStatus = [NSString stringWithFormat:@"INPUT TEST  •  %@ connected  •  %@ reports: %lu bytes  •  buttons 0x%08X  •  L-stick %.2f, %.2f  •  R-stick %.2f, %.2f", role, peripheral.name ?: @"Controller", (unsigned long)data.length, buttons, lx, ly, rx, ry];
    [self refreshPairingUI];
}

- (void)removeVirtualController {
    GCController *snapshot = self.virtualController;
    if (!snapshot) return;
    os_unfair_lock_lock(&JBInjectedControllerLock);
    if (JBInjectedController == snapshot) JBInjectedController = nil;
    os_unfair_lock_unlock(&JBInjectedControllerLock);
    self.virtualController = nil;
    self.virtualGamepad = nil;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:GCControllerDidDisconnectNotification object:snapshot];
    });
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
    else if ([lowerName containsString:@"joy-con"] || [lowerName containsString:@"joycon"]) {
        // For Joy-Cons that omit their side in the advertised name, assign the
        // first one left and the next one right. Do not guess for other devices.
        NSUInteger joyCount = 0;
        for (NSUUID *knownID in self.controllerRoles) {
            NSString *knownRole = self.controllerRoles[knownID];
            if ([knownRole isEqualToString:@"left"] || [knownRole isEqualToString:@"right"]) joyCount++;
        }
        self.controllerRoles[p.identifier] = (joyCount % 2 == 0) ? @"left" : @"right";
    } else if (![self.controllerRoles[p.identifier] length]) self.controllerRoles[p.identifier] = @"unknown";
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
