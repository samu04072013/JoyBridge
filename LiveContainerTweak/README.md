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
