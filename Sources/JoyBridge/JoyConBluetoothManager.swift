import Foundation
import CoreBluetooth
import Combine
import JoyBridgeCore

struct DiscoveredJoyCon: Identifiable {
    let id: UUID
    let name: String
    let peripheral: CBPeripheral
    let side: JoyCon2Side
    let rssi: Int
    let manufacturerHex: String
}

@MainActor
final class JoyConBluetoothManager: NSObject, ObservableObject {
    @Published private(set) var stateText = "Bluetooth starting…"
    @Published private(set) var devices: [DiscoveredJoyCon] = []
    @Published private(set) var connected: [UUID: String] = [:]
    @Published private(set) var latestReports: [UUID: JoyCon2InputReport] = [:]
    @Published private(set) var connectedSides: [UUID: JoyCon2Side] = [:]
    @Published private(set) var log: [String] = []
    @Published private(set) var selectedPlayerNumber = 1

    var mergedButtonsRaw: UInt32 {
        latestReports.reduce(0) { partial, item in partial | item.value.buttonsRaw }
    }

    var mergedLeftStick: Stick12Bit? {
        latestReports.first { connectedSides[$0.key] == .left }?.value.leftStick
    }

    var mergedRightStick: Stick12Bit? {
        latestReports.first { connectedSides[$0.key] == .right }?.value.rightStick
    }
    @Published private(set) var isScanning = false

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var characteristics: [UUID: [CBUUID: CBCharacteristic]] = [:]
    private var pendingCommands: [UUID: (token: UUID, continuation: CheckedContinuation<Data, Error>)] = [:]
    private var initializationStarted = Set<UUID>()
    private let serviceUUID = CBUUID(string: JoyCon2Protocol.service)
    private let inputUUID = CBUUID(string: JoyCon2Protocol.commonInput)
    private let commandUUID = CBUUID(string: JoyCon2Protocol.command)
    private let responseUUID = CBUUID(string: JoyCon2Protocol.commandResponse)

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func startScan() {
        guard central.state == .poweredOn else {
            stateText = "Bluetooth is not ready"
            return
        }
        devices.removeAll()
        isScanning = true
        stateText = "Scanning for Switch 2 controllers…"
        // Scan without a service filter: Joy-Con 2 advertises its identity in manufacturer data.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        appendLog("Started BLE scan")
    }

    func stopScan() {
        central.stopScan()
        isScanning = false
        appendLog("Stopped BLE scan")
    }

    func connect(_ device: DiscoveredJoyCon, as side: JoyCon2Side) {
        stopScan()
        device.peripheral.delegate = self
        peripherals[device.id] = device.peripheral
        connectedSides[device.id] = side
        central.connect(device.peripheral, options: nil)
        appendLog("Connecting to \(device.name) as \(side.rawValue)")
    }

    func setPlayerNumber(_ number: Int) {
        let safeNumber = min(max(number, 1), 8)
        selectedPlayerNumber = safeNumber
        for id in connected.keys {
            guard let peripheral = peripherals[id], characteristics[id]?[commandUUID] != nil else { continue }
            Task { @MainActor in
                do {
                    try await self.applyPlayerNumber(safeNumber, to: peripheral)
                    self.appendLog("Set player indicator to player \(safeNumber)")
                } catch {
                    self.appendLog("Player LED update failed: \(error)")
                }
            }
        }
    }

    private func applyPlayerNumber(_ number: Int, to peripheral: CBPeripheral) async throws {
        let data = JoyCon2Command.playerLEDData(playerNumber: number)
        _ = try await sendCommand(0x09, subcommand: 0x07, data: data, to: peripheral)
    }

    func disconnect(_ id: UUID) {
        guard let peripheral = peripherals[id] else { return }
        central.cancelPeripheralConnection(peripheral)
    }

    private enum CommandError: Error {
        case missingCharacteristic
        case timeout
        case malformedResponse
    }

    private func sendCommand(_ command: UInt8, subcommand: UInt8, data: Data, to peripheral: CBPeripheral) async throws -> Data {
        guard let characteristic = characteristics[peripheral.identifier]?[commandUUID] else {
            throw CommandError.missingCharacteristic
        }
        let payload = JoyCon2Command.make(commandID: command, subcommandID: subcommand, data: data)
        return try await withCheckedThrowingContinuation { continuation in
            let token = UUID()
            pendingCommands[peripheral.identifier] = (token, continuation)
            peripheral.writeValue(payload, for: characteristic, type: .withoutResponse)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if let pending = self.pendingCommands[peripheral.identifier], pending.token == token {
                    self.pendingCommands.removeValue(forKey: peripheral.identifier)
                    pending.continuation.resume(throwing: CommandError.timeout)
                }
            }
        }
    }

    private func initializeController(_ peripheral: CBPeripheral) async {
        guard initializationStarted.insert(peripheral.identifier).inserted else { return }
        do {
            // Read controller information at 0x13000. This is a read-only command;
            // avoid the pairing-persistence command (0x15) entirely.
            let memoryRequest = JoyCon2Command.memoryReadPayload(length: 0x40, address: 0x13000)
            let response = try await sendCommand(0x02, subcommand: 0x04, data: memoryRequest, to: peripheral)
            let productID = try JoyCon2Command.controllerProductID(
                fromMemoryReadResponse: response,
                expectedLength: 0x40,
                address: 0x13000
            )
            let side: JoyCon2Side = productID == 0x2067 ? .left : (productID == 0x2066 ? .right : .unknown)
            if side != .unknown { connectedSides[peripheral.identifier] = side }
            appendLog("Controller info read; USB PID 0x\(String(productID, radix: 16)) (\(side.rawValue))")
            try await applyPlayerNumber(selectedPlayerNumber, to: peripheral)
            appendLog("Player \(selectedPlayerNumber) indicator set")
            if let input = characteristics[peripheral.identifier]?[inputUUID] {
                peripheral.setNotifyValue(true, for: input)
            } else {
                appendLog("Common input characteristic not found")
            }
        } catch {
            appendLog("Initialization failed: \(error). Input reports may not start.")
        }
    }

    private func appendLog(_ message: String) {
        let stamp = Date.now.formatted(date: .omitted, time: .standard)
        log.insert("[\(stamp)] \(message)", at: 0)
        if log.count > 100 { log.removeLast(log.count - 100) }
    }

    private nonisolated static func side(from data: Data) -> JoyCon2Side {
        // The advertisement PID layout varies between capture sources. Keep the device
        // selectable and resolve its side from the dedicated GATT characteristic if needed.
        let bytes = Array(data)
        if bytes.count >= 6 {
            for i in 0...(bytes.count - 2) {
                let pid = UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)
                if pid == 0x2067 { return .left }
                if pid == 0x2066 { return .right }
            }
        }
        return .unknown
    }
}

extension JoyConBluetoothManager: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            switch central.state {
            case .poweredOn: self.stateText = "Bluetooth ready"
            case .poweredOff: self.stateText = "Bluetooth is off"
            case .unauthorized: self.stateText = "Bluetooth permission denied"
            case .unsupported: self.stateText = "Bluetooth LE unsupported"
            case .resetting: self.stateText = "Bluetooth resetting"
            case .unknown: self.stateText = "Bluetooth state unknown"
            @unknown default: self.stateText = "Unknown Bluetooth state"
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any],
                                    rssi RSSI: NSNumber) {
        let manufacturer = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = localName ?? peripheral.name ?? "Unnamed BLE device"
        let prefixOnly = manufacturer?.starts(with: JoyCon2Protocol.advertisementPrefix) == true
        let companyID: UInt16? = manufacturer.flatMap { data in
            guard !prefixOnly, data.count >= 2 else { return nil }
            return UInt16(data[0]) | (UInt16(data[1]) << 8)
        }
        let payload: Data? = manufacturer.map { data in
            prefixOnly || data.count < 2 ? data : Data(data.dropFirst(2))
        }
        let isCandidate = JoyCon2Protocol.isNintendoSwitch2Advertisement(companyID: companyID, manufacturerData: payload)
            || name.localizedCaseInsensitiveContains("joy-con 2")
            || name.localizedCaseInsensitiveContains("joycon 2")
        guard isCandidate else { return }
        let item = DiscoveredJoyCon(
            id: peripheral.identifier,
            name: name,
            peripheral: peripheral,
            side: Self.side(from: payload ?? Data()),
            rssi: RSSI.intValue,
            manufacturerHex: manufacturer.map { $0.map { String(format: "%02X", $0) }.joined(separator: " ") } ?? "—"
        )
        Task { @MainActor in
            self.peripherals[peripheral.identifier] = peripheral
            if let index = self.devices.firstIndex(where: { $0.id == item.id }) {
                self.devices[index] = item
            } else {
                self.devices.append(item)
            }
            self.appendLog("Found candidate: \(name), RSSI \(RSSI)")
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([CBUUID(string: JoyCon2Protocol.service)])
        Task { @MainActor in
            self.connected[peripheral.identifier] = "Connected; discovering GATT…"
            self.appendLog("Connected: \(peripheral.name ?? peripheral.identifier.uuidString)")
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            self.connected.removeValue(forKey: peripheral.identifier)
            self.appendLog("Connection failed: \(error?.localizedDescription ?? "unknown error")")
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            self.connected.removeValue(forKey: peripheral.identifier)
            self.connectedSides.removeValue(forKey: peripheral.identifier)
            self.characteristics.removeValue(forKey: peripheral.identifier)
            self.initializationStarted.remove(peripheral.identifier)
            if let pending = self.pendingCommands.removeValue(forKey: peripheral.identifier) {
                pending.continuation.resume(throwing: CommandError.timeout)
            }
            self.latestReports.removeValue(forKey: peripheral.identifier)
            self.appendLog("Disconnected: \(error?.localizedDescription ?? "normal disconnect")")
        }
    }
}

extension JoyConBluetoothManager: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let services = peripheral.services else {
            Task { @MainActor in self.appendLog("GATT service discovery error: \(error?.localizedDescription ?? "no services")") }
            return
        }
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        guard error == nil, let chars = service.characteristics else { return }
        let map = Dictionary(uniqueKeysWithValues: chars.map { ($0.uuid, $0) })
        Task { @MainActor in
            self.characteristics[peripheral.identifier] = map
            self.connected[peripheral.identifier] = "GATT discovered; enabling command responses…"
            self.appendLog("Discovered \(chars.count) characteristics")
            guard let response = map[self.responseUUID] else {
                self.appendLog("Command response characteristic missing")
                return
            }
            peripheral.setNotifyValue(true, for: response)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateNotificationStateFor characteristic: CBCharacteristic,
                                error: Error?) {
        Task { @MainActor in
            if let error {
                self.appendLog("Notify error: \(error.localizedDescription)")
            } else {
                self.appendLog("Notifications \(characteristic.isNotifying ? "enabled" : "disabled"): \(characteristic.uuid)")
                if characteristic.uuid == self.responseUUID && characteristic.isNotifying {
                    await self.initializeController(peripheral)
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        guard error == nil, let data = characteristic.value else { return }
        if characteristic.uuid == responseUUID {
            Task { @MainActor in
                if let pending = self.pendingCommands.removeValue(forKey: peripheral.identifier) {
                    pending.continuation.resume(returning: data)
                } else {
                    self.appendLog("Unsolicited command response: \(data.map { String(format: "%02X", $0) }.joined(separator: " "))")
                }
            }
            return
        }
        do {
            let report = try JoyCon2InputReport(data: data)
            Task { @MainActor in
                self.latestReports[peripheral.identifier] = report
                self.connected[peripheral.identifier] = "Receiving input reports (\(data.count) bytes)"
            }
        } catch {
            let hex = data.map { String(format: "%02X", $0) }.joined(separator: " ")
            Task { @MainActor in self.appendLog("Unparsed report (\(data.count) bytes): \(hex)") }
        }
    }
}
