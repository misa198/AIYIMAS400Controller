import SwiftUI

struct TrayPanelView: View {
    @ObservedObject var model: SpeakerController

    private var isMuted: Bool { model.volumeGain?.values[1] == 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("AIYIMA S400")
                    .font(.headline)
                Spacer()
                if model.busy {
                    ProgressView()
                        .controlSize(.small)
                }
                Button {
                    model.discover()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(model.busy)
                .help("Refresh")
                .accessibilityLabel("Refresh")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Speaker volume")
                    .font(.callout)

                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill")
                        .foregroundStyle(.secondary)
                    Slider(value: $model.volume, in: 0...1, onEditingChanged: { editing in
                        if !editing { model.setSpeakerVolume() }
                    })
                    .accessibilityLabel("Speaker volume")
                    Text(model.volumeGain == nil ? "—" : "\(Int((model.volume * 100).rounded()))%")
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                    Button {
                        model.toggleSpeakerMute()
                    } label: {
                        Text(isMuted ? "Unmute" : "Mute")
                            .frame(width: 52)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(isMuted ? "Unmute speaker" : "Mute speaker")
                    .accessibilityLabel(isMuted ? "Unmute speaker" : "Mute speaker")
                }
                .disabled(!model.canAdjustVolume)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Sound mode")
                    .font(.callout)
                HStack(spacing: 8) {
                    ForEach(SpeakerPreset.allCases, id: \.self) { mode in
                        Button {
                            model.applyFactoryPreset(mode)
                        } label: {
                            Text(mode.title)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(model.activePreset == mode ? .accentColor : .gray)
                        .accessibilityAddTraits(model.activePreset == mode ? .isSelected : [])
                    }
                }
                .disabled(model.busy || !model.usbConnected || model.nodes.isEmpty)
                Text(model.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
