import Foundation

public enum JoyCon2Side: String, Codable, CaseIterable {
    case left = "Left"
    case right = "Right"
    case unknown = "Unknown"
}

public enum JoyCon2Protocol {
    public static let service = "AB7DE9BE-89FE-49AD-828F-118F09DF7FD0"
    public static let commonInput = "AB7DE9BE-89FE-49AD-828F-118F09DF7FD2"
    public static let leftInput = "CC1BBBB5-7354-4D32-A716-A81CB241A32A"
    public static let rightInput = "D5A9E01E-2FFC-4CCA-B20C-8B67142BF442"
    public static let command = "649D4AC9-8EB7-4E6C-AF44-1EA54FE5F005"
    public static let commandResponse = "C765A961-D9D8-4D36-A20A-5315B111836A"
    public static let output = "289326CB-A471-485D-A8F4-240C14F18241"

    public static let nintendoCompanyID: UInt16 = 0x0553
    public static let advertisementPrefix: [UInt8] = [0x01, 0x00, 0x03, 0x7E]

    public static let playerLEDPatterns: [Int: UInt8] = [1: 0x01, 2: 0x03, 3: 0x07, 4: 0x0F, 5: 0x09, 6: 0x05, 7: 0x0D, 8: 0x06]

    public static func isNintendoSwitch2Advertisement(companyID: UInt16?, manufacturerData: Data?) -> Bool {
        guard let manufacturerData else { return false }
        let hasNintendoPrefix = manufacturerData.range(of: Data(advertisementPrefix)) != nil
        // CoreBluetooth implementations may expose manufacturer data with or without
        // the two-byte company identifier. The caller passes nil only for prefix-only data.
        if companyID == nil { return manufacturerData.starts(with: advertisementPrefix) }
        return companyID == nintendoCompanyID && hasNintendoPrefix
    }
}

public enum JoyCon2Command {
    public static func make(commandID: UInt8, subcommandID: UInt8, data: Data = Data()) -> Data {
        Data([commandID, 0x91, 0x01, subcommandID, 0x00, UInt8(data.count), 0x00, 0x00]) + data
    }

    public static func playerLEDData(playerNumber: Int) -> Data {
        let number = min(max(playerNumber, 1), 8)
        return Data([JoyCon2Protocol.playerLEDPatterns[number] ?? 0x01, 0x00, 0x00, 0x00])
    }

    public static func memoryReadPayload(length: UInt8, address: UInt32) -> Data {
        var payload = Data([length, 0x7E, 0x00, 0x00])
        payload.append(UInt8(address & 0xFF))
        payload.append(UInt8((address >> 8) & 0xFF))
        payload.append(UInt8((address >> 16) & 0xFF))
        payload.append(UInt8((address >> 24) & 0xFF))
        return payload
    }

    public static func controllerProductID(fromMemoryReadResponse response: Data,
                                            expectedLength: UInt8,
                                            address: UInt32) throws -> UInt16 {
        let bytes = Array(response)
        guard bytes.count >= 8 + Int(expectedLength), bytes[0] == 0x02, bytes[1] == 0x01 else {
            throw CommandResponseError.malformed
        }
        let body = Array(bytes.dropFirst(8))
        let returnedAddress = UInt32(body[4]) | (UInt32(body[5]) << 8)
            | (UInt32(body[6]) << 16) | (UInt32(body[7]) << 24)
        guard body[0] == expectedLength, returnedAddress == address, body.count >= 22 else {
            throw CommandResponseError.unexpectedMemoryResponse
        }
        return UInt16(body[20]) | (UInt16(body[21]) << 8)
    }

    public enum CommandResponseError: Error {
        case malformed
        case unexpectedMemoryResponse
    }
}

public struct Stick12Bit: Equatable, Codable {
    public let x: UInt16
    public let y: UInt16

    public init(bytes: ArraySlice<UInt8>) throws {
        guard bytes.count == 3 else { throw ReportError.invalidStickLength }
        let b = Array(bytes)
        x = UInt16(b[0]) | (UInt16(b[1] & 0x0F) << 8)
        y = UInt16(b[1] >> 4) | (UInt16(b[2]) << 4)
    }
}

public struct JoyCon2InputReport: Equatable, Codable {
    public let counter: UInt32
    public let buttonsRaw: UInt32
    public let leftStick: Stick12Bit
    public let rightStick: Stick12Bit
    public let batteryMillivolts: UInt16?
    public let chargingState: UInt8?
    public let raw: Data

    public init(data: Data) throws {
        let b = Array(data)
        guard b.count >= 16 else { throw ReportError.tooShort(actual: b.count) }
        counter = UInt32(b[0]) | (UInt32(b[1]) << 8) | (UInt32(b[2]) << 16) | (UInt32(b[3]) << 24)
        buttonsRaw = UInt32(b[4]) | (UInt32(b[5]) << 8) | (UInt32(b[6]) << 16) | (UInt32(b[7]) << 24)
        leftStick = try Stick12Bit(bytes: b[10..<13])
        rightStick = try Stick12Bit(bytes: b[13..<16])
        if b.count >= 0x21 {
            batteryMillivolts = UInt16(b[0x1F]) | (UInt16(b[0x20]) << 8)
        } else {
            batteryMillivolts = nil
        }
        chargingState = b.count > 0x21 ? b[0x21] : nil
        raw = data
    }
}

public enum ReportError: Error, Equatable {
    case tooShort(actual: Int)
    case invalidStickLength
}

public struct MergedControllerState: Equatable {
    public var left: JoyCon2InputReport?
    public var right: JoyCon2InputReport?

    public init(left: JoyCon2InputReport? = nil, right: JoyCon2InputReport? = nil) {
        self.left = left
        self.right = right
    }

    public var isComplete: Bool { left != nil && right != nil }
}
