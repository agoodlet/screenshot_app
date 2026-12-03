import Foundation
import WinSDK

/// The "Add text" / "Edit text" prompt: a modal dialog with a text field,
/// Cancel and Add/Save. Enter confirms, Esc cancels (Windows' dialog manager),
/// like the Mac sheet's default and cancel buttons.
enum TextPrompt {
    private static let editID: UInt16 = 100

    private final class Context {
        let text: String
        var result: String?
        init(text: String) { self.text = text }
    }

    /// One prompt at a time (it is modal).
    private static var context: Context?

    /// Returns the entered text, or nil if cancelled.
    static func run(owner: HWND?, title: String, text: String, okTitle: String) -> String? {
        let ctx = Context(text: text)
        context = ctx
        defer { context = nil }

        let style = DWORD(DS_MODALFRAME) | DWORD(DS_SETFONT) | DWORD(WS_POPUP) | DWORD(WS_CAPTION) | DWORD(WS_SYSMENU)
        var template = DialogTemplate(style: style, x: 0, y: 0, width: 200, height: 49,
                                      title: title, fontPointSize: 9, fontName: "Segoe UI")
        let child = DWORD(WS_CHILD) | DWORD(WS_VISIBLE) | DWORD(WS_TABSTOP)
        template.addControl(.edit, id: editID, style: child | DWORD(WS_BORDER) | DWORD(ES_AUTOHSCROLL),
                            x: 7, y: 7, width: 186, height: 14)
        template.addControl(.button, id: UInt16(IDCANCEL), style: child | DWORD(BS_PUSHBUTTON),
                            x: 89, y: 28, width: 50, height: 14, text: "Cancel")
        template.addControl(.button, id: UInt16(IDOK), style: child | DWORD(BS_DEFPUSHBUTTON),
                            x: 143, y: 28, width: 50, height: 14, text: okTitle)

        let code = template.withTemplate { raw in
            DialogBoxIndirectParamW(Win32.instance, raw.assumingMemoryBound(to: DLGTEMPLATE.self), owner, dialogProcedure, 0)
        }
        return code == 1 ? ctx.result : nil
    }

    private static let dialogProcedure: DLGPROC = { dialog, message, wParam, _ in
        switch message {
        case UINT(WM_INITDIALOG):
            guard let ctx = TextPrompt.context, let dialog else { return 1 }
            SetDlgItemTextW(dialog, Int32(TextPrompt.editID), ctx.text.wide)
            TextPrompt.centre(dialog, over: GetWindow(dialog, UINT(GW_OWNER)))
            let edit = GetDlgItem(dialog, Int32(TextPrompt.editID))
            SendMessageW(edit, UINT(EM_SETSEL), 0, -1)
            SetFocus(edit)
            return 0 // focus was set explicitly
        case UINT(WM_COMMAND):
            let id = Int32(loword(wParam))
            if id == IDOK {
                if let dialog, let edit = GetDlgItem(dialog, Int32(TextPrompt.editID)) {
                    let length = GetWindowTextLengthW(edit)
                    var buffer = [WCHAR](repeating: 0, count: Int(length) + 1)
                    let n = GetWindowTextW(edit, &buffer, Int32(buffer.count))
                    TextPrompt.context?.result = String(decoding: buffer[0..<Int(max(n, 0))], as: UTF16.self)
                }
                EndDialog(dialog, 1)
                return 1
            }
            if id == IDCANCEL {
                EndDialog(dialog, 0)
                return 1
            }
            return 0
        default:
            return 0
        }
    }

    private static func centre(_ dialog: HWND, over owner: HWND?) {
        var d = RECT(), o = RECT()
        GetWindowRect(dialog, &d)
        if let owner { GetWindowRect(owner, &o) } else {
            o = Win32.monitorInfo(MonitorFromWindow(dialog, DWORD(MONITOR_DEFAULTTONEAREST))).rcWork
        }
        let w = d.right - d.left, h = d.bottom - d.top
        // Sheet-like: horizontally centred, near the top of the owner.
        let x = o.left + (o.right - o.left - w) / 2
        let y = o.top + min(max((o.bottom - o.top - h) / 4, 40), 200)
        SetWindowPos(dialog, nil, x, y, 0, 0, UINT(SWP_NOSIZE) | UINT(SWP_NOZORDER))
    }
}
