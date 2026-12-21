# JoyBridge LiveContainer tweak (experimental)

This is a first-stage in-process BLE transport probe intended to be imported as
an app-specific tweak in LiveContainer. It reuses the Joy-Con 2 GATT UUIDs from
the JoyBridge app and logs discovery, connection, and input notification data.

## Build

Build with Theos for arm64:

```sh
make package
```

The resulting package contains `JoyBridge.dylib`. Import that dylib from
LiveContainer's Tweaks tab, create an app-specific folder, import the dylib,
and assign that folder to the Minecraft guest app.

## Current scope and limitation

This proves whether a tweak loaded inside the guest can independently access
CoreBluetooth and receive Joy-Con data. It does **not** yet expose a virtual
`GCController` to the game. Apple's public `GCVirtualController` API is for
the game itself to create its own on-screen virtual controller; it is not an
API for a third-party tweak to register an arbitrary physical BLE controller
as a system controller.

Minecraft Bedrock may use GameController, Unity input internals, or another
input path depending on version. A game-specific input adapter must be
implemented and verified before claiming gameplay support. No private API or
system-wide controller injection is attempted in this first stage.
