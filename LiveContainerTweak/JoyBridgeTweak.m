#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreBluetooth/CoreBluetooth.h>
#import <GameController/GameController.h>
#import <os/log.h>

@class JBGuestController;

@interface JBPairingViewController : UIViewController
@property(nonatomic,weak) JBGuestController *bridge;
@property(nonatomic,strong) UILabel *statusLabel;
@property(nonatomic,strong) UIStackView *deviceStack;
@end

@interface JBGuestController : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate>
@property(nonatomic,strong) CBCentralManager *central;
@property(nonatomic,strong) NSMutableDictionary<NSUUID *, CBPeripheral *> *peripherals;
@property(nonatomic,strong) NSMutableSet<NSUUID *> *connecting;
@property(nonatomic,strong) NSMutableDictionary<NSUUID *, CBCharacteristic *> *inputCharacteristics;
@property(nonatomic,strong) os_log_t logger;
@property(nonatomic,strong) UIWindow *pairingWindow;
@property(nonatomic,weak) UIWindow *previousKeyWindow;
@property(nonatomic,strong) JBPairingViewController *pairingController;
@property(nonatomic,strong) CBPeripheral *connectedPeripheral;
@property(nonatomic,copy) NSString *connectionStatus;
- (void)refreshScan;
- (void)connectPeripheral:(CBPeripheral *)peripheral;
- (void)startGame;
- (void)refreshPairingUI;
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
    subtitle.text = @"Connect your Joy-Con 2, then start the game.";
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

    UIStackView *content = [[UIStackView alloc] initWithArrangedSubviews:@[title, subtitle, self.statusLabel, devicesTitle, self.deviceStack, scan, start]];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 18;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:content];

    UILayoutGuide *safe = root.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:28],
        [content.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-28],
        [content.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [content.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:24],
        [content.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-24]
    ]];
}
- (void)scanPressed { [self.bridge refreshScan]; }
- (void)startPressed { [self.bridge startGame]; }
- (void)showDevice:(CBPeripheral *)peripheral {
    for (UIView *view in self.deviceStack.arrangedSubviews) {
        if ([view.accessibilityIdentifier isEqualToString:peripheral.identifier.UUIDString]) return;
    }
    NSString *name = peripheral.name.length ? peripheral.name : @"Joy-Con 2";
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:[NSString stringWithFormat:@"＋  %@", name] forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    button.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    button.layer.cornerRadius = 10;
    button.contentEdgeInsets = UIEdgeInsetsMake(14, 14, 14, 14);
    button.accessibilityIdentifier = peripheral.identifier.UUIDString;
    [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *action) {
        [self.bridge connectPeripheral:peripheral];
    }] forControlEvents:UIControlEventTouchUpInside];
    [self.deviceStack addArrangedSubview:button];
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
    self.pairingWindow = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.pairingWindow.windowLevel = UIWindowLevelAlert + 2;
    self.pairingController = [JBPairingViewController new];
    self.pairingController.bridge = self;
    self.pairingWindow.rootViewController = self.pairingController;
    [self.pairingWindow makeKeyAndVisible];
}
- (void)startGame {
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "User dismissed JoyBridge launch gate");
    self.pairingWindow.hidden = YES;
    self.pairingWindow.rootViewController = nil;
    [self.previousKeyWindow makeKeyWindow];
    self.pairingWindow = nil;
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
    self.connectionStatus = @"Scanning for Joy-Con 2…";
    [self refreshPairingUI];
    [self.central stopScan];
    [self.central scanForPeripheralsWithServices:nil options:@{CBCentralManagerScanOptionAllowDuplicatesKey:@NO}];
}
- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "BLE state=%{public}ld", (long)central.state);
    if (central.state == CBManagerStatePoweredOn) {
        self.connectionStatus = @"Bluetooth ready. Searching for Joy-Con 2…";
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
                 [name localizedCaseInsensitiveContainsString:@"Joy-Con"];
    const uint8_t prefix[] = {0x01, 0x00, 0x03, 0x7E};
    BOOL advertised = manufacturer.length >= sizeof(prefix) &&
        memcmp(manufacturer.bytes, prefix, sizeof(prefix)) == 0;
    return named || advertised;
}
- (void)centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)p
 advertisementData:(NSDictionary<NSString *,id> *)ad RSSI:(NSNumber *)RSSI {
    NSString *name = ad[CBAdvertisementDataLocalNameKey] ?: p.name ?: @"";
    NSData *manufacturer = ad[CBAdvertisementDataManufacturerDataKey];
    if (![self isJoyConCandidate:name manufacturer:manufacturer]) return;
    self.peripherals[p.identifier] = p;
    p.delegate = self;
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "Joy-Con candidate %{public}@ RSSI=%{public}@", name, RSSI);
    [self.pairingController showDevice:p];
    if (self.peripherals.count == 1 && !self.connectedPeripheral) {
        self.connectionStatus = @"Joy-Con found. Tap it to connect.";
        [self refreshPairingUI];
    }
}
- (void)connectPeripheral:(CBPeripheral *)p {
    if (!p || self.central.state != CBManagerStatePoweredOn) return;
    self.connectionStatus = [NSString stringWithFormat:@"Connecting to %@…", p.name ?: @"Joy-Con 2"];
    [self refreshPairingUI];
    [self.central stopScan];
    [self.connecting addObject:p.identifier];
    [self.central connectPeripheral:p options:nil];
}
- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)p {
    self.connectedPeripheral = p;
    [self.connecting removeObject:p.identifier];
    self.connectionStatus = [NSString stringWithFormat:@"Connected: %@. Start the app when ready.", p.name ?: @"Joy-Con 2"];
    [self refreshPairingUI];
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "Connected %{public}@", p.name);
    [p discoverServices:nil];
}
- (void)centralManager:(CBCentralManager *)central didFailToConnectPeripheral:(CBPeripheral *)p error:(NSError *)error {
    [self.connecting removeObject:p.identifier];
    self.connectionStatus = [NSString stringWithFormat:@"Connection failed: %@", error.localizedDescription ?: @"unknown error"];
    [self refreshPairingUI];
    os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "BLE connect failed: %{public}@", error.localizedDescription);
}
- (void)centralManager:(CBCentralManager *)central didDisconnectPeripheral:(CBPeripheral *)p error:(NSError *)error {
    if (self.connectedPeripheral == p) self.connectedPeripheral = nil;
    [self.inputCharacteristics removeObjectForKey:p.identifier];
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
        if ([uuid isEqualToString:@"AB7DE9BE-89FE-49AD-828F-118F09DF7FD2"] ||
            [uuid isEqualToString:@"CC1BBBB5-7354-4D32-A716-A81CB241A32A"] ||
            [uuid isEqualToString:@"D5A9E01E-2FFC-4CCA-B20C-8B67142BF442"] ||
            [uuid isEqualToString:@"C765A961-D9D8-4D36-A20A-5315B111836A"]) {
            [p setNotifyValue:YES forCharacteristic:c];
            if ([c.UUID.UUIDString.uppercaseString isEqualToString:@"AB7DE9BE-89FE-49AD-828F-118F09DF7FD2"])
                self.inputCharacteristics[p.identifier] = c;
        }
    }
}
- (void)peripheral:(CBPeripheral *)p didUpdateValueForCharacteristic:(CBCharacteristic *)c error:(NSError *)error {
    if (error) { os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "Notify error: %{public}@", error.localizedDescription); return; }
    NSData *d = c.value ?: [NSData data];
    const unsigned char *b = d.bytes;
    NSMutableString *hex = [NSMutableString string];
    for (NSUInteger i=0; i<d.length; i++) [hex appendFormat:@"%02X ", b[i]];
    // Transport is live, but these reports are not yet converted into input
    // events consumed by Minecraft. Do not label BLE reception as gamepad injection.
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
