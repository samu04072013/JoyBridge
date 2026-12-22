# JoyBridge LiveContainer tweak (experimental)

This Theos tweak is injected into the selected guest app by LiveContainer. It shows a JoyBridge launch gate inside the guest process, scans for Joy-Con devices, lets the user select/connect a discovered controller, and provides a Start App button that dismisses the gate to reveal the already-running guest app.

## Build

    cd LiveContainerTweak
    make package

The GitHub Actions workflow builds an arm64 package and publishes the JoyBridge.dylib plus Debian package as an artifact. Import the dylib from LiveContainer's Tweaks tab and assign it to the Minecraft Bedrock guest.

## Current implementation status

- In-process launch/pairing overlay: implemented.
- BLE discovery, selection, connection and input-notification subscription: implemented as a transport layer.
- Start App: dismisses the overlay; LiveContainer has already launched the guest process underneath it.
- Gamepad injection into Minecraft: NOT implemented yet. The received Joy-Con reports are currently logged, not exposed as a GCController and not translated into Minecraft touch or game input events.

A tweak loaded inside one app cannot make iOS register a system-wide physical controller merely by receiving BLE notifications. Minecraft-specific input delivery needs its own adapter and device testing. A successful build or BLE connection must not be treated as proof of playable controller support.


### Automatic player indicator assignment

When a Joy-Con 2 connects, the tweak automatically assigns the lowest available player slot (Player 1 first, then 2–8) and sends the matching player-LED command through the command characteristic. It waits for the command-response notification before reporting the assignment as complete, then enables the common input-report notification. A disconnected controller releases its player slot.


### Synthetic GameController input (experimental)

The tweak now creates an extended-gamepad snapshot and hooks the guest process's `+[GCController controllers]` result so the snapshot is discoverable inside the injected app. It posts GameController connect/disconnect notifications and updates the snapshot from Joy-Con 2 BLE input reports. The current button bit assignments are provisional; stick values are normalized from the parsed 12-bit axes.

This is an in-process compatibility technique, not system-wide iOS controller registration. Minecraft may cache the controller list or depend on live input callbacks rather than polling. The implementation has not yet been validated in Minecraft on-device, and the report button layout still needs confirmation from real Joy-Con 2 captures.


### Synthetic GameController input (experimental)

Once Joy-Con 2 input notifications are active, the tweak creates an extended-gamepad snapshot and hooks the guest process's `+[GCController controllers]` result so the snapshot is discoverable inside the injected app. It posts GameController connect/disconnect notifications and updates the snapshot from Joy-Con 2 BLE input reports. The current button bit assignments are provisional; stick values are normalized from the parsed 12-bit axes.

This is an in-process compatibility technique, not system-wide iOS controller registration. Minecraft may cache the controller list or depend on live input callbacks rather than polling. The implementation has not yet been validated in Minecraft on-device, and the report button layout still needs confirmation from real Joy-Con 2 captures.


## Controller support and startup tester

The startup gate now lists all CoreBluetooth-visible BLE peripherals without filtering by advertised name or manufacturer data. It continues scanning while a device connects, allowing both Joy-Con 2 halves to be discovered in one session. It enumerates all GATT services and characteristics and reports unknown layouts instead of silently discarding third-party devices. Multiple Joy-Con 2 peripherals can be connected: devices identified as `(L)` or left are mapped to the left stick, left shoulder/trigger and D-pad; `(R)` or right devices are mapped to the right stick, right shoulder/trigger and face buttons. A device explicitly named Pro Controller is mapped as a full extended gamepad; unknown devices are not guessed to be Nintendo controllers. If a Joy-Con name does not advertise its side, the first unnamed Joy-Con is assigned left and the next right. The startup screen doubles as a live input tester and displays the latest report size, button bitfield and stick values when input reports arrive.

**Limitations:** this is still experimental. Nintendo Switch 2 Pro Controller GATT compatibility and exact report/button layouts have not been verified on hardware. Joy-Con side detection relies on advertised names, not the controller product-ID memory read. The synthetic `GCController` snapshot is an in-process compatibility technique, not system-level controller registration. Verify actual in-game input on the target iPhone before treating support as complete.


### Bluetooth transport boundary

CoreBluetooth only discovers Bluetooth Low Energy peripherals. A controller paired in iOS Settings over Bluetooth Classic HID may be completely invisible to CBCentralManager, and an ordinary in-process LiveContainer tweak cannot turn that classic HID device into a readable BLE peripheral. The Afterglow LIC 3 Pro Controller must first be exposed by iOS through GameController or another permitted HID interface; if neither framework exposes it to the guest app, this tweak cannot read its buttons through CoreBluetooth. Broad BLE scanning is diagnostic support, not a claim of generic HID support.
