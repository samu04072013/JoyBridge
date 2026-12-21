import SwiftUI
import JoyBridgeCore

struct ContentView: View {
    @EnvironmentObject private var bluetooth: JoyConBluetoothManager

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 8) {
                        Circle().fill(bluetooth.stateText == "Bluetooth ready" ? .green : .orange)
                            .frame(width: 9, height: 9)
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

                Section("Player indicator") {
                    Picker("Player number", selection: Binding(
                        get: { bluetooth.selectedPlayerNumber },
                        set: { bluetooth.setPlayerNumber($0) }
                    )) {
                        ForEach(1...8, id: \.self) { number in
                            Text("Player \(number)").tag(number)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("The selected player pattern is sent to every connected controller and applied automatically when a controller initializes.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Live controller visualizer") {
                    HStack(alignment: .top, spacing: 12) {
                        StickVisualizer(title: "Left stick", stick: bluetooth.mergedLeftStick)
                        StickVisualizer(title: "Right stick", stick: bluetooth.mergedRightStick)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Button bits").font(.headline)
                            Spacer()
                            Text(String(format: "%08X", bluetooth.mergedButtonsRaw))
                                .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 8), spacing: 7) {
                            ForEach(0..<32, id: \.self) { bit in
                                let active = (bluetooth.mergedButtonsRaw & (UInt32(1) << UInt32(bit))) != 0
                                Text("\(bit)")
                                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 27)
                                    .background(active ? Color.green.opacity(0.8) : Color.secondary.opacity(0.13))
                                    .foregroundStyle(active ? .black : .secondary)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                        }
                        Text("Green cells indicate currently active raw button bits.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    HStack {
                        Label("Left: \(bluetooth.connectedSides.values.filter { $0 == .left }.count)", systemImage: "gamecontroller")
                        Spacer()
                        Label("Right: \(bluetooth.connectedSides.values.filter { $0 == .right }.count)", systemImage: "gamecontroller.fill")
                    }
                    .font(.caption).foregroundStyle(.secondary)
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
                                Button("Connect as L") { bluetooth.connect(device, as: .left) }.buttonStyle(.bordered)
                                Button("Connect as R") { bluetooth.connect(device, as: .right) }.buttonStyle(.bordered)
                            }
                        }.padding(.vertical, 4)
                    }
                }

                Section("Connected controllers") {
                    if bluetooth.connected.isEmpty {
                        Text("Nothing connected").foregroundStyle(.secondary)
                    }
                    ForEach(bluetooth.connected.keys.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(bluetooth.connected[id] ?? "Connected")
                            if let report = bluetooth.latestReports[id] {
                                Text("Counter: \(report.counter) · Buttons: 0x\(String(report.buttonsRaw, radix: 16))")
                                    .font(.system(.caption, design: .monospaced))
                                Text("Left: \(report.leftStick.x), \(report.leftStick.y) · Right: \(report.rightStick.x), \(report.rightStick.y)")
                                    .font(.caption)
                            }
                            Button("Disconnect", role: .destructive) { bluetooth.disconnect(id) }
                                .buttonStyle(.borderless)
                        }
                    }
                }

                Section("Diagnostic log") {
                    ForEach(Array(bluetooth.log.prefix(30).enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("JoyBridge")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Text("0.2.0").font(.caption).foregroundStyle(.secondary) } }
        }
    }
}

private struct StickVisualizer: View {
    let title: String
    let stick: Stick12Bit?

    var body: some View {
        VStack(spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold))
            GeometryReader { geometry in
                let side = min(geometry.size.width, geometry.size.height)
                let x = stick.map { (CGFloat($0.x) / 4095.0 - 0.5) * side * 0.72 } ?? 0
                let y = stick.map { (0.5 - CGFloat($0.y) / 4095.0) * side * 0.72 } ?? 0
                ZStack {
                    Circle().fill(Color.secondary.opacity(0.08))
                    Circle().stroke(Color.secondary.opacity(0.35), lineWidth: 1)
                    Path { path in
                        path.move(to: CGPoint(x: side / 2, y: 0))
                        path.addLine(to: CGPoint(x: side / 2, y: side))
                        path.move(to: CGPoint(x: 0, y: side / 2))
                        path.addLine(to: CGPoint(x: side, y: side / 2))
                    }.stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                    Circle().fill(stick == nil ? Color.gray : Color.cyan)
                        .frame(width: 18, height: 18)
                        .shadow(color: .cyan.opacity(0.4), radius: 5)
                        .offset(x: x, y: y)
                }
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .aspectRatio(1, contentMode: .fit)
            if let stick {
                Text("X \(stick.x)  Y \(stick.y)")
                    .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
            } else {
                Text("Waiting for input").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }
}
