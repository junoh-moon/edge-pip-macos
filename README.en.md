# Edge PiP for macOS

[한국어](README.md)

Use built-in Picture-in-Picture (PiP) in Microsoft Edge, Google Chrome, Chromium, or Brave to keep watching across desktops and full-screen apps. The Mac app displays the video the browser is already playing.

## How it works

- For ordinary videos, the Mac app shows one floating PiP window across Spaces. The browser’s PiP window supplies the video frames from offscreen and resizes with the floating window.
- Click the video area to pause or resume playback.
- Hover over the video to resize it, close PiP, or return to the original tab. The browser extension connects the controls to the video. You can play or pause, seek, adjust the volume, and skip to the previous or next video when the site supports it.
- Drag the PiP window partly past a screen edge to leave it there. If a Space change strands the window, it returns to your last placement.
- Over a full-screen app, drag PiP to the top-right corner to tile it flush with the display edges in the top-right quarter.
- For protected playback on services such as TVING, the Mac app pauses capture and leaves the browser’s native PiP visible. The app resumes capture for ordinary videos once protected playback ends. Video and audio are never saved to disk.

## Download and install

The DMG supports Apple silicon and Intel Macs running macOS 15 or later. [Download from GitHub Releases](https://github.com/junoh-moon/edge-pip-macos/releases/latest)

1. Open **Edge PiP** in the DMG and click **Install**. Quit an existing copy of Edge PiP from the menu bar before upgrading with the DMG.
2. Grant the requested macOS permissions, choose your browser, and follow the in-app instructions to add the extension once. You can reopen the guide from the menu bar.
   The folder installation option opens the browser and reveals **EdgePiPControls** in Finder. Turn on **Developer mode**, click **Load unpacked**, then drag that folder from Finder into the picker.

GitHub stable releases use ad hoc signing by default. If macOS blocks the first launch, see Apple’s instructions for approving an app. [Open an app on Mac](https://support.apple.com/en-us/102445)

## Build from source

Install the Xcode Command Line Tools, then run the following from the repository root.

```sh
./scripts/build.sh
```

Move `build/Edge PiP.app` to Applications, open it, and grant the requested permissions. Open the browser extension setup from the menu bar and follow the guide.

Local builds use ad hoc signing by default. To preserve permissions across your own builds, set `EDGE_PIP_SIGNING_SHA1` to the SHA-1 fingerprint of the same code-signing certificate in your keychain each time you build.

## Releases

When app, extension, resource, or build-script changes land on `main`, GitHub Actions publishes the DMG, app update ZIP, extension ZIP, and SHA-256 checksums together. The version combines the app’s major and minor version numbers with the first-parent commit count on `main` through the release commit. The tag and packages share that version. Rerunning the workflow for the same commit preserves the published release.

```sh
python3 scripts/release-version.py
python3 scripts/package-release.py
./scripts/publish-release.sh
```

### Automatic updates

The release app checks GitHub at startup and every six hours. It installs automatically once PiP is idle if the new app meets the existing signing requirements. If signing changes, it asks before replacing the app because macOS may require Screen Recording and Accessibility approval again. Users on v1.5.12 or earlier should install this change once from the DMG. Open **About Edge PiP** from the menu bar to see the version and build or check for updates.

Apple Developer ID signing and notarization are optional. To enable them, set the Actions secrets `EDGE_PIP_SIGNING_P12` (Base64-encoded P12), `EDGE_PIP_SIGNING_PASSWORD`, `EDGE_PIP_NOTARY_APPLE_ID`, `EDGE_PIP_NOTARY_PASSWORD` (app-specific password), and `EDGE_PIP_NOTARY_TEAM_ID`. [Apple code signing requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements/)

A release build explicitly enrolled with `EDGE_PIP_SIGNING_SHA1` keeps that local Keychain identity. It also checks GitHub previews, verifies the downloaded package, and signs the app and helpers with that identity before replacement. The private key remains in the local Keychain.

The bundled extension files are updated with the app. Restart your browser or reload the extension to activate new code. An extension already loaded from the standalone ZIP still connects to the app. To switch to the bundled version, remove the old extension and follow the menu bar’s browser setup guide.

Microsoft Edge Add-ons accepts submissions without a developer registration fee. Set `EDGE_PIP_EDGE_STORE_ID` in Actions to open the Edge listing from the app. Chrome, Chromium, and Brave can use the bundled extension for free. If you publish on the Chrome Web Store separately, set `EDGE_PIP_CHROME_STORE_ID`. Enable one copy of Edge PiP Controls per browser. [Edge Add-ons submission materials](docs/edge-addons.md)

## Test resolution and window recovery

After building, run these commands from the repository root. The test resizes a video window and checks the frame dimensions in pixels and the capture scale. It then moves the floating window offscreen and verifies that the same video surface returns to the display.

```sh
xcrun swiftc -D CAPTURE_RESOLUTION_TEST Sources/*.swift Tests/CaptureResolution.swift -o build/test-resolution
./build/test-resolution
```

## Version history

- **1.5.8** — Mission Control shows a single video preview. When you leave Mission Control, PiP continues in its previous position.
- **1.5.7** — If a swipe leaves the floating window on the previous desktop, the app restores the same video and controls on the current desktop. It keeps the last frame visible during the transition.
- **1.5.6** — The app checks that the floating window is visible on the current desktop before hiding Edge’s original PiP window. If recovery fails after a full-screen transition, it brings Edge’s window back onscreen.
- **1.5** — Ordinary videos use one floating window across Spaces. Protected videos automatically use Edge’s native PiP. Quitting the Mac app restores Edge’s original window.
- **1.4.1** — Capture resolution follows Edge’s PiP window when it grows or moves to a display with a different pixel density. The floating window uses the current display’s Retina scale.
- **1.4** — First public source release. It added PiP across desktops and full-screen apps, resizing and playback controls, last-frame retention during Space changes, and automatic capture suspension and resumption for protected playback.
