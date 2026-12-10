# Display Luminance

Display Luminance is a native macOS app for adjusting the hardware brightness of external monitors and the built-in MacBook display. Adjust each display individually or set the external monitors to one brightness level.

| Light mode | Dark mode |
| --- | --- |
| ![Display Luminance in Light mode with overlapping orange and blue monitors](docs/screenshots/display-luminance.png) | ![Display Luminance in Dark mode with overlapping orange and blue monitors](docs/screenshots/display-luminance-dark.png) |

## Releases

Find the Apple Silicon ZIP in the latest release’s **Assets** section. [Latest release](https://github.com/ernest-fine/DisplayLuminance/releases/latest) · [Release history](https://github.com/ernest-fine/DisplayLuminance/releases)

## Install

You'll need an Apple Silicon Mac running macOS 13 or later. External monitor brightness uses macOS brightness control where available or DDC/CI over a supported connection. [DDC/CI connection details](https://github.com/waydabber/m1ddc/tree/v1.3.3#readme)

1. Download the Apple Silicon ZIP from GitHub Releases.
2. Unzip it and move **Display Luminance** to **Applications**. Quit any open copy before replacing it.
3. Open the app. If your monitor supports DDC/CI but doesn’t appear, enable DDC/CI in the monitor’s settings and click **Refresh**.

The downloadable build is ad-hoc signed. You can also build the app in Xcode using the instructions below.

## Adjust brightness

- **Adjust one display.** Click **−10%** or **+10%** next to the monitor. The buttons select multiples of 10 from 0% to 100%. If the current level is between steps, the first click moves to the next step in the selected direction.
- **Adjust all external displays.** Click **Lower all** or **Raise all** in the **External displays** card to set those monitors to the level on the button. If brightness levels differ, **Lower all** steps below the dimmest monitor and **Raise all** steps above the brightest, within the 0–100% range. With monitors at 40% and 70%, the buttons set both to 30% or 80%.
- **See current brightness.** The **External displays** illustration follows the monitor arrangement in macOS. Each screen shows its own brightness and uses the same color as its individual monitor thumbnail. The MacBook panel appears by name under **Individual displays**.
- **Check brightness from the menu bar.** Matching displays share one percentage. Two different levels appear side by side, and larger groups with different levels show a range. Click the sun icon to see each display’s reading or reopen the brightness window.
- **Refresh or retry.** Press **⌘R** to rescan and read the current levels. If a write fails, **Retry** sends the same target to that monitor again.
- **Choose an appearance.** Open **View → Appearance** to choose **Light**, **Dark**, or **System**. The app remembers your choice.

## Keyboard brightness control

Turn on **Use keyboard brightness keys** beside the **Brightness** heading, then open **System Settings → Privacy & Security**. Allow **DisplayLuminance** under **Accessibility** or **Device Control and Data Access**, depending on your macOS version. Keep Display Luminance running in the background, with its window open or closed.

- With the MacBook screen active, place the pointer on it to adjust its brightness alone. Place the pointer on any external monitor to adjust all controllable external displays together. The keys move in 10% steps, and an indicator appears on the screen under the pointer.
- With only external displays active, changes from macOS brightness controls are copied to every controllable external display. If none of the displays has a macOS brightness control, the app's brightness keys adjust the whole group in 10% steps. Displays that do not respond to brightness commands show **Unavailable**.
- Holding a key repeats the adjustment. Pending changes are coalesced so slow monitor writes retain the latest requested level.
- Option, Control, Command, or Shift brightness shortcuts retain macOS behavior. If your function row sends F1/F2, hold Fn to send brightness keys instead.
- Reconnecting a display automatically refreshes the monitor list. On a mirrored desktop, the keys follow the display that provides the shared image. The app shows “Brightness unavailable” if it can’t identify a target with a readable brightness level.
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
