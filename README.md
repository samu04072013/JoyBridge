# JoyBridge

JoyBridge is an iOS app for connecting Nintendo Switch 2 Joy-Con 2 controllers over Bluetooth Low Energy and visualizing their live input reports.

## Features

- BLE discovery using Nintendo manufacturer data.
- Connect and identify left/right controllers from controller information.
- Read-only controller information request and common input report notifications.
- Player indicator selection for players 1–8, sent to each connected controller and applied automatically after initialization.
- Live left/right stick visualizers, 32 raw button-bit indicators, report counters, and diagnostic logs.
- Swift protocol tests for report decoding, command encoding, controller identification, and all eight player LED patterns.

## Protocol implementation

The player indicator command follows the Joy-Con 2 demo implementation: command `0x09`, subcommand `0x07`, with a four-byte payload. The eight LED patterns are 01, 03, 07, 0F, 09, 05, 0D, and 06. The app does not perform Bluetooth pairing-key writes.

GATT service: `AB7DE9BE-89FE-49AD-828F-118F09DF7FD0`

- Common input: `AB7DE9BE-89FE-49AD-828F-118F09DF7FD2`
- Command: `649D4AC9-8EB7-4E6C-AF44-1EA54FE5F005`
- Command response: `C765A961-D9D8-4D36-A20A-5315B111836A`

## Build

Run `cd Core && swift test` for the portable protocol tests. The iOS app uses xtool; the GitHub Actions workflow builds the IPA on macOS and uploads it as the `JoyBridge-iOS` artifact.

Hardware behavior still needs confirmation on a physical controller. The visualizer displays the raw reports received by CoreBluetooth; it does not claim to provide a system-wide virtual gamepad.
