import SwiftUI
import AppKit
import CoreBluetooth

struct ContentView: View {
    @ObservedObject var model: SpeakerController
    @ObservedObject private var ble: BluetoothScan
    let menuBarPanel: Bool
    let onChangeMode: (PresentationMode) -> Void

    init(model: SpeakerController, menuBarPanel: Bool, onChangeMode: @escaping (PresentationMode) -> Void) {
        self.model = model
        self.ble = model.ble
        self.menuBarPanel = menuBarPanel
        self.onChangeMode = onChangeMode
    }

    private var selectedIndex: Int? { model.nodes.firstIndex { $0.id == model.selected } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("AIYIMA S400").font(.system(size: 29, weight: .semibold))
                    Text("Speaker control").foregroundStyle(.secondary)
                }
                Spacer()
                Label {
                    Text(model.speaker.map { "\($0.name) · \($0.transport.title)" } ?? "Audio disconnected")
                } icon: {
                    if let icon = model.speaker?.transport.icon {
                        Image(nsImage: icon)
                    } else {
                        Image(systemName: "speaker.slash")
                    }
                }
                    .font(.callout).foregroundStyle(model.speaker == nil ? Color.secondary : Color.green)
                Button("Refresh") { model.discover() }.disabled(model.busy)
            }.padding(menuBarPanel ? 14 : 20)
            Divider()
            TabView {
                audioTab.tabItem { Label("Controls", systemImage: "slider.horizontal.3") }
                dspTab.tabItem { Label("DSP / EQ", systemImage: "waveform.path") }
                bluetoothTab.tabItem { Label("Bluetooth", systemImage: "antenna.radiowaves.left.and.right") }
                PresentationSettings(mode: menuBarPanel ? .menuBar : .window, onChangeMode: onChangeMode).tabItem { Label("Settings", systemImage: "gearshape") }
            }.padding(14)
            Divider()
            HStack {
                if model.busy { ProgressView().controlSize(.small) }
                Text(model.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                Spacer()
                if menuBarPanel {
                    Button {
                        NSApp.terminate(nil)
                    } label: {
                        Image(systemName: "power")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.borderless)
                    .help("Quit")
                    .accessibilityLabel("Quit")
                }
            }.padding(12)
        }
        .background {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()
        }
        .onAppear { model.loadOnce() }

    }

    var audioTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                GroupBox("Playback volume • macOS") {
                    HStack {
                        Image(systemName: "speaker.fill")
                        Slider(value: $model.volume, in: 0...1, onEditingChanged: { editing in
                            if !editing { model.action { try model.speaker?.setVolume(Float(model.volume)); model.refreshAudio() } }
                        }).disabled(model.speaker?.volume == nil)
                        Text("\(Int(model.volume * 100))%").monospacedDigit().frame(width: 54)
                        Button(model.speaker?.mute == true ? "Unmute" : "Mute") {
                            model.action { if let speaker = model.speaker { try speaker.setMute(!(speaker.mute ?? false)); model.refreshAudio() } }
                        }.disabled(model.speaker?.mute == nil)
                    }.padding(8)
                    if model.speaker?.volume == nil {
                        Text("The connected audio device does not expose macOS volume. Use the USB DSP gain below.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                GroupBox("Sound mode • AIYIMA presets") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            ForEach(SpeakerPreset.allCases, id: \.self) { mode in
                                Button {
                                    model.applyFactoryPreset(mode)
                                } label: {
                                    Label(mode.title, systemImage: model.activePreset == mode ? "checkmark.circle.fill" : "circle")
                                        .frame(minWidth: 90)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(model.activePreset == mode ? .accentColor : .gray)
                            }
                            Spacer()
                        }
                        Text(model.activePreset.map { "DSP matches \($0.title)" } ?? (!model.usbConnected ? "USB DSP disconnected or unreadable" : "DSP settings are custom"))
                            .font(.caption).foregroundStyle(.secondary)
                    }.padding(8).disabled(model.busy || !model.usbConnected || model.nodes.isEmpty)
                }
                GroupBox("Tone • USB DSP pre-EQ") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack { Text("Bass").frame(width: 62, alignment: .leading); Slider(value: $model.bass, in: -6...6, step: 0.5); Text(String(format:"%+.1f dB",model.bass)).monospacedDigit().frame(width: 78) }
                        HStack { Text("Treble").frame(width: 62, alignment: .leading); Slider(value: $model.treble, in: -6...6, step: 0.5); Text(String(format:"%+.1f dB",model.treble)).monospacedDigit().frame(width: 78) }
                        HStack {
                            Button("Reset tone") { model.bass = 0; model.treble = 0; model.applyTone() }
                            Spacer()
                            Button("Apply tone") { model.applyTone() }.buttonStyle(.borderedProminent)
                        }
                        Text("Tone adjusts two spare pre-EQ filters. Selecting a sound mode restores the measured factory DSP values.").font(.caption).foregroundStyle(.secondary)
                    }.padding(8).disabled(model.busy || !model.nodes.contains(where: { $0.isEQ && $0.name.contains("Pre EQ") }))
                }
                GroupBox("USB connection") {
                    HStack {
                        Text(model.nodes.isEmpty ? "DSP not read" : "\(model.nodes.count) adjustable EQ and gain blocks")
                        Spacer()
                        Button("Read DSP") { model.discover() }.disabled(model.busy)
                    }.padding(8)
                }
            }.padding(14)
        }
    }

    var dspTab: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Button("Read DSP") { model.discover() }.disabled(model.busy)
                List(selection: $model.selected) {
                    ForEach(model.nodes) { node in
                        VStack(alignment: .leading) {
                            Text(node.name).font(.callout)
                            Text(String(format: "0x%02X · %@", node.id, node.isEQ ? "EQ" : "Gain")).font(.caption).foregroundStyle(.secondary)
                        }.tag(node.id)
                    }
                }
            }.frame(width: 225)
            if let index = selectedIndex {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(model.nodes[index].name).font(.title2.bold())
                        if model.nodes[index].isEQ { eqEditor(index) }
                        if model.nodes[index].isGain { gainEditor(index) }
                        HStack {
                            Button("Reload") { model.discover() }
                            Spacer()
                            Button("Apply & verify") { model.apply(model.nodes[index]) }.buttonStyle(.borderedProminent)
                        }.disabled(model.busy)
                    }.padding(12)
                }
            } else {
                ContentUnavailableView("No DSP block selected", systemImage: "waveform.path", description: Text("Connect the speaker by USB and choose Read DSP."))
            }
        }.padding(10)
    }

    func valueBinding(_ node: Int, _ field: Int, scale: Double = 1) -> Binding<Double> {
        Binding(get: { Double(model.nodes[node].values[field])/scale }, set: {
            let n = max(Double(Int16.min), min(Double(Int16.max), ($0*scale).rounded()))
            model.nodes[node].values[field] = Int16(n)
        })
    }

    func flagBinding(_ node: Int, _ field: Int) -> Binding<Bool> {
        Binding(get: { model.nodes[node].values[field] != 0 }, set: { model.nodes[node].values[field] = $0 ? 1 : 0 })
    }

    func eqEditor(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle("EQ enabled", isOn: flagBinding(index, 0))
            HStack {
                Text("Pre-gain")
                Slider(value: valueBinding(index, 1, scale: 256), in: -18...6, step: 0.5)
                Text(String(format: "%+.1f dB", Double(model.nodes[index].values[1])/256)).monospacedDigit()
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Text("On"); Text("Filter").frame(width: 110); Text("Hz"); Text("Q"); Text("dB")
                }.font(.caption.bold()).foregroundStyle(.secondary)
                ForEach(0..<10) { band in
                    let field = 3+band*5
                    GridRow {
                        Toggle("", isOn: flagBinding(index, field)).labelsHidden()
                        Picker("", selection: Binding(get: { model.nodes[index].values[field+1] }, set: { model.nodes[index].values[field+1] = $0 })) {
                            ForEach(Array(["Peak","Low shelf","High shelf","Low pass","High pass","Band pass","Notch"].enumerated()), id: \.offset) { item in
                                Text(item.element).tag(Int16(item.offset))
                            }
                        }.labelsHidden().frame(width: 110)
                        TextField("Hz", value: valueBinding(index, field+2), format: .number.precision(.fractionLength(0))).frame(width: 64)
                        TextField("Q", value: valueBinding(index, field+3, scale: 1024), format: .number.precision(.fractionLength(2))).frame(width: 60)
                        TextField("dB", value: valueBinding(index, field+4, scale: 256), format: .number.precision(.fractionLength(1))).frame(width: 60)
                    }
                }
            }
            Text("Changes are sent to the selected DSP block only.").font(.caption).foregroundStyle(.secondary)
        }.disabled(model.busy)
    }

    func gainEditor(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Toggle("Gain enabled", isOn: flagBinding(index, 0))
            Toggle("Mute", isOn: flagBinding(index, 1))
            HStack {
                Text("Gain")
                Slider(value: valueBinding(index, 2, scale: 4096), in: 0...1.5, step: 0.01)
                Text(String(format: "%.0f%%", Double(model.nodes[index].values[2]) / 40.96)).monospacedDigit()
            }
        }.disabled(model.busy)
    }

    var bluetoothTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading) {
                    Text("Bluetooth LE diagnostics").font(.title2.bold())
                    Text(ble.status).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Scan") { ble.scan() }
            }
            ForEach(ble.devices, id: \.identifier) { device in
                HStack { Text(device.name ?? "Unnamed device"); Spacer(); Button("Inspect services") { ble.inspect(device) } }
            }
            List(ble.services, id: \.self) { line in Text(line).font(.system(.body, design: .monospaced)).textSelection(.enabled) }
            Text("Bluetooth audio volume is available in Controls. Renaming the speaker, DSP over BLE, and switching hardware input modes require a confirmed device command.").foregroundStyle(.secondary)
        }.padding(16)
    }

}
