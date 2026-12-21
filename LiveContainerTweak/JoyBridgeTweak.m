#import <Foundation/Foundation.h>
#import <CoreBluetooth/CoreBluetooth.h>
#import <GameController/GameController.h>
#import <os/log.h>

// LiveContainer loads this dylib inside the guest process. This first-stage
// transport probe deliberately avoids private API hooks and does not pretend
// to manufacture a system GCController.
@interface JBGuestController : NSObject <CBCentralManagerDelegate, CBPeripheralDelegate>
@property(nonatomic,strong) CBCentralManager *central;
@property(nonatomic,strong) NSMutableDictionary<NSUUID *, CBPeripheral *> *peripherals;
@property(nonatomic,strong) NSMutableDictionary<NSUUID *, CBCharacteristic *> *inputCharacteristics;
@property(nonatomic,strong) os_log_t logger;
@end

@implementation JBGuestController
- (instancetype)init {
    if ((self = [super init])) {
        _peripherals = [NSMutableDictionary dictionary];
        _inputCharacteristics = [NSMutableDictionary dictionary];
        _logger = os_log_create("com.joybridge.livecontainer", "GuestTweak");
        os_log_with_type(_logger, OS_LOG_TYPE_DEFAULT, "JoyBridge tweak loaded in guest: %{public}@", NSBundle.mainBundle.bundleIdentifier);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.central = [[CBCentralManager alloc] initWithDelegate:self queue:dispatch_get_main_queue()];
        });
    }
    return self;
}
- (void)centralManagerDidUpdateState:(CBCentralManager *)central {
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "BLE state=%{public}ld", (long)central.state);
    if (central.state == CBManagerStatePoweredOn) {
        // Scan broadly: Joy-Con 2 advertisements aren't consistently surfaced
        // with the same local name/manufacturer-data representation by iOS.
        [central scanForPeripheralsWithServices:nil options:@{CBCentralManagerScanOptionAllowDuplicatesKey:@NO}];
    }
}
- (void)centralManager:(CBCentralManager *)central didDiscoverPeripheral:(CBPeripheral *)p
 advertisementData:(NSDictionary<NSString *,id> *)ad RSSI:(NSNumber *)RSSI {
    NSString *name = ad[CBAdvertisementDataLocalNameKey] ?: p.name ?: @"";
    NSData *manufacturer = ad[CBAdvertisementDataManufacturerDataKey];
    NSString *hex = @"";
    if (manufacturer.length) {
        const unsigned char *b = manufacturer.bytes;
        NSMutableString *s = [NSMutableString string];
        for (NSUInteger i=0; i<manufacturer.length; i++) [s appendFormat:@"%02X", b[i]];
        hex = s;
    }
    BOOL named = [name localizedCaseInsensitiveContainsString:@"Joy-Con 2"] ||
                 [name localizedCaseInsensitiveContainsString:@"Joycon 2"];
    // Keep a broad diagnostic path: many BLE devices will be seen, but only
    // connect automatically to explicitly named Joy-Con 2 devices.
    os_log_with_type(self.logger, OS_LOG_TYPE_DEBUG, "BLE %{public}@ RSSI=%{public}@ mfg=%{public}@", name, RSSI, hex);
    if (!named || self.peripherals[p.identifier]) return;
    self.peripherals[p.identifier] = p;
    p.delegate = self;
    [central stopScan];
    [central connectPeripheral:p options:nil];
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "Connecting to Joy-Con candidate %{public}@", name);
}
- (void)centralManager:(CBCentralManager *)central didConnectPeripheral:(CBPeripheral *)p {
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "Connected %{public}@", p.name);
    [p discoverServices:nil];
}
- (void)centralManager:(CBCentralManager *)central didFailToConnectPeripheral:(CBPeripheral *)p error:(NSError *)error {
    os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "BLE connect failed: %{public}@", error.localizedDescription);
    [self.peripherals removeObjectForKey:p.identifier];
}
- (void)centralManager:(CBCentralManager *)central didDisconnectPeripheral:(CBPeripheral *)p error:(NSError *)error {
    os_log_with_type(self.logger, OS_LOG_TYPE_DEFAULT, "BLE disconnected: %{public}@", error.localizedDescription);
    [self.peripherals removeObjectForKey:p.identifier];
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
            [uuid isEqualToString:@"C765A961-D9D8-4D36-A20A-5315B111836A"]) {
            [p setNotifyValue:YES forCharacteristic:c];
        }
    }
}
- (void)peripheral:(CBPeripheral *)p didUpdateValueForCharacteristic:(CBCharacteristic *)c error:(NSError *)error {
    if (error) { os_log_with_type(self.logger, OS_LOG_TYPE_ERROR, "Notify error: %{public}@", error.localizedDescription); return; }
    NSData *d = c.value ?: [NSData data];
    const unsigned char *b = d.bytes;
    NSMutableString *hex = [NSMutableString string];
    for (NSUInteger i=0; i<d.length; i++) [hex appendFormat:@"%02X ", b[i]];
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
