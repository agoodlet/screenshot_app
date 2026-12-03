import Foundation
import WinSDK

/// Writes the exception code, faulting module + offset and a raw backtrace to a
/// text file when the process dies of an unhandled SEH exception (access
/// violation, Swift trap). The default for a GUI app is to vanish silently.
enum CrashLog {
    private static var path: String?

    static func install(writingTo path: String) {
        Self.path = path
        SetUnhandledExceptionFilter { info in
            CrashLog.write(info)
            return EXCEPTION_CONTINUE_SEARCH
        }
    }

    private static func describe(_ address: UnsafeRawPointer?) -> String {
        guard let address else { return "nil" }
        var module: HMODULE?
        let flags = DWORD(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS) | DWORD(GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT)
        let found = GetModuleHandleExW(flags, address.assumingMemoryBound(to: WCHAR.self), &module)
        guard found, let module else { return String(UInt(bitPattern: address), radix: 16) }
        var buffer = [WCHAR](repeating: 0, count: 512)
        let n = GetModuleFileNameW(module, &buffer, DWORD(buffer.count))
        let name = String(decoding: buffer[0..<Int(n)], as: UTF16.self).split(separator: "\\").last.map(String.init) ?? "?"
        let offset = UInt(bitPattern: address) - UInt(bitPattern: UnsafeRawPointer(module))
        return "\(name)+0x\(String(offset, radix: 16))"
    }

    private static func write(_ info: UnsafeMutablePointer<EXCEPTION_POINTERS>?) {
        guard let path else { return }
        var text = "Unhandled exception\n"
        if let record = info?.pointee.ExceptionRecord?.pointee {
            text += "code: 0x\(String(record.ExceptionCode, radix: 16))\n"
            text += "address: \(describe(UnsafeRawPointer(record.ExceptionAddress)))\n"
            if record.ExceptionCode == 0xC000_0005, record.NumberParameters >= 2 {
                let kind = record.ExceptionInformation.0 == 0 ? "read" : (record.ExceptionInformation.0 == 1 ? "write" : "execute")
                text += "access: \(kind) of 0x\(String(record.ExceptionInformation.1, radix: 16))\n"
            }
        }
        var frames = [UnsafeMutableRawPointer?](repeating: nil, count: 48)
        let count = RtlCaptureStackBackTrace(0, DWORD(frames.count), &frames, nil)
        text += "backtrace:\n"
        for frame in frames.prefix(Int(count)) {
            text += "  \(describe(UnsafeRawPointer(frame)))\n"
        }
        _ = FileManager.default.createFile(atPath: path, contents: Data(text.utf8))
    }
}
