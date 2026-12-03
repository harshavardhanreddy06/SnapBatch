# SnapBatch

Native macOS menu bar utility for collecting temporary area screenshots and pasting them in capture order with one shortcut. Written in Swift/AppKit with ScreenCaptureKit. No package dependencies, network service, or analytics.

**Requirements:** macOS 14 Sonoma or newer; the supplied workflow builds Apple Silicon (M1 and later). Screen Recording permission is required for capture and Accessibility permission for automated paste.

## Build with GitHub Actions (no local Xcode needed)

1. Create a GitHub repository and put the contents of this directory at its root. Include the hidden `.github` directory (and `.gitignore`). Do not upload the outer SnapBatch folder itself as a nested directory.
2. Open **Actions → Build SnapBatch macOS → Run workflow** (or push to `main`/`master`). Enable Actions if GitHub asks. The workflow runs tests, builds the app, signs it ad hoc, creates a DMG and verifies its checksum/structure.
3. Open the successful run, download **SnapBatch-macOS-arm64** from Artifacts, unzip the artifact and open the DMG. Drag SnapBatch into Applications and launch it.
4. This is an ad-hoc signed, non-notarized build, not an Apple Developer ID release. macOS Gatekeeper may block it. For an app you built and trust, try opening it once, then use System Settings → Privacy & Security → Open Anyway (if available). A new build may require granting permissions again. No Apple developer account or GitHub secrets are needed for this workflow. GitHub runner quotas apply to private repositories.

## First run

- Select the camera icon in the menu bar. Use **Screen Recording: Required** to request permission. In System Settings → Privacy & Security → Screen & System Audio Recording (or Screen Recording), allow SnapBatch and quit/reopen it if asked.
- Use **Accessibility: Required**, then allow SnapBatch under Privacy & Security → Accessibility. Reopen the app if necessary.
- Press **Control+Shift+4** to select an area on the display under the mouse. Drag and release to capture; Escape or right-click cancels. No file is saved. The app does not collect screenshots made using other tools or the normal macOS screenshot shortcuts.
- To use **Command+Shift+4** instead, disable macOS's matching screenshot shortcut under System Settings → Keyboard → Keyboard Shortcuts → Screenshots, then choose **Customize Shortcuts → Capture Area** in SnapBatch and press Command+Shift+4. Save to replace the old capture shortcut.
- Focus the destination (including the text field or editor) and press **Command+Shift+V** once. SnapBatch temporarily publishes and pastes each PNG in order. **Command+Shift+X** clears the batch immediately. Normal Command+V is not remapped. A destination may already use Command+Shift+V; when SnapBatch registers it globally that existing shortcut can be overridden. Quit SnapBatch to release the shortcuts.

## Customize keyboard shortcuts (v1.1)

1. Click the SnapBatch menu bar icon → **Customize Shortcuts**.
2. Select **Capture Area**, **Paste All**, or **Clear All**.
3. Press your preferred key combination and click **Save**. Choose **Use Default** to restore that action's original shortcut or **Cancel** to keep it unchanged.

All three actions can be customized independently, without restarting. Preferences persist across app launches. Shortcuts are suspended while the recording dialog is open and re-registered when it closes. The recorder observes key events only within the app during this dialog; it does not monitor background typing. The key is stored by physical key code, so labels may not reflect subsequent keyboard layout changes. Use at least Command, Control or Option (Shift is optional). Unmodified and Shift-only shortcuts are rejected, as is Command+V, which remains reserved for normal paste and SnapBatch's generated paste events. Duplicate combinations inside SnapBatch are rejected. If macOS rejects registration, the old preference is preserved and the app tries to restore the old registration. Some system shortcuts cannot reach the recorder, and ordinary shortcuts in other apps may be overridden by a successful global registration. Change conflicting bindings in macOS Keyboard settings or choose another combination. Menu commands remain usable even if a shortcut is unavailable. The previous version's optional Command+Shift+4 capture setting is migrated to the single configurable capture shortcut; its old Control+Shift+4 alias is no longer registered simultaneously.

## Timer contract

Default: 30 seconds. Set a whole number from 1 to 3600 in the menu. The first completed capture starts the batch at the time the screen frame was obtained (not when the selection begins). Subsequent captures do not move the deadline. All screenshots expire together. For example, captures at 0, 5, 12 and 25 seconds all expire at second 30. A capture at second 35 starts a new batch. Changing the timeout during an active batch recalculates the deadline from the first capture; it does not start a new timer. An already expired batch is never restored. A monotonic continuous clock is used, so system clock changes and sleep do not extend the expiry. The main run loop checks expiry every 100 ms while a batch exists and on wake, and before operations that use it. A suspended or blocked app cannot execute cleanup until it resumes.

## Settings and behavior

- Menu bar shows an icon while idle and `count · seconds` during a batch. There is no Dock icon or normal window.
- Paste interval: 500 ms default, configurable 150–5000 ms. The app sends one standard paste event per image after your single shortcut. It does not claim to detect whether the target actually accepted the image. Increase the interval for slower editors. Some apps support only one image, don't accept PNG pasteboard data, or change the clipboard during paste; compatibility varies.
- If the deadline is reached in the middle of a paste sequence, the remaining images are not pasted. Already pasted images cannot be removed by SnapBatch. The app stops if the active application changes or another app changes the clipboard. Focus changes within the same application cannot be detected reliably, so leave the destination field focused until the sequence ends.
- Previous clipboard data is backed up and restored on a best-effort basis if no external update intervenes. Paste is refused if the existing clipboard cannot be read completely or exceeds 32 MiB. File promises and app-specific clipboard data may not round-trip faithfully. Clipboard permissions/alerts on newer macOS versions can affect this behavior. Screenshot capture itself never uses the general clipboard.
- Clear after successful paste sequence is OFF by default; screenshots remain available until the fixed deadline. Enable it for immediate clearing after all paste commands have been sent (not confirmed by the receiving app).
- Launch at login is opt-in using Apple's SMAppService. It may require approval in Login Items and may be affected by ad-hoc signing.
- Capture is limited to one display per selection; repeat for another display. The screen is captured after the selection ends, not frozen at selection start. Protected media, secure windows and certain full-screen spaces may not be capturable.
- Maximum stored PNG bytes: 128 MiB or 100 images per batch, whichever is reached first. Extra captures are rejected without extending the deadline. Peak memory can exceed this limit during encoding/capture.
- Screenshots are held in app memory, not written to image files. Clearing drops references, not cryptographically secure erasure. macOS virtual memory, clipboard services/history managers, and destination apps can retain copies; the app cannot delete those. Transient/concealed pasteboard markers are advisory, not a guarantee.

## Local development (optional, macOS)

```sh
swift test
bash scripts/build.sh
```

The Swift package exposes the timer model separately so its unit tests can also run on Linux with Swift 5.9 or later. The macOS application itself requires the Apple SDK. CI compiles it but cannot test interactive desktop behavior on a headless runner.

## Manual verification after installing

1. Allow both permissions. Capture four areas at 0, 5, 12 and 25 seconds with the default 30-second timeout. Check the count and confirm all disappear together at expiry.
2. Capture another area after expiry. Confirm it starts at 30 seconds with a count of one.
3. Set timeout to 10 seconds and verify the same fixed-batch behavior. While a batch is active, shorten the timeout below its elapsed age; confirm immediate clearing.
4. Copy some plain text, capture images, and confirm ordinary clipboard paste still yields the text before invoking Paste All.
5. In an image-capable editor, collect three images, focus the editor, invoke Paste All, and confirm the images arrive in order. Check that the text clipboard is restored afterward. Test a slow editor by increasing the interval.
6. Start a paste just before expiration. Confirm that remaining paste commands are canceled and the previous clipboard restored (unless it was independently changed).
7. Verify Escape, clear shortcut, capture disable, quit, display selection, sleep/wake and optional launch at login.

8. Change each shortcut, confirm its menu label and global behavior, and confirm the old shortcut is released. Quit and reopen to verify persistence. Test Cancel, Use Default, an internal duplicate, Command+V, and a reserved system shortcut. Confirm the original shortcut is retained when registration fails.
