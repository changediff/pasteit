import Foundation

/// The kind of content a clipboard entry holds.
public enum ClipKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case text
    case richText
    case link
    case image
    case file
    case color

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .text: "text.alignleft"
        case .richText: "bold.italic"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }

    /// Kinds that carry textual content and can be merged when several are pasted together.
    public var isTextual: Bool {
        switch self {
        case .text, .richText, .link: true
        case .image, .file, .color: false
        }
    }

    public var localizationKey: String { "kind.\(rawValue)" }
}

/// One clipboard history entry.
///
/// `rtf` and `html` are only populated by `ClipStore.fullItem(id:)`; list queries skip
/// them so that scrolling through hundreds of entries never touches the large blobs.
public struct ClipItem: Identifiable, Hashable, Codable, Sendable {
    public let id: Int64
    public var kind: ClipKind
    public var text: String
    public var link: String?
    public var rtf: Data?
    public var html: Data?
    public var imageFile: String?
    public var filePaths: [String]
    public var colorHex: String?
    public var sourceBundleID: String?
    public var sourceName: String?
    public var firstCopied: Date
    public var lastCopied: Date
    public var isPinned: Bool
    public var isInStack: Bool

    public init(
        id: Int64,
        kind: ClipKind,
        text: String,
        link: String? = nil,
        rtf: Data? = nil,
        html: Data? = nil,
        imageFile: String? = nil,
        filePaths: [String] = [],
        colorHex: String? = nil,
        sourceBundleID: String? = nil,
        sourceName: String? = nil,
        firstCopied: Date,
        lastCopied: Date,
        isPinned: Bool = false,
        isInStack: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.link = link
        self.rtf = rtf
        self.html = html
        self.imageFile = imageFile
        self.filePaths = filePaths
        self.colorHex = colorHex
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.firstCopied = firstCopied
        self.lastCopied = lastCopied
        self.isPinned = isPinned
        self.isInStack = isInStack
    }

    /// Short, single-line text used for chips, menus and tooltips.
    public var summary: String {
        let collapsed = text
            .split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return collapsed.isEmpty ? kind.rawValue : collapsed
    }

    /// File entries reference files on disk that may have moved or vanished since.
    public var isAvailable: Bool {
        guard kind == .file, !filePaths.isEmpty else { return true }
        return filePaths.contains { FileManager.default.fileExists(atPath: $0) }
    }
}

/// A named list of pinned entries.
public struct Pinboard: Identifiable, Hashable, Codable, Sendable {
    public let id: Int64
    public var name: String
    public var createdAt: Date
    public var itemCount: Int
    /// Index into the app's color palette, used for the tab's dot. New boards cycle
    /// through `colorCount` colors.
    public var colorIndex: Int
    public static let colorCount = 8

    public init(id: Int64, name: String, createdAt: Date, itemCount: Int, colorIndex: Int) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.itemCount = itemCount
        self.colorIndex = colorIndex
    }
}

/// An application that has contributed entries to the history.
public struct ClipSource: Identifiable, Hashable, Sendable {
    public var id: String { bundleID }
    public let bundleID: String
    public let name: String
    public let itemCount: Int

    public init(bundleID: String, name: String, itemCount: Int) {
        self.bundleID = bundleID
        self.name = name
        self.itemCount = itemCount
    }
}

/// A date range filter for the history list.
public enum DateFilter: String, CaseIterable, Identifiable, Sendable {
    case any
    case today
    case yesterday
    case thisWeek
    case thisMonth

    public var id: String { rawValue }
    public var localizationKey: String { "dateFilter.\(rawValue)" }

    /// Earliest `lastCopied` that still matches, or nil for no limit.
    public func cutoff(now: Date = .now, calendar: Calendar = .current) -> Date? {
        switch self {
        case .any:
            nil
        case .today:
            calendar.startOfDay(for: now)
        case .yesterday:
            calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))
        case .thisWeek:
            calendar.dateInterval(of: .weekOfYear, for: now)?.start
        case .thisMonth:
            calendar.dateInterval(of: .month, for: now)?.start
        }
    }
}
