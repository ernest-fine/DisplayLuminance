# Display Luminance

Display Luminance is a native macOS app for adjusting the hardware brightness of external monitors. Set every connected monitor to one brightness level or adjust them individually.

| Light mode | Dark mode |
| --- | --- |
| ![Display Luminance in Light mode with overlapping orange and blue monitors](docs/screenshots/display-luminance.png) | ![Display Luminance in Dark mode with overlapping orange and blue monitors](docs/screenshots/display-luminance-dark.png) |

## Releases

Find the Apple Silicon ZIP in the latest release’s **Assets** section. [Latest release](https://github.com/ernest-fine/DisplayLuminance/releases/latest) · [Release history](https://github.com/ernest-fine/DisplayLuminance/releases)

## Install

You’ll need an Apple Silicon Mac running macOS 13 or later and an external monitor that supports DDC/CI over USB-C with DisplayPort Alt Mode or a supported HDMI port. [Connection details](https://github.com/waydabber/m1ddc/tree/v1.3.3#readme)

1. Download the Apple Silicon ZIP from GitHub Releases.
2. Unzip it and move **Display Luminance** to **Applications**. Quit any open copy before replacing it.
3. Open the app. If your monitor supports DDC/CI but doesn’t appear, enable DDC/CI in the monitor’s settings and click **Refresh**.

The downloadable build is ad-hoc signed. You can also build the app in Xcode using the instructions below.

## Adjust brightness

- **Adjust one display.** Click **−10%** or **+10%** next to the monitor. The buttons select multiples of 10 from 0% to 100%. If the current level is between steps, the first click moves to the next step in the selected direction.
- **Adjust all displays.** Click **Lower all** or **Raise all** to set every monitor to the level shown on the button. If brightness levels differ, **Lower all** steps below the dimmest monitor and **Raise all** steps above the brightest, within the 0–100% range. With monitors at 40% and 70%, the buttons set both to 30% or 80%.
- **See current brightness.** The **All displays** illustration follows the monitor arrangement in macOS. Each screen shows its own brightness and uses the same color as its individual monitor thumbnail.
- **Refresh or retry.** Press **⌘R** to rescan and read the current levels. If a write fails, **Retry** sends the same target to that monitor again.
- **Choose an appearance.** Open **View → Appearance** to choose **Light**, **Dark**, or **System**. The app remembers your choice.

## Keyboard brightness control

Turn on **Use brightness keys for the display under the pointer**, then allow **DisplayLuminance** in **System Settings → Privacy & Security → Accessibility**. Keep the app running; it can be in the background or have its window closed.

- Over an external monitor, the brightness keys change that monitor's hardware brightness through DDC/CI in 10% steps. A small indicator appears on that screen, and the app's readout updates after the write succeeds.
- Over the MacBook screen, macOS handles the keys normally. External monitors stay at their existing levels.
- Holding a key repeats the adjustment. Pending changes are coalesced so slow monitor writes retain the latest requested level.
- Option, Control, Command, or Shift brightness shortcuts retain macOS behavior. If your function row sends F1/F2, hold Fn to send brightness keys instead.
- Reconnecting a display automatically refreshes the monitor list. An unreadable or unsupported external display shows “Brightness unavailable” instead of changing the MacBook backlight. Mirrored displays cannot be selected independently by pointer position and retain macOS behavior.
- Turn the toggle off to restore macOS handling everywhere. The app remembers your choice.

Apple’s Control Center and System Settings sliders remain available for displays macOS supports natively. Use Display Luminance or the keyboard for DDC/CI monitors managed by this app.

Run the automated routing and held-key checks with `bash Scripts/test-brightness-keys.sh`.

## Build from source

Open `DisplayLuminance.xcodeproj` in Xcode, select the **DisplayLuminance** scheme, and press **⌘R**. You can also build and run from the project directory in Terminal.

```bash
xcodebuild -project DisplayLuminance.xcodeproj -scheme DisplayLuminance -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/DisplayLuminance.app
```

## Third-party software

The Xcode build compiles m1ddc v1.3.3 from `Vendor/m1ddc/` and bundles the executable and its MIT license inside the app. [m1ddc license](Vendor/m1ddc/LICENSE)
