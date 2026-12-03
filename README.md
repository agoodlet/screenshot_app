# Screenshot App (first draft)

A native macOS menu-bar screenshot tool: press **⇧⌘2** (configurable, see below) or use the menu-bar icon, drag a region, then annotate it (arrow, rectangle, pen, text, highlight, pixellate) and copy it or save it as PNG.

The full developer guide lives in Notion: **Scratchpad › Screenshot App - Developer Guide**.

The project lives in a private GitHub repository: <https://github.com/agoodlet/screenshot_app>.

## Requirements

- macOS 14 or later (uses `SCScreenshotManager`)
- Xcode **or** just the Command Line Tools (`xcode-select --install`). Built and verified with the Command Line Tools only (Swift 6.4.2, macOS 27.2.1 SDK).
- No paid Apple Developer account. The app is ad-hoc signed.

## Build

```bash
./scripts/build.sh                 # release build → build/ScreenshotApp.app (ad-hoc signed)
CONFIG=debug ./scripts/build.sh    # debug build
swift build                        # compile only, no .app bundle
```

## Run

```bash
open build/ScreenshotApp.app
```

There's no Dock icon. Look for the camera-viewfinder icon in the menu bar.

First capture: macOS asks for **Screen Recording** permission. Turn on *ScreenshotApp* in System Settings › Privacy & Security › Screen & System Audio Recording, then **quit and reopen** the app (the grant only applies to a fresh process).

> Don't use `swift run` for real testing: without the .app bundle, macOS attributes the Screen Recording permission to your terminal, and LSUIElement/Info.plist aren't applied.

## Configuration

Settings live in `~/Library/Application Support/ScreenshotApp/config.json`. The app creates it with the defaults the first time it launches:

```json
{
  "closeAndCopy" : "esc",
  "hotkey" : "shift+cmd+2"
}
```

- `hotkey` is the **global** capture shortcut (works in any app).
- `closeAndCopy` is an **editor-only** shortcut. It copies the annotated screenshot to the clipboard (the same image Save writes) and closes every editor window. It defaults to `esc`. It only works while an editor window is focused, so Esc keeps working normally in other apps. Files created before this key existed keep working, and the default `esc` is used.

Change a shortcut, then choose **Reload Config** from the menu-bar icon (no restart needed). **Open Config…** opens the file in your default editor for `.json`, and the menu shows the active shortcut.

Hotkey format: parts joined by `+`, in any order, not case-sensitive, spaces allowed.

- Modifiers: `cmd`/`command`, `shift`, `opt`/`option`/`alt`, `ctrl`/`control`
- Keys: `a`–`z`, `0`–`9`, `f1`–`f20`, `space`, `return`/`enter`, `tab`, `escape`/`esc`, `delete`/`backspace`, `forwarddelete`, `left`/`right`/`up`/`down`, `home`, `end`, `pageup`, `pagedown`, `minus`, `equal`, `comma`, `period`, `slash`, `backslash`, `semicolon`, `quote`, `grave`, `leftbracket`, `rightbracket`
- Exactly one key. `hotkey` needs at least one modifier (F-keys can be used alone). `closeAndCopy` may be a bare key like `esc`, `return` or `q`
- Examples: `ctrl+opt+s`, `cmd+shift+f5`, `f13`, `alt+cmd+space`

Keys are physical positions on a US (ANSI) layout. On a French AZERTY keyboard, `a` means the key where US keyboards have A, which is labelled Q. Digits are the top-row keys, so `shift+cmd+2` is the key labelled "é 2".

If the file can't be read, the shortcut can't be parsed, or another app already uses it, the app logs why, falls back to ⇧⌘2, and shows an alert.

## Code signing (self-signed certificate)

Ad-hoc signatures (`codesign --sign -`, the default if you run `./scripts/build.sh` with no `SIGN_IDENTITY`) change on every build. macOS then treats each rebuild as a new app, so the **Screen Recording** permission (and Launch at Login) can reset and the prompt comes back. For day-to-day development, sign with a stable self-signed certificate named **ScreenshotApp Dev**.

### Create the certificate (once)

1. Open **Keychain Access** (French: **Trousseau d'accès**).
2. Choose **Keychain Access › Certificate Assistant › Create a Certificate…** (**Trousseau d'accès › Assistant de certification › Créer un certificat…**).
3. Fill in:
   - Name: `ScreenshotApp Dev`
   - Identity Type: **Self-Signed Root** (**Type d'identité : Autorité racine auto-signée**)
   - Certificate Type: **Code Signing** (**Type de certificat : Signature de code**)
4. Click **Create** (**Créer**). Leave the certificate in the login keychain.

### Check that macOS will use it

```bash
security find-identity -p codesigning
```

This lists every matching code-signing identity, then a second list of **Valid identities only**. `security find-identity -v -p codesigning` prints only the valid list (`-v` means valid only, not "verbose").

A self-signed certificate is usable when **ScreenshotApp Dev** appears under **Valid identities only**. On a Mac where the certificate is already trusted, both commands show it as valid (that is how it appears on this project's usual machine).

If it appears under **Matching identities** but not under **Valid identities only**, macOS does not yet trust it for code signing:

1. In Keychain Access, find **ScreenshotApp Dev** and double-click it.
2. Expand **Trust** (**Confiance**).
3. Set **Code Signing** (**Signature de code**) to **Always Trust** (**Toujours faire confiance**).
4. Close the window and enter your password when asked.
5. Run `security find-identity -v -p codesigning` again; it should now list the certificate.

### Build with it

```bash
SIGN_IDENTITY="ScreenshotApp Dev" ./scripts/build.sh
```

Never use the default ad-hoc identity (`-`) for a build you actually run. Ad-hoc signing is fine for checking that the bundle assembles, but it breaks the Screen Recording grant on the next rebuild because the signature's cdhash (the identity TCC records) is different every time.

### If the permission prompt comes back

Quit the app first, then:

```bash
tccutil reset ScreenCapture com.agoodlet.ScreenshotApp
```

Relaunch `build/ScreenshotApp.app`, grant Screen Recording in System Settings › Privacy & Security › Screen & System Audio Recording, then **quit and reopen** the app (the grant only applies to a fresh process).

## Debugging

```bash
# Run the bundled binary in the foreground to see NSLog / print output
./build/ScreenshotApp.app/Contents/MacOS/ScreenshotApp

# Stream unified logs for the app
log stream --predicate 'process == "ScreenshotApp"' --level debug

# Debug with lldb
lldb ./build/ScreenshotApp.app/Contents/MacOS/ScreenshotApp
```

## Shortcuts

| Where | Key | Action |
|---|---|---|
| Anywhere | ⇧⌘2 (default; set in config.json) | Start a capture |
| Selecting | drag / click | Capture region / whole screen |
| Selecting | Esc or right-click | Cancel |
| Editor | V A R P T H B | Select, Arrow, Rectangle, Pen, Text, Highlight, Pixellate |
| Editor | ⌫ | Delete the selected annotation |
| Editor | click / drag an annotation | Select it (any tool) / move it; drag a handle to resize |
| Editor | double-click text | Edit the text in place |
| Editor | colour, width, size while selected | Restyle the selection (undoable) |
| Editor | Esc (`closeAndCopy`) | Copy the annotated image and close all editors. In the "Add text" sheet, Esc cancels the text instead |
| Editor | ⌘Z / ⇧⌘Z | Undo / Redo |
| Editor | ⌘C | Copy the annotated image |
| Editor | ⌘S | Save as PNG |
| Editor | ⌘W | Close |

## Layout

```
Package.swift                 SwiftPM manifest (macOS 14, one executable target)
Support/Info.plist            Bundle metadata: LSUIElement, NSScreenCaptureUsageDescription, bundle id
scripts/build.sh              swift build → assemble .app → codesign
Sources/ScreenshotApp/
  main.swift                  Entry point, NSApplication + .accessory policy
  App/                        AppDelegate (status item, flow, config reload), HotKeyManager (Carbon),
                              Config (config.json), Shortcut (hotkey string parser),
                              MainMenu, LoginItem (SMAppService), ScreenRecordingPermission (TCC)
  Capture/                    Overlay windows + selection view, CaptureRequest, ScreenCapturer (ScreenCaptureKit)
  Editor/                     Annotation model, renderer (Core Graphics + Core Image), document (state + undo),
                              SwiftUI view, window controller
  Export/                     PNG encoding (ImageIO) + pasteboard
```

## Status

Verified: compiles cleanly with no warnings, the .app bundle is produced, it's ad-hoc signed, and `codesign --verify` passes.
Not yet tested: everything at runtime (capturing, the overlay, the editor, the permission prompts, login item). See the Notion guide's "Known limitations" section.
