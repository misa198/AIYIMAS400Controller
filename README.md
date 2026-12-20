# AIYIMA S400 Controller

An unofficial native macOS app for controlling the AIYIMA S400 speaker. It communicates with the speaker's digital signal processor (DSP) over USB using the reverse-engineered MVSilicon ACP protocol.

## Features

- Adjust speaker volume and mute the active playback input directly through the DSP.
- Select the original **Music**, **Movie**, and **Dialog** sound modes.
- Adjust bass and treble from −6 dB to +6 dB.
- Edit individual DSP EQ and gain blocks, including filter type, frequency, Q, gain, and mute.
- Read the current settings and verify DSP changes after applying them.
- Detect USB connection changes, reload DSP settings after reconnecting, and refresh the current settings manually.
- Inspect Bluetooth LE devices and their exposed services.
- Use an optional menu bar panel for quick volume, mute, and sound mode controls.

## Requirements

- An AIYIMA S400 speaker.
- macOS 26.1 or later, on Apple Silicon or Intel.
- A USB data cable for speaker volume, mute, sound modes, tone, and DSP control.

The app recognizes the S400 USB device by vendor ID `8888` and product ID `1717`. Bluetooth playback can be used while the USB control connection is available. The Bluetooth tab also provides BLE discovery and service inspection.

## Installation

Download the appropriate DMG from [GitHub Releases](https://github.com/misa198/AIYIMAS400Controller/releases).

| Mac | Release asset |
| --- | --- |
| Apple Silicon | `AIYIMA-S400-Controller-<version>-arm64.dmg` |
| Intel | `AIYIMA-S400-Controller-<version>-x86_64.dmg` |

Open the DMG, drag **AIYIMA S400 Controller** into Applications, and launch it. Release builds use ad-hoc code signing without notarization, so macOS may require approval on first launch.

## Usage

1. Connect the S400 to your Mac using USB.
2. Open the app and wait for the DSP settings to load, or click **Refresh**.
3. Use the **Controls** tab to adjust speaker volume, mute, sound mode, bass, and treble.
4. Open **DSP / EQ** to edit a specific EQ or gain block and click **Apply & verify**.

Click **Refresh** after changing settings using the speaker's physical controls or remote to read the latest DSP values.

### Menu bar controls

Open **Settings** and enable **Show menu bar icon**. Clicking the speaker icon opens a compact panel with volume, mute, and the three sound modes. The panel shares its state with the main window.

When the main window is closed, the app continues running in the menu bar and hides its Dock icon. Right-click the menu bar icon and choose **Open window** to reopen the full controller, or choose **Quit** to exit.

### Sound modes and EQ

The Music, Movie, and Dialog presets are based on DSP values captured directly from the speaker in each of its factory sound modes. The app compares the readable DSP blocks against these captures to identify the current sound mode.

Applying a preset restores its ten mode-specific DSP blocks and verifies their values by reading them back from the speaker. Custom EQ and tone adjustments may change the current preset match.

## ACP protocol reference

The following specification describes the MVSilicon ACP commands implemented in [ACP.swift](AIYIMAS400Controller/ACP.swift) and observed on the AIYIMA S400. The catalog below comes from the [captured factory presets](AIYIMAS400Controller/Presets).

### USB transport

| Field | Value |
| --- | --- |
| USB vendor ID | `0x8888` |
| USB product ID | `0x1717` |
| USB interface | `3` (vendor HID) |
| Report size | 256 bytes |
| Control transfer timeout | 1000 ms |

The app claims interface 3 through libusb and exchanges ACP packets using USB HID class control transfers on endpoint zero.

| Direction | `bmRequestType` | `bRequest` | `wValue` | `wIndex` | `wLength` |
| --- | --- | --- | --- | --- | --- |
| Host → speaker (SET_REPORT) | `0x21` | `0x09` | `0x0200` | `0x0003` | `256` |
| Speaker → host (GET_REPORT) | `0xA1` | `0x01` | `0x0100` | `0x0003` | `256` |

### Packet format

```text
A5 5A <control> <length> <payload ...> 16 [00 padding ...]
```

| Offset | Size | Description |
| --- | --- | --- |
| `0` | 2 bytes | Header `A5 5A` |
| `2` | 1 byte | Control ID or DSP block address |
| `3` | 1 byte | Payload length `N` (`0...251`) |
| `4` | `N` bytes | Command or response payload |
| `4 + N` | 1 byte | Terminator `16` |
| `5 + N` | Remaining bytes | Zero padding to 256 bytes for outgoing reports |

All packet examples below are hexadecimal and omit the zero padding. The response parser also accepts a leading `00` report-ID byte before `A5 5A`. DSP parameters use signed 16-bit little-endian values.

For a query, the app sends the request, waits 15 ms, and reads the response. It checks the header, control ID, payload length, terminator, and expected selector where applicable, with up to five query attempts.

### Commands and queries

| Operation | Control | Request payload | Response payload |
| --- | --- | --- | --- |
| Query firmware/version information | `0x00` | Empty | Device-specific version bytes |
| Query DSP catalog | `0x80` | `00` | `00 <count> <type0 LE16> … <typeN-1 LE16>` |
| Query DSP block name (1-based index) | `0x80` | `<index>` | `<index> <UTF-8 name>` (optionally NUL-terminated) |
| Read DSP block | `0x81...0xFA` | Empty | `FF <parameters as LE16 values>` |
| Write one DSP parameter | Block address | `<parameter index> <value LE16>` | Verify with a subsequent block read |
| Write complete preset block | Block address | `FF <complete captured block parameters>` | Verify with a subsequent block read |

For a zero-based catalog index `i`, the block address is `0x81 + i` and its name selector is `i + 1`. The app validates the catalog count (`1...122`) and the declared DSP types before writing.

Examples captured on the S400:

```text
# Query version information (observed payload, encoding is unconfirmed)
TX: A5 5A 00 00 16
RX: A5 5A 00 07 30 00 04 06 02 22 01 16

# Query catalog (26 entries, 54-byte response payload)
TX: A5 5A 80 01 00 16
RX: A5 5A 80 36 00 1A 0F 00 0F 00 0F 00 0F 00 0F 00 0F 00 0F 00 05 00 0B 00 29 00 2A 00 0D 00 17 00 0C 00 19 00 1C 00 04 00 25 00 04 00 10 00 2A 00 14 00 0D 00 17 00 25 00 04 00 16

# Query block name at catalog selector 3 (address 0x83)
TX: A5 5A 80 01 03 16
RX: A5 5A 80 12 03 31 3A 55 53 42 20 44 65 76 69 63 65 20 47 61 69 6E 16
#                           1  :  U  S  B     D  e  v  i  c  e     G  a  i  n

# Read USB Device Gain (enabled, unmuted, unity gain)
TX: A5 5A 83 00 16
RX: A5 5A 83 07 FF 01 00 00 00 00 10 16
```

### S400 DSP catalog

The S400 reports 26 blocks. The payload size includes the leading `FF` byte returned by a block read. Gain and EQ blocks have individual parameter editors in the app. The Preset labels identify the ten blocks written by the sound mode commands.

| Address | Type (decimal) | Block name | Payload bytes | App control |
| --- | ---: | --- | ---: | --- |
| `0x81` | 15 | `1:BT Play Gain` | 7 | Gain |
| `0x82` | 15 | `1:USB Play Gain` | 7 | Gain |
| `0x83` | 15 | `1:USB Device Gain` | 7 | Gain |
| `0x84` | 15 | `1:SD Play Gain` | 7 | Gain |
| `0x85` | 15 | `1:I2S Gain` | 7 | Gain |
| `0x86` | 15 | `1:OPTICAL Gain` | 7 | Gain |
| `0x87` | 15 | `1:COAXIAL Gain` | 7 | Gain |
| `0x88` | 5 | `2:Music Noise Suppressor` | 11 | — |
| `0x89` | 11 | `2:Music Silence Detector` | 5 | — |
| `0x8A` | 41 | `2:Music Compander` | 15 | — |
| `0x8B` | 42 | `2:Music Low Level Compressor` | 11 | Preset |
| `0x8C` | 13 | `2:Music VB` | 9 | Preset |
| `0x8D` | 23 | `2:Music VB Classic` | 7 | Preset |
| `0x8E` | 12 | `2:Music 3D` | 5 | Preset |
| `0x8F` | 25 | `2:Music Exciter` | 9 | Preset |
| `0x90` | 28 | `2:Music Stereo Widener` | 5 | — |
| `0x91` | 4 | `2:Music Pre EQ` | 107 | EQ / Tone / Preset |
| `0x92` | 37 | `2:Music EQ_DRC` | 159 | Preset |
| `0x93` | 4 | `2:Music EQ` | 107 | EQ / Preset |
| `0x94` | 16 | `2:Music VOCAL_CUT` | 5 | — |
| `0x95` | 42 | `3:Music DACX Low Level Compressor` | 11 | — |
| `0x96` | 20 | `3:Music DACX Phase Control` | No response observed | — |
| `0x97` | 13 | `3:Music DACX VB` | 9 | — |
| `0x98` | 23 | `3:Music DACX VB Classic` | 7 | — |
| `0x99` | 37 | `3:Music DACX EQ_DRC` | 159 | Preset |
| `0x9A` | 4 | `3:Music DACX EQ` | 107 | EQ / Preset |

### Volume and mute (type 15)

Each gain block contains three 16-bit parameters after the `FF` selector:

| Index | Parameter | Encoding |
| ---: | --- | --- |
| `0` | Enable/input active | `0` or `1` |
| `1` | Mute | `0` = unmuted, `1` = muted |
| `2` | Linear gain | `4096` = unity (100%), `2048` = 50%, `0` = silence |

The speaker volume control discovers the single enabled playback gain (`1:` blocks) and writes its gain or mute field. The slider maps 0–100% to integer values `0...4096`. The advanced DSP gain editor also exposes gain up to 150%.

```text
# Set USB Device Gain (0x83) to 50%, raw gain 2048 = 0x0800
TX: A5 5A 83 03 02 00 08 16
# Read the block back to verify
TX: A5 5A 83 00 16
RX: A5 5A 83 07 FF 01 00 00 00 00 08 16

# Mute / unmute the same input
TX: A5 5A 83 03 01 01 00 16
TX: A5 5A 83 03 01 00 00 16
```

Use the currently enabled block address when the playback source changes. For Bluetooth playback with USB control connected, the active block is `0x81` (`BT Play Gain`). The app confirms the active block again before writing. Speaker volume and mute are independent of the macOS output volume. Synchronization with the hardware master-volume knob and remote remains unverified.

### EQ parameters (type 4)

An EQ block reports 53 signed 16-bit parameters (`107` payload bytes including `FF`). Parameters `0...2` are the block header, followed by ten bands of five parameters each.

| Index | Parameter | Encoding |
| ---: | --- | --- |
| `0` | EQ enable | `0` or `1` |
| `1` | Pre-gain | dB × 256 |
| `2` | Reserved/unknown | Preserved by the parameter editor |

For a zero-based band `b` (`0...9`), its first parameter index is `i = 3 + 5 × b`.

| Index | Parameter | Encoding / validated range for enabled bands |
| --- | --- | --- |
| `i` | Band enable | `0` or `1` |
| `i + 1` | Filter type | `0...6` |
| `i + 2` | Frequency | Hz, `20...20000` |
| `i + 3` | Q | Q × 1024, raw `51...20000` |
| `i + 4` | Gain | dB × 256, raw `-4608...4608` (−18 to +18 dB) |

Filter types used by the EQ editor:

| ID | Filter |
| ---: | --- |
| `0` | Peak |
| `1` | Low shelf |
| `2` | High shelf |
| `3` | Low pass |
| `4` | High pass |
| `5` | Notch |
| `6` | Band pass |

Example setting the first band gain of Pre EQ (`0x91`, parameter `7`) to +1 dB (`256`, little-endian `00 01`):

```text
TX: A5 5A 91 03 07 00 01 16
TX: A5 5A 91 00 16
```

The app sends only changed parameters, configures each band's filter parameters before its enable flag, and verifies the resulting block by reading it back. Bass and treble use band 8 (low shelf at 120 Hz) and band 10 (high shelf at 9000 Hz) of Pre EQ `0x91` with Q encoded as `717`. Both use the UI range −6 to +6 dB.

### Applying sound modes

The preset JSON files store the complete `FF`-prefixed response payload as `raw` hex for each captured block. The app applies the ten blocks marked Preset in the catalog, using the corresponding Music, Movie or Dialog capture:

```text
TX: A5 5A <address> <payload length> FF <captured parameters ...> 16
```

The app checks each block's type, name, and payload length against the live catalog, captures the original values, writes only differing blocks, and checks them again. On failure, it attempts to restore the original values. Individual parameter writes likewise use readback and attempt rollback on failure. Sound mode identification is based on matching the ten DSP blocks against the captured values. The preset writes leave the input gain blocks outside their address set.

### Bluetooth and command-line diagnostics

Bluetooth LE inspection enumerates advertised devices, GATT services, and characteristic properties. Direct DSP commands currently require USB. The tested Bluetooth-only connection exposed A2DP/AVRCP audio services and yielded no named S400 BLE control advertisement during scanning.

The application executable exposes the following diagnostic options (use the actual installed app path):

```sh
app="/Applications/AIYIMA S400 Controller.app/Contents/MacOS/AIYIMA S400 Controller"
"$app" --probe
"$app" --verify-write
"$app" --verify-presets
"$app" --firmware-check /path/to/firmware.MVAX
```

| Option | Operation |
| --- | --- |
| `--probe` | Read the DSP EQ/gain catalog and current parameters, then print the detected macOS audio output's volume and mute values. |
| `--verify-write` | Test a parameter write on an inactive first Pre EQ band (`0x91`), verify the readback, and restore the original block. |
| `--verify-presets` | Starting from a recognized factory DSP preset, apply and verify the other factory presets and restore the starting preset. |
| `--firmware-check <file>` | Validate an MVAX firmware file's format, CRC, and audio prompt table locally. |

The first three diagnostics require a USB data connection. Run them while the GUI is idle or closed so they can claim the DSP interface. `--verify-write` and `--verify-presets` temporarily modify the DSP during verification.

## Build from source

The app uses Swift, SwiftUI, AppKit, CoreAudio, CoreBluetooth, and libusb.

### Xcode

Install Xcode 27.2 or later and libusb via Homebrew.

```sh
brew install libusb
git clone https://github.com/misa198/AIYIMAS400Controller.git
cd AIYIMAS400Controller
open "AIYIMAS400Controller.xcodeproj"
```

Select the **AIYIMA S400 Controller** scheme, configure your signing team if needed, and run the application.

### Build a distributable DMG

The packaging script downloads and verifies a pinned libusb source release, builds it as a static library for the requested architecture, and packages the signed app into a DMG.

```sh
bash scripts/build-macos.sh arm64 ./build
bash scripts/build-macos.sh x86_64 ./build
```

The DMGs are generated in `./build`. Each includes the application, an Applications folder shortcut, and the libusb source and license.

## GitHub Actions

- [macOS Build](.github/workflows/macos-build.yml) builds Apple Silicon and Intel DMGs for pushes and pull requests to `master`, with downloadable workflow artifacts.
- [macOS Release](.github/workflows/macos-release.yml) bumps the Xcode project version and build number, creates a Git tag, and builds both architectures for a draft GitHub Release.

To prepare a release from GitHub, open **Actions → macOS Release → Run workflow**, select `master`, and enter the version (for example, `1.0.0`). The workflow commits the version change, creates the corresponding `v1.0.0` tag, and builds the tagged commit.

An existing version tag can also be pushed or selected when manually running the workflow.

```sh
git tag v1.0.0
git push origin v1.0.0
```

After the release workflow completes, review the assets and publish the draft from GitHub Releases.

## Contributing

Bug reports and contributions are welcome. When reporting a speaker control issue, include your macOS version, Mac architecture, speaker input mode, and whether the USB connection was available.
