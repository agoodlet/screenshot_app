# Screenshot App

A small screenshot tool for **macOS** (menu bar) and **Windows** (notification area): press the global shortcut (**⇧⌘2** on a Mac, **Ctrl+Shift+2** on Windows; configurable, see below), drag a region, then annotate it (arrow, rectangle, pen, text, highlight, pixellate) and copy it or save it as PNG.

The full developer guide lives in Notion: **Scratchpad › Screenshot App - Developer Guide**.

The project lives in a private GitHub repository: <https://github.com/agoodlet/screenshot_app>.

## Layout

One Swift package. The editing logic is shared; each platform has its own native UI on top of it.

```
Package.swift                 SwiftPM manifest. Each host only gets the app target it can build:
                              macOS → ScreenshotApp, Windows → ScreenshotAppWindows (+ CGdiPlus).
                              Both produce an executable called ScreenshotApp.
Sources/ScreenshotCore/       Platform-neutral core, Foundation only (builds on macOS, Windows, Linux):
                              annotation model + hit testing + resize, EditorModel (tools, drag
                              handling, selection, restyling, undo), config.json, shortcut parsing
                              and key-code tables for both platforms, layout and render metrics,
                              PixelBuffer (highlight / pixellate / blur maths)
Tests/ScreenshotCoreTests/    XCTest unit tests for the core (run on both CI platforms)

Sources/ScreenshotApp/        macOS app (AppKit + SwiftUI)
  main.swift                  Entry point, NSApplication + .accessory policy
  App/                        AppDelegate (status item, flow, config reload), HotKeyManager (Carbon),
                              MainMenu, LoginItem (SMAppService), ScreenRecordingPermission (TCC)
  Capture/                    Overlay windows + selection view, CaptureRequest, ScreenCapturer (ScreenCaptureKit)
  Editor/                     Renderer (Core Graphics + Core Image), document (wraps EditorModel),
                              SwiftUI view, window controller
  Export/                     PNG encoding (ImageIO) + pasteboard
Support/Info.plist            macOS bundle metadata: LSUIElement, NSScreenCaptureUsageDescription, bundle id
scripts/build.sh              macOS: swift build → assemble .app → codesign

Sources/ScreenshotAppWindows/ Windows app (Win32 + GDI+)
  main.swift                  Entry point: per-monitor DPI awareness, single instance, message loop
  App/                        AppController + tray icon and menu, hotkeys (RegisterHotKey), login item
                              (HKCU Run key), config location, generated icons, --self-test mode
  Capture/                    Per-monitor layered overlay windows, GDI screen capture
  Editor/                     Editor window (toolbar, canvas, keyboard), colour picker, text prompt
  Graphics/                   GDI+ wrappers and the annotation painter
  Export/                     PNG / CF_DIB clipboard, Save dialog
  Win32/                      Window base class, DIB surfaces, in-memory dialog templates
Sources/CGdiPlus/             C declarations for the GDI+ flat API (WinSDK's GDI+ module needs C++ interop)
scripts/package-windows.ps1   Windows: bundle the exe with its Swift and VC++ runtime DLLs into a zip
.github/workflows/ci.yml      CI for both platforms, plus the release upload
```

### Why Win32 + GDI+ on Windows

The Windows app talks to Win32 directly from Swift (`import WinSDK`), with GDI+ for anti-aliased drawing and PNG encoding. It's the only UI stack that Swift on Windows can use without extra runtimes or code generators: WinUI 3 / WinRT needs projections that aren't production-ready for Swift, and a web or cross-platform toolkit would mean shipping a second runtime. Win32 also gives direct control over the things this app actually needs: layered overlay windows on every monitor, per-monitor DPI, `RegisterHotKey`, the notification-area icon and the clipboard. Everything ships in the zip; nothing else needs to be installed.

## macOS

### Requirements

- macOS 14 or later (uses `SCScreenshotManager`)
- Xcode **or** just the Command Line Tools (`xcode-select --install`). Built and verified with the Command Line Tools only (Swift 6.4.2).
- No paid Apple Developer account. The app is ad-hoc or self-signed.

### Build

```bash
SIGN_IDENTITY="ScreenshotApp Dev" ./scripts/build.sh   # release build → build/ScreenshotApp.app (see Code signing)
./scripts/build.sh                 # release build, ad-hoc signed
CONFIG=debug ./scripts/build.sh    # debug build
swift build                        # compile only, no .app bundle
swift test                         # ScreenshotCore unit tests
```

### Run

```bash
open build/ScreenshotApp.app
```

There's no Dock icon. Look for the camera-viewfinder icon in the menu bar.

First capture: macOS asks for **Screen Recording** permission. Turn on *ScreenshotApp* in System Settings › Privacy & Security › Screen & System Audio Recording, then **quit and reopen** the app (the grant only applies to a fresh process).

> Don't use `swift run` for real testing: without the .app bundle, macOS attributes the Screen Recording permission to your terminal, and LSUIElement/Info.plist aren't applied.

### Code signing (self-signed certificate)

Ad-hoc signatures (`codesign --sign -`, the default if you run `./scripts/build.sh` with no `SIGN_IDENTITY`) change on every build. macOS then treats each rebuild as a new app, so the **Screen Recording** permission (and Launch at Login) can reset and the prompt comes back. For day-to-day development, sign with a stable self-signed certificate named **ScreenshotApp Dev**.

#### Create the certificate (once)

1. Open **Keychain Access**.
2. Choose **Keychain Access › Certificate Assistant › Create a Certificate…**.
3. Fill in:
   - Name: `ScreenshotApp Dev`
   - Identity Type: **Self-Signed Root**
   - Certificate Type: **Code Signing**
4. Click **Create**. Leave the certificate in the login keychain.

#### Check that macOS will use it

```bash
security find-identity -p codesigning
```

This lists every matching code-signing identity, then a second list of **Valid identities only**. `security find-identity -v -p codesigning` prints only the valid list (`-v` means valid only, not "verbose").

A self-signed certificate is usable when **ScreenshotApp Dev** appears under **Valid identities only**. On a Mac where the certificate is already trusted, both commands show it as valid (that is how it appears on this project's usual machine).

If it appears under **Matching identities** but not under **Valid identities only**, macOS does not yet trust it for code signing:

1. In Keychain Access, find **ScreenshotApp Dev** and double-click it.
2. Expand **Trust**.
3. Set **Code Signing** to **Always Trust**.
4. Close the window and enter your password when asked.
5. Run `security find-identity -v -p codesigning` again; it should now list the certificate.

#### Build with it

```bash
SIGN_IDENTITY="ScreenshotApp Dev" ./scripts/build.sh
```

Never use the default ad-hoc identity (`-`) for a build you actually run. Ad-hoc signing is fine for checking that the bundle assembles, but it breaks the Screen Recording grant on the next rebuild because the signature's cdhash (the identity TCC records) is different every time.

#### If the permission prompt comes back

Quit the app first, then:

```bash
tccutil reset ScreenCapture com.agoodlet.ScreenshotApp
```

Relaunch `build/ScreenshotApp.app`, grant Screen Recording in System Settings › Privacy & Security › Screen & System Audio Recording, then **quit and reopen** the app (the grant only applies to a fresh process).

### Debugging

```bash
# Run the bundled binary in the foreground to see NSLog / print output
./build/ScreenshotApp.app/Contents/MacOS/ScreenshotApp

# Stream unified logs for the app
log stream --predicate 'process == "ScreenshotApp"' --level debug

# Debug with lldb
lldb ./build/ScreenshotApp.app/Contents/MacOS/ScreenshotApp
```

## Windows

### Install

1. Download `ScreenshotApp-windows-x64-<version>.zip` from the GitHub release (or the `ScreenshotApp-windows-x64` artifact of a CI run).
2. Unzip it anywhere, for example `%LOCALAPPDATA%\Programs\ScreenshotApp`. Keep the DLLs next to `ScreenshotApp.exe`; they are the Swift and Visual C++ runtimes, so nothing else needs installing.
3. Run `ScreenshotApp.exe`. The exe isn't code-signed, so on first launch SmartScreen may say "Windows protected your PC": click **More info**, then **Run anyway**. If Windows marked the zip as downloaded from the internet, you can also right-click the zip before extracting, choose **Properties** and tick **Unblock**.

Requires Windows 10 version 2004 or later (or Windows 11), x64. The app lives in the notification area; if you don't see the icon, open the overflow (^) next to the clock, and drag it onto the taskbar to keep it visible. Left- or right-click it for the menu. There's no permission prompt: Windows lets desktop apps capture the screen.

### Build

You need the Swift toolchain for Windows (6.4.2, from [swift.org](https://www.swift.org/install/windows/)) and the Visual Studio C++ build tools plus a Windows SDK, which the Swift installer asks for.

```powershell
swift build -c release            # .build\release\ScreenshotApp.exe
swift test                        # ScreenshotCore unit tests
.\scripts\package-windows.ps1 -BinPath .build\release -OutDir dist -Version dev
                                  # dist\ScreenshotApp-windows-x64-dev.zip with all runtime DLLs
```

Running `.build\release\ScreenshotApp.exe` directly works on the build machine because the Swift runtime is on PATH there; use the zip anywhere else.

`ScreenshotApp.exe --self-test <folder>` runs a non-interactive self-check: it renders annotations, round-trips PNG and clipboard data, and drives the real overlay, editor and colour-picker windows with synthetic input, then writes `report.txt` and screenshots to the folder. CI runs it on the unzipped package with a PATH that contains only the Windows directories.

Diagnostics go to the debugger output (`OutputDebugString`); use Sysinternals DebugView or a debugger to read them.

## Configuration

Settings live in `config.json`:

- macOS: `~/Library/Application Support/ScreenshotApp/config.json`
- Windows: `%APPDATA%\ScreenshotApp\config.json`

The app creates it with the platform's defaults the first time it launches:

```json
{
  "closeAndCopy" : "esc",
  "hotkey" : "shift+cmd+2"
}
```

On Windows the default `hotkey` is `"shift+ctrl+2"`.

- `hotkey` is the **global** capture shortcut (works in any app).
- `closeAndCopy` is an **editor-only** shortcut. It copies the annotated screenshot to the clipboard (the same image Save writes) and closes every editor window. It defaults to `esc`. It only works while an editor window is focused, so Esc keeps working normally in other apps. Files created before this key existed keep working, and the default `esc` is used.

Change a shortcut, then choose **Reload Config** from the menu-bar or tray icon (no restart needed). **Open Config…** opens the file in your default editor for `.json` (on Windows, if no app is associated with `.json`, it shows the file in Explorer), and the menu shows the active shortcut.

Hotkey format: parts joined by `+`, in any order, not case-sensitive, spaces allowed.

- Modifiers on macOS: `cmd`/`command`, `shift`, `opt`/`option`/`alt`, `ctrl`/`control`
- Modifiers on Windows: `ctrl`/`control`, `shift`, `alt`, `win`/`windows`. `cmd` and `opt` are accepted as aliases of `ctrl` and `alt`, so a config copied from a Mac still works.
- Keys: `a`–`z`, `0`–`9`, `f1`–`f20`, `space`, `return`/`enter`, `tab`, `escape`/`esc`, `delete`/`backspace`, `forwarddelete`, `left`/`right`/`up`/`down`, `home`, `end`, `pageup`, `pagedown`, `minus`, `equal`, `comma`, `period`, `slash`, `backslash`, `semicolon`, `quote`, `grave`, `leftbracket`, `rightbracket`
- On Windows, `delete` means the Del key (as on a PC keyboard) and `backspace` means Backspace. On macOS both mean the ⌫ key, and `forwarddelete` is ⌦.
- Exactly one key. `hotkey` needs at least one modifier (F-keys can be used alone). `closeAndCopy` may be a bare key like `esc`, `return` or `q`
- Examples: `ctrl+opt+s` (Mac), `ctrl+alt+s` (Windows), `cmd+shift+f5`, `f13`

Letter, digit and punctuation keys are physical positions on a US (ANSI) layout, not the characters printed on the keycaps. On an AZERTY layout, `a` is the key in the US A position (often labelled Q). Digit shortcuts use the top-row number keys, so `shift+cmd+2` is the key immediately to the right of 1.

If the file can't be read, the shortcut can't be parsed, or another app already uses it, the app falls back to the default shortcut and shows an alert (on Windows, the alert offers to open config.json).

## Shortcuts

On Windows, read ⌘ as Ctrl and ⇧ as Shift.

| Where | macOS | Windows | Action |
|---|---|---|---|
| Anywhere | ⇧⌘2 (default; set in config.json) | Ctrl+Shift+2 (default) | Start a capture |
| Selecting | drag / click | drag / click | Capture region / whole screen |
| Selecting | Esc or right-click | Esc or right-click | Cancel |
| Editor | V A R P T H B | V A R P T H B | Select, Arrow, Rectangle, Pen, Text, Highlight, Pixellate |
| Editor | ⌫ | Del or Backspace | Delete the selected annotation |
| Editor | click / drag an annotation | same | Select it (any tool) / move it; drag a handle to resize |
| Editor | double-click text | same | Edit the text |
| Editor | colour, width, size while selected | same | Restyle the selection (undoable) |
| Editor | Esc (`closeAndCopy`) | Esc (`closeAndCopy`) | Copy the annotated image and close all editors. In the "Add text" prompt, Esc cancels the text instead |
| Editor | ⌘Z / ⇧⌘Z | Ctrl+Z / Ctrl+Y or Ctrl+Shift+Z | Undo / Redo |
| Editor | ⌘C | Ctrl+C | Copy the annotated image |
| Editor | ⌘S | Ctrl+S | Save as PNG |
| Editor | ⌘W | Ctrl+W | Close |
| Anywhere in the app | ⌘Q | (tray menu › Quit) | Quit |

## CI and releases

`.github/workflows/ci.yml` runs on every push and pull request:

- **macOS**: `swift test`, then `./scripts/build.sh` with the Command Line Tools toolchain (ad-hoc signed, since CI has no certificate).
- **Windows**: `swift test`, `swift build -c release`, packaging, the `--self-test` run on a clean PATH, and a startup smoke test. The zip and the self-test report/screenshots are uploaded as workflow artifacts.

When a GitHub release is published (or a `v*` tag is pushed for a release that already exists), the Windows zip is attached to it as `ScreenshotApp-windows-x64-<tag>.zip`.

## Status

macOS: compiles cleanly with no warnings with the Command Line Tools, the .app bundle is produced, and `codesign --verify` passes. Not yet tested at runtime here (capturing, the overlay, the editor, the permission prompts, login item). See the Notion guide's "Known limitations" section.

Windows: compiles on CI, and the CI self-test drives the packaged exe's overlay, editor and colour picker with synthetic input on a Windows Server runner. Not yet tried by a person on a real Windows 10/11 desktop (multi-monitor, mixed DPI, real hotkey presses, SmartScreen on a downloaded zip).
