# Implementation status (2026-12-21)

## Implemented
- xtool SwiftPM application manifest and bundle configuration.
- SwiftUI diagnostic screen.
- CoreBluetooth scan of all BLE advertisements (no GATT-service scan filter).
- Nintendo manufacturer-data candidate recognition for company ID 0x0553 and prefix 01 00 03 7E, with handling for CoreBluetooth exposing manufacturer data with or without the company identifier.
- Manual left/right assignment when connecting.
- GATT service discovery, command-response notification subscription, read-only controller-info request, and common input report notification subscription.
- Common input report parser for counter, raw buttons, packed 12-bit sticks, battery voltage, and charging byte.
- Basic combined raw button/stick display.
- Pure Swift tests for advertisement recognition, command encoding, controller-info PID extraction, packed stick decoding, and malformed reports.

## Not yet implemented / not validated
- No physical Joy-Con 2 has been connected to this build.
- No iOS SDK is present in this execution environment; app target has only been syntax-parsed, not typechecked against Apple's frameworks or built as an IPA.
- Command-response timing and report startup require hardware validation.
- Product ID readback is used to refine side assignment, but advertisement PID parsing is still best-effort.
- Factory/user stick calibration reads are not implemented.
- Individual button bit names/mapping are not implemented; buttons remain a raw bitfield.
- Robust BLE reconnect/backoff, battery display, rumble, motion and input latency tuning are not implemented.
- No system-wide virtual controller can be published through the public iOS APIs used here; Minecraft Bedrock cannot consume this app's BLE input as a gamepad.

## Test results
- `cd Core && swift test`: 5 tests passed, 0 failures on Swift 6.2.1 Linux.
- Root `swift package dump-package`: passed.
- `swiftc -frontend -parse` on the three iOS app source files: passed.
