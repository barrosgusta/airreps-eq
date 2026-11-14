# Contributing to AirReps EQ

Use GitHub Issues for bug reports, compatibility results, and feature requests.
For a Bluetooth issue, include the earbud model, firmware if available, macOS
version, and the steps you took. Describe what you expected and what happened.
Share only the relevant diagnostic lines and redact device addresses,
serial numbers, and personal information.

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

For Bluetooth changes, say which model and firmware you tested and which
operations you verified. Start by reading a slot. If you test Save, use a
spare custom slot and check that the result reads back after reconnecting.

## Send a pull request

1. Create a branch from `main` and keep the change focused.
2. Use [Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/),
   for example `fix(bluetooth): handle interrupted slot reads` or
   `docs: clarify supported earbuds`.
3. Describe the change and how you verified it in the pull request. Link any
   related issue.

Contributions are distributed under the project's [MIT License](LICENSE).
