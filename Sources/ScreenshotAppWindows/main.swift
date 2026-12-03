import Foundation
import ScreenshotCore
import WinSDK

let arguments = CommandLine.arguments
let selfTestDirectory: String? = arguments.firstIndex(of: "--self-test").map {
    $0 + 1 < arguments.count ? arguments[$0 + 1] : "."
}
if let selfTestDirectory {
    try? FileManager.default.createDirectory(atPath: selfTestDirectory, withIntermediateDirectories: true)
    CrashLog.install(writingTo: selfTestDirectory + "\\crash.txt")
}

// Physical pixels everywhere: captures are 1:1 and each window scales itself
// per monitor (WM_DPICHANGED).
SetProcessDpiAwarenessContext(Win32.dpiAwarenessPerMonitorV2)

var icc = INITCOMMONCONTROLSEX(dwSize: DWORD(MemoryLayout<INITCOMMONCONTROLSEX>.size),
                               dwICC: DWORD(ICC_STANDARD_CLASSES) | DWORD(ICC_BAR_CLASSES))
InitCommonControlsEx(&icc)

guard GdiPlus.startup() else {
    _ = Win32.messageBox(nil, "Screenshot App couldn't start GDI+.", flags: MB_OK | MB_ICONERROR)
    exit(1)
}
AppIcon.large = AppIconFactory.appIcon(size: Int(GetSystemMetrics(SM_CXICON)))
AppIcon.small = AppIconFactory.appIcon(size: Int(GetSystemMetrics(SM_CXSMICON)))

if let selfTestDirectory {
    // CI: exercise rendering, export, clipboard and the windows without a user.
    let code = SelfTest.run(outputDirectory: selfTestDirectory)
    GdiPlus.shutdown()
    exit(code)
}

// One instance per user session; a second launch just says so.
let instanceMutex = CreateMutexW(nil, false, "Local\\com.agoodlet.ScreenshotApp".wide)
if GetLastError() == DWORD(ERROR_ALREADY_EXISTS) {
    _ = Win32.messageBox(nil, "Screenshot App is already running. Its icon is in the notification area (you may need to click ^ on the taskbar).",
                         flags: MB_OK | MB_ICONINFORMATION)
    exit(0)
}

let app = AppController()
guard app.start() else {
    _ = Win32.messageBox(nil, "Screenshot App couldn't create its tray window.", flags: MB_OK | MB_ICONERROR)
    exit(1)
}

var message = MSG()
while GetMessageW(&message, nil, 0, 0) {
    TranslateMessage(&message)
    DispatchMessageW(&message)
}

withExtendedLifetime(app) {}
GdiPlus.shutdown()
if let instanceMutex { CloseHandle(instanceMutex) }
exit(Int32(truncatingIfNeeded: message.wParam))
