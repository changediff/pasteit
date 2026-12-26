import AppKit

/// The application an entry was copied from.
public struct ClipboardSource: Hashable, Sendable {
    public let bundleID: String
    public let name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// Turns a pasteboard snapshot into a stored entry, applying the privacy policy.
///
/// The monitor snapshots the pasteboard on the main thread; everything here is pure
/// work on that snapshot and is meant to run off the main thread.
public final class ClipboardCapturePipeline: @unchecked Sendable {
    public enum Outcome: Equatable, Sendable {
        case stored(Int64)
        case skipped(ClipboardSkipReason)
        /// Nothing ClipDeck knows how to store (empty, or only unknown flavors).
        case unreadable
        /// Storing failed; carries the underlying error description.
        case failed(String)
    }

    private let store: ClipStore

    public init(store: ClipStore) {
        self.store = store
    }

    public func process(
        _ snapshot: PasteboardSnapshot?,
        policy: ClipboardPrivacyPolicy,
        source: ClipboardSource?,
        addToStack: Bool,
        isSecureInputActive: Bool
    ) -> Outcome {
        guard let snapshot else { return .unreadable }
        guard let draft = snapshot.resolve() else { return .unreadable }

        if let reason = policy.skipReason(
            for: draft,
            pasteboardTypes: snapshot.types,
            sourceBundleID: source?.bundleID,
            isSecureInputActive: isSecureInputActive
        ) {
            return .skipped(reason)
        }

        do {
            let item = try store.upsert(draft, sourceBundleID: source?.bundleID, sourceName: source?.name)
            if addToStack {
                try store.pushToStack(itemIDs: [item.id])
            }
            return .stored(item.id)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
