<p align="center"><strong>Aspectary</strong></p>

<p align="center">Correct a stretched projector picture from your MacBook.</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/Aspectary_Dark.png">
    <img src="docs/assets/Aspectary.png" width="96" height="96" alt="Aspectary app icon">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/Kian-hdr/Aspectary/releases/download/v0.2.37/Aspectary-0.2.37-arm64.dmg"><img src="docs/assets/downloads/Download_macOS_Single.svg" width="240" height="48" alt="Download for macOS"></a>
</p>

<p align="center">
  <a href="https://github.com/Kian-hdr/Aspectary/releases/download/v0.2.37/Aspectary-0.2.37-arm64.dmg">DMG · Apple silicon · macOS 15 or later · 0.2.37</a>
</p>

<p align="center">
  <a href="#install-with-homebrew">Homebrew</a> ·
  <a href="https://github.com/Kian-hdr/Aspectary/releases/tag/v0.2.37">Release notes</a>
</p>

If a projector makes circles look oval or faces look too wide, Aspectary lets you adjust horizontal and vertical scale independently from your Mac. Use the menu bar for a quick correction, or photograph a calibration pattern to estimate the distortion. Aspectary works offline and saves named presets for the screens you use.

## Quick start

1. Connect the projector and show a familiar image or open Aspectary’s **Calibrate** tab. Choose the output display if multiple displays are available. For a mirrored setup, choose the source display presented by macOS.
2. Open the **Aspectary** menu bar card. If the projector stretches the image horizontally, move **Horizontal** below 100%. Leave **Vertical** at 100% unless it also needs adjustment.
3. Turn on **Screen Squeeze**. For system-wide correction with mapped mouse clicks, allow Accessibility access for Aspectary when macOS asks. Turn the switch off to restore the original display.
4. Choose **Preset → Save Current as Preset…** to reuse the correction. To measure from a photo, choose **Show Calibration Image**, photograph the full pattern straight on, then double-click the pattern or press Escape to import the photo. Preview the result and choose **Sync Calibration** when ready.

Press **Control + Option + Command + 0** to temporarily restore normal interaction while correction is active. For a file you can open in Aspectary, the **Playback** tab also provides separate zoom and crop controls plus a built-in test pattern.

## Screenshots

### Calibrate a display

![Aspectary’s Calibrate tab with a button to show the calibration image](docs/screenshots/calibrate.png)

### Adjust squeeze from the menu bar

![Aspectary menu bar card with a preset picker, independent horizontal and vertical sliders, and Sync Calibration](docs/screenshots/menu-bar.png)

### Check framing with a test pattern

![Aspectary Playback tab displaying its built-in calibration test pattern and framing controls](docs/screenshots/playback.png)

## Install with Homebrew

```sh
brew install --cask kian-hdr/apps/aspectary
```

If Homebrew asks you to trust the cask, run `brew trust --cask kian-hdr/apps/aspectary`, then retry. See [Homebrew’s tap trust guide](https://docs.brew.sh/Tap-Trust).

For a manual install, download the DMG, open it, and drag **Aspectary** into **Applications**.

## Compatibility and privacy

- The download targets Apple silicon. System-wide squeeze uses macOS compositor behavior that can vary with macOS versions and display configurations.
- Mirroring, AirPlay and protected playback depend on macOS and the playback app. Support varies by setup. Keep the original player for service downloads. Aspectary does not extract or decode those downloads.
- Calibration photos and presets are processed locally. The app does not require an account or upload photos.
- Automatic full-signal adjustment through compatible Extron hardware is optional. Manual squeeze and local playback work without a scaler.

## Build from source

Use Xcode with the macOS SDK and Swift 6 or later.

```sh
swift test
./script/build_and_run.sh --build-only
open dist/Aspectary.app
```

The **Settings → About** section shows the installed version and license. Report reproducible issues on [GitHub Issues](https://github.com/Kian-hdr/Aspectary/issues).

## License

Created by **Kian Konrad**. [MIT License](LICENSE).
