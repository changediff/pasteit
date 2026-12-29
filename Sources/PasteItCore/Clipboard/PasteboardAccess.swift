import PasteItBridge

/// What the system lets pasteit read from other applications' pasteboard content.
public enum PasteboardAccess {
    /// True once the user has denied access, on systems that say so (macOS 15.4 and
    /// later). False before the first read — the first copy brings up the system prompt
    /// by itself — and wherever the system has no opinion.
    public static var isDenied: Bool { PIPasteboardAccessIsDenied() }
}
