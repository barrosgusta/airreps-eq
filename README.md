# AirReps EQ

AirReps EQ is a native macOS editor for custom earbud EQ. It uses Airoha’s
Bluetooth LE protocol to read, preview, and save EQ. See
[Compatibility](#compatibility) for test results by model and firmware.
It runs on Apple silicon with macOS 14 or later. On macOS 27 the app
uses the current SwiftUI sidebar and toolbar styling and Liquid Glass controls.

## Download

[Download AirReps EQ for macOS (ZIP)](https://github.com/barrosgusta/airreps-eq/releases/latest/download/AirReps-EQ-macOS-arm64.zip)
· [Release notes](https://github.com/barrosgusta/airreps-eq/releases/latest)

Requires an Apple silicon Mac with macOS 14 or later. Unzip the download
and move **AirReps EQ.app** to Applications.

The GitHub build uses ad hoc signing and has no Apple notarization. If macOS
blocks the first launch, see [Apple’s instructions for opening an app](https://support.apple.com/en-us/102445#openanyway).

## Compatibility

Read, Realtime, and Save were verified on one Jenny Pro 2 V5.2 TB pair with
firmware `76.1.11` as reported by macOS. Compatibility can vary by model and
firmware, even when two models share the same chipset. See
[Hardware validation](#hardware-validation) for what the tests covered.

| Model | Chipset | Read | Realtime | Save | Notes |
| --- | --- | --- | --- | --- | --- |
| Jenny Pro 2 V5.2 TB (`76.1.11`) | Airoha 1562AE | Verified | Verified | Verified | [Hardware validation](#hardware-validation) |
| Pro 2 V5.3 TB | Airoha 1571AM | Untested | Untested | Untested | |
| Pro 2 V5.3 HR | Not reported | Unconfirmed | Unconfirmed | Persisted after reconnecting | [Community-reported][compatibility-report] |
| Gen 4 V2 TB | Airoha 1563E | Untested | Untested | Untested | |
| Pro 3 V6 TB | Airoha 1563E | Unconfirmed | Unconfirmed | Unconfirmed | [Community-reported][compatibility-report] · Connection problem |
| Pro 3 V7 TB (`V310.1.865.10`) | [Airoha 1571AM](https://jenny.airreps.info/product/pro-3-v7-tb/) | Unconfirmed | Unconfirmed | Persisted after reconnecting | [Community-reported][compatibility-report] |
| Max V3 TB | Airoha 1562AE | Untested | Untested | Untested · skip for now | |

[compatibility-report]: https://www.reddit.com/r/AirReps/comments/1y801tl/comment/19tg7o254hpvo/

The current Save command requires a second-earbud relay, so skip that test
on the Max V3 TB. The [Jenny Pro 2 V4.2](https://jenny.airreps.info/product/pro-2-v4-2/)
uses Bluetrum 8922 and would require a separate protocol implementation.
Chipset listings come from [Jenny’s store](https://jenny.airreps.info/) and the
[Pro 2 V5.2 TB product page](https://jenny.airreps.info/product/v5-2tb/).

Have another model or firmware version? Start with the
[compatibility test steps](CONTRIBUTING.md#test-device-compatibility), then
[report a result](https://github.com/barrosgusta/airreps-eq/issues/new?template=compatibility.md).
Read-only results and failures are welcome.

## Screenshots

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/airreps-eq-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/airreps-eq-light.png">
  <img alt="AirReps EQ showing the custom preset sidebar, frequency response, band controls, and Realtime and Save buttons" src="docs/screenshots/airreps-eq-dark.png">
</picture>

[Dark mode](docs/screenshots/airreps-eq-dark.png) · [Light mode](docs/screenshots/airreps-eq-light.png)

## Use

1. Wake both earbuds and connect them in macOS Bluetooth settings. The name
   there may differ from `cc ultra`, the name AirReps EQ can show.
2. Open AirReps EQ, click **Connect Earbuds**, and select your pair. Allow
   Bluetooth access if macOS asks. The app reads the currently active custom
   preset when it connects.
3. Choose **Custom 101–104** in the sidebar. Use **Load Saved EQ** to replace
   the draft or **Activate Saved EQ** to switch the earbuds to that saved curve.
   The graph compares the draft and saved response at 48 kHz and shows their shape
   before any DSP headroom adjustment. Click a point or its band number to
   select it. Import and export JSON presets from the File menu.
4. While playing music, use **Realtime** to audition the draft. Use **Update
   Realtime** to send further edits, or **End Realtime** to restore the active
   preset.
5. **Save to Custom …** overwrites and activates the selected slot. Keep both
   earbuds awake until the app confirms the save. The Equalizer menu also
   provides the read, Realtime, and Save commands.

Save requires a slot already initialized in the earbuds' EQ table. If the app
reports a missing slot, save to that slot once in Flycc.

## Build

With Xcode 27.2 or later, open [AirRepsEQ.xcodeproj](AirRepsEQ.xcodeproj),
select the **AirRepsEQ** scheme and **My Mac**, then press **⌘R**.
The project uses Swift 6 and ad hoc signing for local builds.

To build from Terminal, run `./build.sh`. It builds the same Xcode target
as a Release app at `.build/AirReps EQ.app`. Pass a build directory as an
optional argument.

To read a slot as JSON from the terminal, pass its number after the device
name. The default is Custom 101.

```sh
".build/AirReps EQ.app/Contents/MacOS/AirRepsEQ" --read "cc ultra" 104
```

## Hardware validation

Tests used a Jenny Pro 2 V5.2 TB pair (shown as `cc ultra` in AirReps EQ)
with the latest firmware available to that pair at the time of testing in
November 2026. macOS reported firmware version `76.1.11`.

The earbuds accepted EQ commands over the Airoha BLE GATT service
`5052494D-2DAB-0341-6972-6F6861424C45`. Bluetooth Classic RFCOMM probes on the
Mac returned no RACE reply on the two tested channels.

On Custom 101 through 104, the earbuds acknowledged Realtime and the primary
earbud's saved data stayed byte-for-byte identical. During Save, both earbuds
acknowledged the writes. The primary earbud's band parameters, metadata, DSP
coefficients, and active slot matched after reconnecting the BLE control
session. The original values were restored after each test. Acoustic output
and independent readback from the second earbud were outside these checks.

AirReps EQ computes peaking biquads for 44.1 kHz and 48 kHz in Swift, with
attenuation for stacked boosts. Its wire format was checked against the
Android Flycc capture for flat and single-band curves. The app generates its
coefficients locally and has no Flycc runtime dependency.

[W3C Audio EQ Cookbook](https://www.w3.org/TR/audio-eq-cookbook/) ·
[ERNW Airoha RACE Toolkit](https://github.com/auracast-research/race-toolkit) ·
[DevicePEQ Airoha handler](https://github.com/jeromeof/devicePEQ/blob/0617f382e76629792a5933e6933e4b396a756a93/devicePEQ/airohaBleHandler.js)


## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for build instructions, issue reports,
and pull requests. AirReps EQ is released under the [MIT License](LICENSE).
