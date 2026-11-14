# Contributing to AirReps EQ

Use GitHub Issues for bug reports, compatibility results, and feature requests.
For a Bluetooth issue, include the earbud model, firmware if available, macOS
version, and the steps you took. Describe what you expected and what happened.
Share only the relevant diagnostic lines and redact device addresses,
serial numbers, and personal information.

## Test device compatibility

Use the [latest release](https://github.com/barrosgusta/airreps-eq/releases/latest)
and note your exact model, seller, firmware version, macOS version, and app
version. [Open a compatibility report](https://github.com/barrosgusta/airreps-eq/issues/new?template=compatibility.md)
with the outcome of each step you try.

1. **Read.** Connect the earbuds and choose a custom slot. Use **Equalizer →
   Read Selected Slot** and check that the stored bands are displayed. Compare
   them with Flycc if available. If the app discovers the earbuds but cannot
   read a slot, report where it stopped.
2. **Realtime.** After a successful read, load the saved EQ and lower one
   band a few dB. While music plays, select **Realtime**, then **End Realtime**
   to return to the active preset. Report whether the app accepted the change
   and whether you heard a difference.
3. **Save.** After Read and Realtime work, use a spare, initialized custom
   slot. Load its saved EQ and back it up with **File → Export Preset…** before
   editing. Save the edit, disconnect and reconnect in AirReps EQ, then read
   the same slot again to check that the new values persisted. Restore the
   backup with **File → Open Preset…** and save it to the same slot. Skip this
   step on Max V3 TB because Save requires a second-earbud relay.

Stop at the first error and include the message shown in the app. You can
copy relevant lines from **Bluetooth Diagnostics** in the toolbar’s More
Actions menu (**…**).

## Build and verify

Use an Apple silicon Mac with Xcode 27.2 or later. Open
[AirRepsEQ.xcodeproj](AirRepsEQ.xcodeproj) and run the **AirRepsEQ** scheme,
or build the same app from Terminal.

```sh
./build.sh
open ".build/AirReps EQ.app"
```

For UI changes, check light and dark mode and a compact window. Include
screenshots in the pull request when they show the change.

For Bluetooth changes, follow the [compatibility test steps](#test-device-compatibility)
and include the model, firmware, and operations you verified in your pull request.

## Send a pull request

1. Create a branch from `main` and keep the change focused.
2. Use [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/),
   for example `fix(bluetooth): handle interrupted slot reads` or
   `docs: clarify supported earbuds`.
3. Describe the change and how you verified it in the pull request. Link any
   related issue.

Contributions are distributed under the project's [MIT License](LICENSE).
