/// Which desktop the app is running on. Shortcut names, default shortcuts and
/// key codes differ per platform; everything else in the core is shared.
public enum Platform: Equatable, Sendable {
    case macOS
    case windows

    /// The platform this binary was compiled for. Linux (used only to run the core's
    /// unit tests) behaves like macOS.
    public static var current: Platform {
        #if os(Windows)
        return .windows
        #else
        return .macOS
        #endif
    }
}
