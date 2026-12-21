# JoyBridge

Early iOS SwiftUI/CoreBluetooth implementation for Nintendo Switch 2 Joy-Con 2 BLE discovery and input diagnostics.

## Current scope

- BLE scan without a service UUID filter.
- Nintendo manufacturer-data candidate detection (company ID `0x0553`, payload prefix `01 00 03 7E`).
- Connect to a selected peripheral and discover the Switch 2 GATT service.
- Subscribe to known input and command-response notification characteristics.
- Parse the common input report's counter, raw button bitfield, two packed 12-bit stick values, and optional battery fields.
- Display raw state and diagnostic logs.

## Important limitations

This is an early diagnostic build, not a finished controller driver. The app now enables command-response notifications and performs a read-only controller-info request before subscribing to common input reports. Full stick calibration reads, button-name mapping, reconnect/backoff handling, and hardware validation remain unfinished. Side classification from advertisement data is intentionally best-effort; unknown devices remain selectable rather than being hidden.

The app does not publish a system-wide virtual gamepad. Apple's `GCVirtualController` is designed for virtual controls in the app that implements it, not for injecting a controller into Minecraft Bedrock. A normal App Store app cannot make this app's BLE input appear as a universal Xbox/MFi controller to another app through the public GameController API.

## Protocol references

- GATT service: `AB7DE9BE-89FE-49AD-828F-118F09DF7FD0`
- Common input: `AB7DE9BE-89FE-49AD-828F-118F09DF7FD2`
- Left input: `CC1BBBB5-7354-4D32-A716-A81CB241A32A`
- Right input: `D5A9E01E-2FFC-4CCA-B20C-8B67142BF442`
- Command: `649D4AC9-8EB7-4E6C-AF44-1EA54FE5F005`
- Command response: `C765A961-D9D8-4D36-A20A-5315B111836A`

Protocol notes: https://eimu.vante.systems/docs/devices/joycon2/ and https://github.com/Nadeflore/switch2-controllers/blob/main/controller.py

## Build

The protocol core has its own SwiftPM package in `Core/` and can be validated on Linux with `cd Core && swift test`.

The iOS app uses xtool's SwiftPM app workflow. On a configured Gentoo/Linux machine with xtool, the Darwin/iOS SDK, and Apple signing set up, run `xtool dev` from this directory. This workspace has no iOS SDK or signing identity, so an IPA cannot be produced here.
