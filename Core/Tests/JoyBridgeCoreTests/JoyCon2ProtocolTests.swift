import XCTest
@testable import JoyBridgeCore

final class JoyCon2ProtocolTests: XCTestCase {
    func testDecodesCounterButtonsAndPackedSticks() throws {
        // left stick: x=0xABC, y=0x123; right stick: x=0x456, y=0x789
        let bytes: [UInt8] = [
            0x78, 0x56, 0x34, 0x12,
            0xEF, 0xCD, 0xAB, 0x89,
            0x00, 0x00,
            0xBC, 0x3A, 0x12,
            0x56, 0x94, 0x78
        ]
        let report = try JoyCon2InputReport(data: Data(bytes))
        XCTAssertEqual(report.counter, 0x12345678)
        XCTAssertEqual(report.buttonsRaw, 0x89ABCDEF)
        XCTAssertEqual(report.leftStick.x, 0xABC)
        XCTAssertEqual(report.leftStick.y, 0x123)
        XCTAssertEqual(report.rightStick.x, 0x456)
        XCTAssertEqual(report.rightStick.y, 0x789)
    }

    func testBuildsReadOnlyControllerInfoCommand() {
        let payload = JoyCon2Command.memoryReadPayload(length: 0x40, address: 0x13000)
        let command = JoyCon2Command.make(commandID: 0x02, subcommandID: 0x04, data: payload)
        XCTAssertEqual(Array(command), [0x02, 0x91, 0x01, 0x04, 0x00, 0x08, 0x00, 0x00,
                                         0x40, 0x7E, 0x00, 0x00, 0x00, 0x30, 0x01, 0x00])
    }

    func testExtractsProductIDFromControllerInfoResponse() throws {
        var response = Data([0x02, 0x01, 0, 0, 0, 0, 0, 0])
        var body = [UInt8](repeating: 0, count: 0x40)
        body[0] = 0x40
        body[4] = 0x00
        body[5] = 0x30
        body[6] = 0x01
        body[7] = 0x00
        body[20] = 0x67
        body[21] = 0x20
        response.append(contentsOf: body)
        XCTAssertEqual(try JoyCon2Command.controllerProductID(fromMemoryReadResponse: response,
                                                               expectedLength: 0x40,
                                                               address: 0x13000), 0x2067)
    }

    func testPlayerLEDPatternsMatchDemo() {
        let expected: [Int: [UInt8]] = [1: [0x01, 0, 0, 0], 2: [0x03, 0, 0, 0], 3: [0x07, 0, 0, 0], 4: [0x0F, 0, 0, 0], 5: [0x09, 0, 0, 0], 6: [0x05, 0, 0, 0], 7: [0x0D, 0, 0, 0], 8: [0x06, 0, 0, 0]]
        for (player, bytes) in expected {
            XCTAssertEqual(Array(JoyCon2Command.playerLEDData(playerNumber: player)), bytes)
        }
        XCTAssertEqual(JoyCon2Command.playerLEDData(playerNumber: 0), Data([0x01, 0, 0, 0]))
        XCTAssertEqual(JoyCon2Command.playerLEDData(playerNumber: 9), Data([0x06, 0, 0, 0]))
    }

    func testRejectsShortReport() {
        XCTAssertThrowsError(try JoyCon2InputReport(data: Data([0, 1, 2])))
    }

    func testAdvertisementPrefix() {
        XCTAssertTrue(JoyCon2Protocol.isNintendoSwitch2Advertisement(
            companyID: 0x0553,
            manufacturerData: Data([0x01, 0x00, 0x03, 0x7E, 0x66, 0x20])
        ))
        XCTAssertFalse(JoyCon2Protocol.isNintendoSwitch2Advertisement(
            companyID: 0x004C,
            manufacturerData: Data([0x01, 0x00, 0x03, 0x7E])
        ))
    }
}

