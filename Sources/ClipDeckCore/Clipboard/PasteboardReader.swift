import AppKit
import UniformTypeIdentifiers

/// Everything needed from a pasteboard, read synchronously while its content is
/// guaranteed not to change. The slower work (image conversion, RTF decoding) happens
/// later in `resolve()` and can run off the main thread.
public struct PasteboardSnapshot: Sendable {
    public let types: [NSPasteboard.PasteboardType]
    public var filePaths: [String] = []
    public var colorHex: String?
    public var string: String?
    public var rtf: Data?
    public var html: Data?
    /// Raw bytes of the best image flavor found; already PNG when `imageIsPNG` is true.
    public var imageData: Data?
    public var imageIsPNG = false

    public var isEmpty: Bool {
        filePaths.isEmpty && colorHex == nil && (string ?? "").isEmpty
            && imageData == nil
    }

    public init(types: [NSPasteboard.PasteboardType]) {
        self.types = types
    }

    /// Converts the snapshot into a storable draft.
    ///
    /// Precedence mirrors what people expect to get back: files first (a copied file often
    /// also carries a text path), then colors, then text with any rich-text flavors, and
    /// only then bare images — so a spreadsheet's rich text wins over its snapshot image.
    public func resolve() -> ClipDraft? {
        if !filePaths.isEmpty {
            let names = filePaths.map { ($0 as NSString).lastPathComponent }
            return ClipDraft(kind: .file, text: names.joined(separator: "\n"), filePaths: filePaths)
        }
        if let colorHex {
            return ClipDraft(kind: .color, text: colorHex, colorHex: colorHex)
        }

        var text = string
        if text == nil, let rtf, let attributed = NSAttributedString(rtf: rtf, documentAttributes: nil) {
            text = attributed.string
        }

        if let text {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if PasteboardReader.looksLikeLink(trimmed) {
                    return ClipDraft(kind: .link, text: trimmed, link: trimmed, imageData: resolvedImage)
                }
                let kind: ClipKind = (rtf != nil || html != nil) ? .richText : .text
                return ClipDraft(kind: kind, text: text, rtf: rtf, html: html, imageData: resolvedImage)
            }
            // Whitespace-only text is not worth keeping; fall through to an image if there is one.
        }

        if let image = resolvedImage {
            return ClipDraft(kind: .image, text: "", imageData: image)
        }
        return nil
    }

    /// Every image is normalized to PNG so entries are stored and pasted in one format.
    private var resolvedImage: Data? {
        guard let imageData else { return nil }
        return imageIsPNG ? imageData : PasteboardReader.pngData(from: imageData)
    }
}

/// Reads an `NSPasteboard` into a `PasteboardSnapshot` or a ready `ClipDraft`.
public struct PasteboardReader: Sendable {
    public init() {}

    /// Reads every flavor ClipDeck cares about, right now. Safe to call on the main thread:
    /// only bytes are copied, nothing is decoded.
    public func snapshot(_ pasteboard: NSPasteboard) -> PasteboardSnapshot? {
        var snapshot = PasteboardSnapshot(types: pasteboard.types ?? [])
        snapshot.filePaths = Self.readFileURLs(in: pasteboard)
        if !snapshot.filePaths.isEmpty {
            return snapshot // a file is a file, whatever else rides along
        }
        snapshot.colorHex = Self.readColorHex(in: pasteboard)
        if snapshot.colorHex != nil {
            return snapshot
        }
        snapshot.string = Self.plainText(in: pasteboard)
        snapshot.rtf = pasteboard.data(forType: .rtf)
        snapshot.html = pasteboard.data(forType: .html)
        if let (data, isPNG) = Self.readImage(in: pasteboard) {
            snapshot.imageData = data
            snapshot.imageIsPNG = isPNG
        }
        return snapshot.isEmpty ? nil : snapshot
    }

    /// Convenience for tests and one-off reads: snapshot plus immediate conversion.
    public func read(_ pasteboard: NSPasteboard) -> ClipDraft? {
        snapshot(pasteboard)?.resolve()
    }

    // MARK: - Text

    private static let textTypes: [NSPasteboard.PasteboardType] = [
        .string, .init("public.utf16-plain-text"), .init("public.utf16-external-plain-text"),
    ]

    static func plainText(in pasteboard: NSPasteboard) -> String? {
        for type in textTypes {
            if let string = pasteboard.string(forType: type), !string.isEmpty {
                return string
            }
        }
        return nil
    }

    /// A single whitespace-free token with a known scheme.
    static func looksLikeLink(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace),
              let url = URL(string: text),
              let scheme = url.scheme?.lowercased()
        else { return false }
        return ["http", "https", "ftp", "ftps", "file", "mailto", "ssh", "sftp", "git", "tel"].contains(scheme)
    }

    // MARK: - Files

    static func readFileURLs(in pasteboard: NSPasteboard) -> [String] {
        var paths: [String] = []
        for item in pasteboard.pasteboardItems ?? [] {
            guard let data = item.data(forType: .fileURL),
                  let url = URL(dataRepresentation: data, relativeTo: nil),
                  url.isFileURL
            else { continue }
            paths.append(url.path(percentEncoded: false))
        }
        return paths
    }

    // MARK: - Images

    private static let otherImageTypes: [NSPasteboard.PasteboardType] = [
        .tiff, .init("public.jpeg"), .init("com.compuserve.gif"), .init("org.webmproject.webp"),
        .init("public.heic"), .init("com.microsoft.bmp"), .init("public.avif"),
    ]

    /// Returns the raw image bytes and whether they are already PNG.
    static func readImage(in pasteboard: NSPasteboard) -> (Data, Bool)? {
        if let png = pasteboard.data(forType: .png), !png.isEmpty {
            return (png, true)
        }
        for type in otherImageTypes {
            if let data = pasteboard.data(forType: type), !data.isEmpty {
                return (data, false)
            }
        }
        return nil
    }

    static func pngData(from data: Data) -> Data? {
        guard let image = NSImage(data: data) else { return nil }
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
    }

    // MARK: - Colors

    static func readColorHex(in pasteboard: NSPasteboard) -> String? {
        guard pasteboard.types?.contains(.color) == true,
              let color = pasteboard.readObjects(forClasses: [NSColor.self], options: nil)?.first as? NSColor
        else { return nil }
        return hexString(for: color)
    }

    /// `#RRGGBB`, with two extra hex digits for the alpha when it is not fully opaque.
    public static func hexString(for color: NSColor) -> String? {
        guard let srgb = color.usingColorSpace(.sRGB) else { return nil }
        func component(_ value: CGFloat) -> Int { Int((value * 255).rounded()) }
        let hex = String(format: "#%02X%02X%02X", component(srgb.redComponent), component(srgb.greenComponent), component(srgb.blueComponent))
        return srgb.alphaComponent < 0.999 ? hex + String(format: "%02X", component(srgb.alphaComponent)) : hex
    }

    public static func color(fromHex hex: String) -> NSColor? {
        var digits = hex.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6 || digits.count == 8, let value = UInt64(digits, radix: 16) else { return nil }
        let hasAlpha = digits.count == 8
        let alpha = hasAlpha ? CGFloat(value & 0xFF) / 255 : 1
        let rgb = value >> (hasAlpha ? 8 : 0)
        return NSColor(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// Puts entries back on the pasteboard, reconstructing the original flavors.
public struct PasteboardWriter: Sendable {
    private let attachmentsDirectory: URL?

    public init(attachmentsDirectory: URL? = nil) {
        self.attachmentsDirectory = attachmentsDirectory
    }

    /// Writes `items`. Several entries are merged: text is joined with newlines and
    /// files plus images are provided as file URLs. Returns false if nothing was written.
    @discardableResult
    public func write(_ items: [ClipItem], plainText: Bool, to pasteboard: NSPasteboard = .general) -> Bool {
        guard !items.isEmpty else { return false }
        pasteboard.clearContents()

        if items.count == 1 {
            return writeSingle(items[0], plainText: plainText, to: pasteboard)
        }

        var objects: [NSPasteboardWriting] = []
        let texts = items.filter { $0.kind != .image && $0.kind != .file }.map(\.text)
        if !texts.isEmpty {
            let textItem = NSPasteboardItem()
            textItem.setString(texts.joined(separator: "\n"), forType: .string)
            objects.append(textItem)
        }

        var fileURLs = items.filter { $0.kind == .file }
            .flatMap(\.filePaths)
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
        for image in items where image.kind == .image {
            if let url = temporaryFile(for: image) { fileURLs.append(url) }
        }
        objects.append(contentsOf: fileURLs.map { $0 as NSURL })
        return pasteboard.writeObjects(objects) && !objects.isEmpty
    }

    private func writeSingle(_ item: ClipItem, plainText: Bool, to pasteboard: NSPasteboard) -> Bool {
        switch item.kind {
        case .link:
            if !plainText, let link = item.link {
                // Both flavors, as browsers do: `public.url` for link-aware targets and the
                // plain string so ordinary text fields still receive it.
                let pasteboardItem = NSPasteboardItem()
                pasteboardItem.setString(link, forType: .URL)
                pasteboardItem.setString(item.text, forType: .string)
                return pasteboard.writeObjects([pasteboardItem])
            }
            return writeString(item.text, to: pasteboard)
        case .text:
            return writeString(item.text, to: pasteboard)
        case .richText:
            let pasteboardItem = NSPasteboardItem()
            pasteboardItem.setString(item.text, forType: .string)
            if !plainText {
                if let rtf = item.rtf { pasteboardItem.setData(rtf, forType: .rtf) }
                if let html = item.html { pasteboardItem.setData(html, forType: .html) }
            }
            return pasteboard.writeObjects([pasteboardItem])
        case .image:
            guard let data = imageData(for: item) else { return false }
            pasteboard.setData(data, forType: .png)
            // Some older apps only look for TIFF; provide both.
            if let tiff = NSImage(data: data)?.tiffRepresentation {
                pasteboard.setData(tiff, forType: .tiff)
            }
            return true
        case .file:
            let urls = item.filePaths
                .filter { FileManager.default.fileExists(atPath: $0) }
                .map { URL(fileURLWithPath: $0) }
            return !urls.isEmpty && pasteboard.writeObjects(urls.map { $0 as NSURL })
        case .color:
            guard let hex = item.colorHex, let color = PasteboardReader.color(fromHex: hex) else {
                return writeString(item.text, to: pasteboard)
            }
            guard pasteboard.writeObjects([color]) else { return false }
            // Also publish the hex text so pasting into a plain text field still works.
            pasteboard.setString(hex, forType: .string)
            return true
        }
    }

    private func writeString(_ string: String, to pasteboard: NSPasteboard) -> Bool {
        let item = NSPasteboardItem()
        item.setString(string, forType: .string)
        return pasteboard.writeObjects([item])
    }

    private func imageData(for item: ClipItem) -> Data? {
        guard let imageFile = item.imageFile, let attachmentsDirectory else { return nil }
        return try? Data(contentsOf: attachmentsDirectory.appending(path: imageFile))
    }

    /// Multi-selection pastes hand images to other apps as files.
    private func temporaryFile(for item: ClipItem) -> URL? {
        guard let data = imageData(for: item) else { return nil }
        let directory = FileManager.default.temporaryDirectory.appending(path: "ClipDeck", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: UUID().uuidString).appendingPathExtension("png")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
