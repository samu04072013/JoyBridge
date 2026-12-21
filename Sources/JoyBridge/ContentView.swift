import SwiftUI
import JoyBridgeCore

struct ContentView: View {
    @EnvironmentObject private var bluetooth: JoyConBluetoothManager

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Circle().fill(bluetooth.stateText == "Bluetooth ready" ? .green : .orange).frame(width: 9, height: 9)
                        Text(bluetooth.stateText).font(.subheadline)
                    }
                    HStack {
                        Button(bluetooth.isScanning ? "Stop scan" : "Scan for Joy-Con 2") {
                            bluetooth.isScanning ? bluetooth.stopScan() : bluetooth.startScan()
                        }
                        .buttonStyle(.borderedProminent)
                        Spacer()
                        Text("\(bluetooth.devices.count) found").foregroundStyle(.secondary)
                    }
                }

                Section("Discovered controllers") {
                    if bluetooth.devices.isEmpty {
                        Text("No Joy-Con 2 found yet. Detach a controller and hold SYNC until its LEDs scroll, then scan.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(bluetooth.devices) { device in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(device.name).font(.headline)
                                Spacer()
                                Text(device.side.rawValue).font(.caption).foregroundStyle(.secondary)
                            }
                            Text("RSSI \(device.rssi) dBm · \(device.id.uuidString.prefix(8))")
                                .font(.caption).foregroundStyle(.secondary)
                            Text("Manufacturer: \(device.manufacturerHex)")
                                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                            HStack {
                                Button("Connect as L") { bluetooth.connect(device, as: .left) }
                                    .buttonStyle(.bordered)
                                Button("Connect as R") { bluetooth.connect(device, as: .right) }
                                    .buttonStyle(.bordered)
                            }
                        }.padding(.vertical, 4)
                    }
                }

                Section("Connected devices") {
                    if bluetooth.connected.isEmpty {
                        Text("Nothing connected").foregroundStyle(.secondary)
                    }
                    ForEach(bluetooth.connected.keys.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(bluetooth.connected[id] ?? "Connected")
                            if let report = bluetooth.latestReports[id] {
                                Text("Counter: \(report.counter) · Buttons raw: 0x\(String(report.buttonsRaw, radix: 16))")
                                    .font(.system(.caption, design: .monospaced))
                                Text("Left stick: \(report.leftStick.x), \(report.leftStick.y)")
                                    .font(.caption)
                                Text("Right stick: \(report.rightStick.x), \(report.rightStick.y)")
                                    .font(.caption)
                            }
                            Button("Disconnect", role: .destructive) { bluetooth.disconnect(id) }
                                .buttonStyle(.borderless)
                        }
                    }
                }

                Section("Merged controller state") {
                    Text("Combined buttons: 0x\(String(bluetooth.mergedButtonsRaw, radix: 16))")
                        .font(.system(.caption, design: .monospaced))
                    Text("Left stick: \(bluetooth.mergedLeftStick.map { "\($0.x), \($0.y)" } ?? "not assigned")")
                    Text("Right stick: \(bluetooth.mergedRightStick.map { "\($0.x), \($0.y)" } ?? "not assigned")")
                    Text("Connected as L: \(bluetooth.connectedSides.values.filter { $0 == .left }.count) · R: \(bluetooth.connectedSides.values.filter { $0 == .right }.count)")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Development status") {
                    Label("BLE discovery and GATT inspection implemented", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Label("Raw common-report parser implemented", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Label("Protocol initialization handshake pending", systemImage: "hourglass").foregroundStyle(.orange)
                    Label("Minecraft system-wide input injection unavailable through public iOS APIs", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }

                Section("Diagnostic log") {
                    ForEach(Array(bluetooth.log.prefix(30).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("JoyBridge")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Text("0.1.0").font(.caption).foregroundStyle(.secondary) } }
        }
    }
}
