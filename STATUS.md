# Implementation status (2026-12-21)

## Implemented
- xtool SwiftPM iOS application configuration and GitHub Actions IPA workflow.
- CoreBluetooth discovery of Switch 2 Joy-Con 2 advertisements.
- GATT connection, controller information read, and common input report notifications.
- Automatic player 1 LED assignment on initialization, plus a player 1–8 selector for connected controllers.
- Player LED patterns and command payload derived from the Joy-Con 2 demo implementation.
- Live left/right stick visualizers and 32 raw button-bit indicators.
- Report counter, raw input values, connection state, and diagnostic log.
- Portable tests for report decoding, command encoding, controller PID extraction, advertisement matching, and all eight player LED patterns.

## Hardware validation
- A physical Joy-Con 2 connection is still required to verify BLE initialization, player LED writes, and live report behavior on-device.
- The iOS app must be built with the macOS/iOS SDK through the configured xtool GitHub Actions workflow.
- Button indicators intentionally show raw bit positions until the complete button mapping is integrated.

## Test command
`cd Core && swift test`
