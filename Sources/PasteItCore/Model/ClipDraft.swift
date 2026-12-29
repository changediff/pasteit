import CryptoKit
import Foundation

/// Content freshly read from the pasteboard, before it is persisted.
public struct ClipDraft: Sendable {
    public var kind: ClipKind
    public var text: String
    public var link: String?
    public var rtf: Data?
    public var html: Data?
    /// PNG bytes to save into the attachments folder.
    public var imageData: Data?
    public var filePaths: [String]
    public var colorHex: String?
    /// Stable identity used to de-duplicate repeated copies.
    public var contentHash: String

    public init(
        kind: ClipKind,
        text: String,
        link: String? = nil,
        rtf: Data? = nil,
        html: Data? = nil,
        imageData: Data? = nil,
        filePaths: [String] = [],
        colorHex: String? = nil
    ) {
        self.kind = kind
        self.text = text
        self.link = link
        self.rtf = rtf
        self.html = html
        self.imageData = imageData
        self.filePaths = filePaths
        self.colorHex = colorHex
        self.contentHash = Self.computeHash(kind: kind, text: text, imageData: imageData, filePaths: filePaths, colorHex: colorHex)
    }

    /// Text-like entries are identified by their visible text only, so copying the same
    /// words with and without formatting updates one entry instead of creating two.
    static func computeHash(kind: ClipKind, text: String, imageData: Data?, filePaths: [String], colorHex: String?) -> String {
        switch kind {
        case .text, .richText, .link:
            "t:" + Self.sha256(Data(text.utf8))
        case .image:
            "i:" + Self.sha256(imageData ?? Data())
        case .file:
            "f:" + Self.sha256(Data(filePaths.joined(separator: "\n").utf8))
        case .color:
            "c:" + (colorHex ?? "")
        }
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Describes which slice of the history to load.
public struct ClipQuery: Hashable, Sendable {
    /// Free text matched against content, link and source application name.
    public var search: String
    public var kind: ClipKind?
    /// `nil` means the plain (unpinned) history.
    public var pinboardID: Int64?
    public var sourceBundleID: String?
    public var minDate: Date?

    public init(
        search: String = "",
        kind: ClipKind? = nil,
        pinboardID: Int64? = nil,
        sourceBundleID: String? = nil,
        minDate: Date? = nil
    ) {
        self.search = search
        self.kind = kind
        self.pinboardID = pinboardID
        self.sourceBundleID = sourceBundleID
        self.minDate = minDate
    }

    /// Whether this query can be answered from the plain history ordering.
    public var isUnfiltered: Bool {
        search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && kind == nil && pinboardID == nil && sourceBundleID == nil && minDate == nil
    }
}
