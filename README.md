# BoDial

macOS companion app for the [Engineer Bo Full Scroll Dial](https://www.engineerbo.com/) — a high-resolution USB/Bluetooth rotary encoder.

> **You probably don't need this app anymore.** Newer dial firmware ships with sensible default scroll speed, and Engineer Bo now provides an official configuration app for tuning the dial. BoDial was written when the stock behavior was unusably fast. Version 1.2.2 still works with the new firmware, but its acceleration curve was tuned for the original firmware and scrolls very slowly on newer firmware. BoDial is no longer actively developed.

BoDial takes exclusive ownership of the dial and delivers smooth per-pixel scroll events with velocity-based acceleration: slow turns stay pixel-precise (1 tick → 1 pixel), faster spins amplify automatically so long scrolls don't require winding forever. The OS's default interpretation of the dial as a standard mouse wheel makes it unusably sensitive (a light touch scrolls pages); BoDial replaces that with an adaptive curve tuned for the dial's resolution.

A linear mode (with an adjustable 1%–500% gain) is available for users who prefer predictable fixed scaling, and direction can be inverted per-device.

## Device button

In addition to the wheel, the dial has a button, a power switch, and a USB-C port. Firmware recognizes three gestures on the button:

- **Tap** — cycle through built-in sensitivity presets.
- **Hold 3 s** — toggle scroll direction.
- **Hold 5 s** — wipe stored Bluetooth bonds (recovery only; needed if pairing gets stuck).

These gestures are firmware-side; the host sees only an undifferentiated button-down/up event. BoDial cannot read or change the device's current sensitivity preset or direction setting, and BoDial's own scroll scaling is applied on top of whatever ticks the firmware reports.

## Install

Download the latest `.zip` from [Releases](https://github.com/ibullard/BoDial/releases), unzip, and drag `BoDial.app` to Applications.

On first launch:

1. macOS may warn about an unidentified developer — right-click the app, select **Open**.
2. BoDial will ask for **Input Monitoring** and **Accessibility**. Click **Open Settings** in its alert to jump to the right pane, grant the permission, and BoDial will auto-relaunch within about 30 seconds with the new grant in effect — no need to hunt the app down in Finder. Input Monitoring lets BoDial read the dial; Accessibility lets it post synthesized scroll events (macOS classes any synthetic input injection as an accessibility feature).
3. On the second pass, BoDial will ask for the remaining permission the same way. **Note:** if System Settings is still open on the Input Monitoring pane from step 2, macOS may foreground that window without navigating to Accessibility — this is a known quirk of `x-apple.systempreferences:` URLs when Settings is already running. Just click **Privacy & Security → Accessibility** in the Settings sidebar and grant BoDial there.

## Use

Click the dial icon in the menu bar. By default, scaling is automatic (velocity acceleration) and there's nothing to tune. The menu also exposes:

- **Scrolling mode** — *Velocity acceleration* (default) or *Linear*. Linear uses a fixed gain with no velocity tracking.
- **Linear gain** — 1%–500% slider, applied live as you drag. Only affects linear mode.
- **Invert direction** — per-device scroll-direction flip, independent of the system "Natural scrolling" setting.

Settings persist across launches. Other mice and trackpads are unaffected — BoDial only emits events for the dial itself.

## How it works

BoDial seizes the dial via `IOHIDManagerOpen(kIOHIDOptionsTypeSeizeDevice)`, which stops the OS HID driver from generating any scroll events for it. The app parses the dial's raw HID reports and maps each tick through a velocity-based acceleration curve: below ~40 ticks/sec output stays 1:1 (pixel-precise slow scrolling), above that the multiplier grows as `(velocity / threshold)^1.5` and caps at 12×. Velocity is measured as the tick count over a trailing 150 ms window, using each HID report's own timestamp, so reports that arrive bunched together (Bluetooth batching, encoder jitter, a busy main thread) can't spike the multiplier. Sub-pixel remainders are carried across reports so even heavily attenuated input eventually crosses pixel boundaries. Output is posted as pixel-unit `CGEvent`s at the session tap point with `isContinuous=1` and no scroll-phase lifecycle — giving apps smooth per-pixel scrolling without the gesture-capture behavior that locks scroll delivery to a single window mid-spin.

When BoDial exits — cleanly or via crash — the Mach ports are released and the OS driver resumes. The dial reverts to its too-sensitive default until BoDial is relaunched.

## HID interface

Identity: VID `0xFEED`, PID `0xBEEF`, "Engineer Bo / Full Scroll Dial". Same descriptor and report layout over USB and BLE; 125 Hz polling (`ReportInterval` = 8 ms). Firmware versions differ by transport (USB `bcdDevice` 0x0307, BLE 0x0100).

Reports declared by the device:

| ID | Type | Payload | Notes |
|----|------|---------|-------|
| 1 | Input | 3 bytes: buttons (5 bits + 3 pad), X (i8), Y (i8) | Standard mouse layout. Five button bits declared, only one physical. BoDial ignores this report — the button is consumed by firmware-side gestures. |
| 2 | Feature (R/W) | 1 byte: vert mult (2 b) + horiz mult (2 b) + 4 b pad | HID 1.11 *Resolution Multiplier* — host→device toggle for coarse vs. hi-res wheel reporting. BoDial does not touch it; the dial already emits 16-bit deltas. |
| 3 | Input | 4 bytes: wheel (i16-LE), AC Pan (i16-LE) | Scroll data on original firmware. BoDial parses it. |
| 4 | Input | 3 bytes: same as Report 1 | Newer firmware only: a second mouse collection. BoDial ignores it. |
| 5 | Input | 4 bytes: wheel (i16-LE), AC Pan (i16-LE) | Newer firmware only: scroll data in the second collection, with no resolution multiplier. The dial sends its scroll data here instead of Report 3. BoDial parses it the same way. |

The firmware exposes no vendor-specific page and no settings reports. The button's three gestures (sensitivity cycle, direction toggle, Bluetooth bond wipe) live entirely in firmware; the host has no way to query the dial's current sensitivity preset or direction setting. Adding host visibility into firmware state would require a vendor-specific report in a future firmware revision.

## Build

Requires macOS 13+ and Xcode Command Line Tools (`xcode-select --install`). Produces a universal binary (Apple Silicon + Intel).

```bash
git clone https://github.com/ibullard/BoDial.git
cd BoDial
make                # build/BoDial.app (signed with local identity)
make release        # build/BoDial-$(VERSION).zip (Developer ID signed, hardened runtime)
```

`make` signs the bundle with a local identity (default: `BoDial`). On a fresh clone, override with ad-hoc signing:

```bash
make CODESIGN_IDENTITY=-
```

Ad-hoc works fine for running locally, but the signature changes every rebuild — macOS treats each build as a new app and re-prompts for TCC grants. For stable grants across rebuilds, create a one-off self-signed cert named `BoDial` in Keychain Access (**Keychain Access → Certificate Assistant → Create a Certificate**, identity type = Code Signing, self-signed) and the default just works.

`make release` expects a Developer ID Application certificate in your keychain. Override the identity via `DEVID_IDENTITY="Developer ID Application: Your Name (TEAMID)"` if yours is different.

## Diagnostics

- `make dump_raw && build/dump_raw` — print raw HID reports from the dial. BoDial must not be running (seize conflict).
- `make watch_scrolls && build/watch_scrolls` — print every scroll event reaching apps (listen-only session tap). Grant the tool Accessibility in System Settings on first run.
- `log stream --predicate 'subsystem == "com.github.ibullard.bodial"'` — live app logs.
- `scroll-test.html` — open in any browser to visually verify scrolling with a pseudo-live dial indicator.

## Known limitations

- BoDial must be running for the dial to work usefully; if it crashes, the dial reverts to the OS default until relaunch. After a force-quit, the dial may need an unplug/replug for the OS driver to re-enumerate cleanly.
- The VID/PID (`0xFEED`/`0xBEEF`) are pre-production placeholders; they will change in the final hardware revision.

## Credits

- **Engineer Bo** — the Full Scroll Dial hardware.
- **[callan101/scrolldial](https://github.com/callan101/scrolldial)** — Callan's SmoothDial work was the inspiration for the continuous-pixel approach; `scroll-test.html` is sourced from that repo.
- **Claude** (Anthropic) — collaborative development: IOKit/CGEvent integration, architecture iteration, and this README.

Not affiliated with or endorsed by Engineer Bo.

## License

[MIT](LICENSE)
