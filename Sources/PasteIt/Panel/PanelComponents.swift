import AppKit
import PasteItCore
import SwiftUI

/// One entry: a square card with a colored header (type, time, source app icon),
/// a preview of the content and a metadata footer.
struct ClipCardView: View {
    let item: ClipItem
    let index: Int
    let isCurrent: Bool
    let isInSelection: Bool
    let size: CGFloat

    @Environment(\.clipStore) private var store
    @State private var thumbnail: NSImage?
    @State private var dimensions: String?

    var body: some View {
        VStack(spacing: 0) {
            CardHeader(item: item)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            CardFooter(detail: footerDetail, command: index < 9 ? index + 1 : nil)
        }
        .frame(width: size, height: size)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: PanelLayout.cardCornerRadius, style: .continuous))
        .padding(PanelLayout.selectionGap)
        .overlay { selectionOutline }
        .opacity(item.isAvailable ? 1 : 0.55)
        .task(id: item.id) { await load() }
    }

    /// A solid outline on the current card, a fainter one on the rest of a multi-selection.
    @ViewBuilder
    private var selectionOutline: some View {
        let shape = RoundedRectangle(cornerRadius: PanelLayout.cardCornerRadius + PanelLayout.selectionGap, style: .continuous)
        if isCurrent {
            shape.strokeBorder(Color.accentColor, lineWidth: 3)
        } else if isInSelection {
            shape.strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1.5)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch item.kind {
        case .image:
            if let thumbnail {
                ImagePreview(image: thumbnail)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .file:
            FilePreview(item: item)
        case .color:
            ColorPreview(hex: item.colorHex ?? item.text)
        case .text, .richText, .link:
            TextPreview(text: item.text)
        }
    }

    private var footerDetail: String {
        switch item.kind {
        case .text, .richText, .link:
            return LF("card.characterCount", item.text.count)
        case .image:
            return dimensions ?? ""
        case .file:
            guard item.isAvailable else { return L("panel.fileMissing") }
            return item.filePaths.first.flatMap { Self.fileSize(path: $0) } ?? ""
        case .color:
            return ""
        }
    }

    private static func fileSize(path: String) -> String? {
        guard let size = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    private func load() async {
        guard item.kind == .image, let url = store?.imageURL(for: item), thumbnail == nil else { return }
        let loaded = await Task.detached(priority: .userInitiated) { () -> (NSImage, String)? in
            guard let image = ThumbnailProvider.shared.thumbnail(for: url, maxPixelSize: 700) else { return nil }
            return (image, ThumbnailProvider.shared.dimensions(for: url))
        }.value
        if let loaded {
            thumbnail = loaded.0
            dimensions = loaded.1
        }
    }
}

// MARK: - Header

private struct CardHeader: View {
    let item: ClipItem

    private var tint: NSColor { AppIconProvider.shared.headerColor(forBundleID: item.sourceBundleID) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(typeLabel).lineLimit(1)
                    if item.isInStack {
                        Image(systemName: "square.stack.3d.up").font(.system(size: 10, weight: .semibold))
                    }
                    if item.isPinned {
                        Image(systemName: "pin.fill").font(.system(size: 10, weight: .semibold))
                    }
                }
                .font(.system(size: 13, weight: .bold))
                Text(RelativeTime.string(from: item.lastCopied))
                    .font(.system(size: 11))
                    .opacity(0.85)
            }
            .padding(.leading, 12)
            Spacer(minLength: 2)
            // Drawn a little larger than the header so the glyph fills its full height.
            Image(nsImage: AppIconProvider.shared.icon(forBundleID: item.sourceBundleID))
                .resizable()
                .frame(width: PanelLayout.cardHeaderHeight + 10, height: PanelLayout.cardHeaderHeight + 10)
        }
        .frame(height: PanelLayout.cardHeaderHeight)
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: tint))
        .foregroundStyle(AppIconProvider.isLight(tint) ? Color.black : Color.white)
        .clipped()
        .help(LF("card.sourceTooltip", item.sourceName ?? L("source.unknown"),
                  item.lastCopied.formatted(date: .abbreviated, time: .shortened)))
    }

    private var typeLabel: String {
        switch item.kind {
        case .file where item.filePaths.count > 1: LF("kind.fileCount", item.filePaths.count)
        default: L(item.kind.localizationKey)
        }
    }
}

// MARK: - Previews

private struct TextPreview: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .lineSpacing(3)
            .lineLimit(10)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 12)
            .padding(.top, 10)
    }
}

private struct ImagePreview: View {
    let image: NSImage

    var body: some View {
        ZStack {
            Checkerboard()
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .padding(2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .padding(.horizontal, 10)
        .padding(.top, 8)
    }
}

/// The transparency grid image editors use, so transparent areas read as transparent.
private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let tile: CGFloat = 10
            for row in 0...Int(size.height / tile) {
                for column in 0...Int(size.width / tile) {
                    let x = CGFloat(column) * tile
                    let y = CGFloat(row) * tile
                    let rect = CGRect(x: x, y: y, width: min(tile, size.width - x), height: min(tile, size.height - y))
                    context.fill(Path(rect), with: .color((row + column).isMultiple(of: 2) ? Color.primary.opacity(0.16) : Color.primary.opacity(0.07)))
                }
            }
        }
    }
}

private struct FilePreview: View {
    let item: ClipItem

    private var icon: NSImage {
        guard let path = item.filePaths.first else { return AppIconProvider.shared.icon(forBundleID: nil) }
        return ThumbnailProvider.shared.fileIcon(for: path)
    }

    private var caption: String {
        guard item.isAvailable else { return L("panel.fileMissing") }
        guard let path = item.filePaths.first else { return "" }
        if item.filePaths.count > 1 { return "+" + String(item.filePaths.count - 1) }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    var body: some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            Image(nsImage: icon)
                .resizable()
                .frame(width: 96, height: 96)
            Text(caption)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
    }
}

private struct ColorPreview: View {
    let hex: String

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color(nsColor: PasteboardReader.color(fromHex: hex) ?? .black))
                .frame(width: 48, height: 48)
                .overlay { Circle().strokeBorder(Color.primary.opacity(0.15)) }
            Text(hex)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Footer

private struct CardFooter: View {
    let detail: String
    let command: Int?

    var body: some View {
        HStack(spacing: 6) {
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let command {
                Text("⌘\(command)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1) }
                    .help(LF("card.shortcutHint", command))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: PanelLayout.cardFooterHeight)
    }
}

// MARK: - Row cell

@MainActor
struct CardCell: View {
    let item: ClipItem
    let index: Int
    let model: PanelModel

    var body: some View {
        ClipCardView(
            item: item, index: index,
            isCurrent: model.currentID == item.id, isInSelection: model.selectedIDs.contains(item.id),
            size: model.cardSize
        )
            .onTapGesture { model.click(item, extend: NSEvent.modifierFlags.contains(.command)) }
            .onTapGesture(count: 2) {
                model.click(item, extend: false)
                model.primaryAction()
            }
            .onAppear {
                // Fetch the next page just before the end of the row is reached.
                if index >= model.items.count - 3 { model.loadMore() }
            }
            .contextMenu { CardContextMenu(item: item, model: model) }
            .help(L("card.hint"))
    }
}

@MainActor
private struct CardContextMenu: View {
    let item: ClipItem
    let model: PanelModel

    var body: some View {
        // The macOS 13 SDK takes at most ten views in one builder block; a Group is
        // invisible in a menu.
        Group {
            Button("action.paste") { select(); model.primaryAction() }
            Button("action.copy") { select(); model.copySelection() }
            Button("action.pasteAsPlainText") { select(); model.pasteAsPlainText() }
            Button("action.copyAsPlainText") { select(); model.copyAsPlainText() }
        }
        Divider()
        if item.kind.isTextual {
            Button("action.edit") { select(); model.editCurrent() }
        }
        pinningItems
        Divider()
        openingItems
        Divider()
        Button("action.delete", role: .destructive) { model.delete(item) }
    }

    private func select() { model.click(item, extend: false) }

    @ViewBuilder
    private var pinningItems: some View {
        Menu("action.pinTo") {
            ForEach(model.pinboards) { board in
                Button(board.name) { model.pin([item], to: board.id) }
            }
            Divider()
            Button("action.newPinboard") { model.beginCreatePinboard() }
        }
        if item.isPinned {
            Button("action.unpin") { model.unpin([item]) }
        }
        if item.isInStack {
            Button("action.removeFromStack") { model.removeFromStack([item]) }
        } else {
            Button("action.addToStack") { model.addToStack([item]) }
        }
    }

    @ViewBuilder
    private var openingItems: some View {
        if model.canOpen(item) {
            Button("action.open") { model.open(item) }
        }
        Button("action.quickLook") { model.quickLook(item) }
        if item.kind == .file || item.kind == .image {
            Button("action.revealInFinder") { model.revealInFinder(item) }
        }
        Button("action.share") { model.share(item) }
        if item.kind == .color {
            Button("action.copyHex") { model.copyHex(item) }
        }
    }
}
