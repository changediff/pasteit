import AppKit
import Testing
@testable import PasteItCore

@Suite final class PasteboardTests {
    private let reader = PasteboardReader()

    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: .init("PasteItTests-\(UUID().uuidString)"))
    }

    private func richTextData(_ string: String) throws -> Data {
        try NSAttributedString(string: string).data(
            from: NSRange(location: 0, length: string.count),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }

    // MARK: - Reader

    @Test
    func readsPlainText() {
        let pasteboard = makePasteboard()
        pasteboard.setString("hello world", forType: .string)

        let draft = reader.read(pasteboard)
        #expect(draft?.kind == .text)
        #expect(draft?.text == "hello world")
        #expect(draft?.rtf == nil)
    }

    @Test
    func readsLink() {
        let pasteboard = makePasteboard()
        pasteboard.setString("https://example.com/path?q=1", forType: .string)

        let draft = reader.read(pasteboard)
        #expect(draft?.kind == .link)
        #expect(draft?.link == "https://example.com/path?q=1")
    }

    @Test
    func linkDetection() {
        #expect(PasteboardReader.looksLikeLink("https://example.com"))
        #expect(PasteboardReader.looksLikeLink("mailto:someone@example.com"))
        #expect(!PasteboardReader.looksLikeLink("https://example.com has words"))
        #expect(!PasteboardReader.looksLikeLink("example.com"))
        #expect(!PasteboardReader.looksLikeLink("Note: this is prose"), "a colon does not make it a link")
    }

    @Test
    func detectsRichText() throws {
        let pasteboard = makePasteboard()
        let rtf = try richTextData("styled")
        pasteboard.declareTypes([.string, .rtf], owner: nil)
        pasteboard.setString("styled", forType: .string)
        pasteboard.setData(rtf, forType: .rtf)

        let draft = reader.read(pasteboard)
        #expect(draft?.kind == .richText)
        #expect(draft?.text == "styled")
        #expect(draft?.rtf == rtf)
    }

    @Test
    func prefersFilesOverTheTextPathThatAccompaniesThem() {
        let pasteboard = makePasteboard()
        let url = URL(fileURLWithPath: "/tmp/hello world.txt")
        pasteboard.writeObjects([url as NSURL])
        pasteboard.setString(url.path, forType: .string)

        let draft = reader.read(pasteboard)
        #expect(draft?.kind == .file)
        #expect(draft?.filePaths == ["/tmp/hello world.txt"])
        #expect(draft?.text == "hello world.txt")
    }

    @Test
    func readsColor() {
        let pasteboard = makePasteboard()
        NSColor.red.write(to: pasteboard)  // legacy API, verified below not to publish a color
        #expect(reader.read(pasteboard) == nil, "writeToPasteboard: no longer publishes anything")

        pasteboard.clearContents()
        pasteboard.writeObjects([NSColor.red])
        let draft = reader.read(pasteboard)
        #expect(draft?.kind == .color)
        #expect(draft?.colorHex == "#FF0000")
    }

    @Test
    func readsPNGImage() {
        let pasteboard = makePasteboard()
        let png = TestFixtures.png()
        pasteboard.setData(png, forType: .png)

        let draft = reader.read(pasteboard)
        #expect(draft?.kind == .image)
        #expect(draft?.imageData == png)
    }

    @Test
    func convertsTIFFToPNG() throws {
        let pasteboard = makePasteboard()
        let tiff = try #require(NSImage(data: TestFixtures.png(width: 4, height: 3))?.tiffRepresentation)
        pasteboard.setData(tiff, forType: .tiff)

        let draft = reader.read(pasteboard)
        #expect(draft?.kind == .image)
        let imageData = try #require(draft?.imageData)
        #expect(imageData.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]), "PNG signature")
    }

    @Test
    func prefersRichTextOverAnEmbeddedSnapshotImage() throws {
        let pasteboard = makePasteboard()
        let rtf = try richTextData("cell A1")
        pasteboard.declareTypes([.string, .rtf, .png], owner: nil)
        pasteboard.setString("cell A1", forType: .string)
        pasteboard.setData(rtf, forType: .rtf)
        pasteboard.setData(TestFixtures.png(), forType: .png)

        let draft = reader.read(pasteboard)
        #expect(draft?.kind == .richText)
        #expect(draft?.imageData != nil, "the snapshot is kept so it can still be pasted as an image")
    }

    @Test
    func ignoresEmptyAndWhitespaceOnlyContent() {
        let empty = makePasteboard()
        #expect(reader.read(empty) == nil)

        let blank = makePasteboard()
        blank.setString("  \n ", forType: .string)
        #expect(reader.read(blank) == nil)
    }

    @Test
    func fallsBackToRTFWhenNoPlainStringIsProvided() throws {
        let pasteboard = makePasteboard()
        pasteboard.setData(try richTextData("only rtf"), forType: .rtf)

        let draft = reader.read(pasteboard)
        #expect(draft?.kind == .richText)
        #expect(draft?.text == "only rtf")
    }

    @Test
    func hexColorRoundTrip() {
        #expect(PasteboardReader.color(fromHex: "#00FF7F").map(PasteboardReader.hexString(for:)) == "#00FF7F")
        #expect(PasteboardReader.hexString(for: NSColor(srgbRed: 0, green: 1, blue: 0.5, alpha: 0.5)) == "#00FF8080", "0.5 × 255 rounds to 0x80")
        #expect(PasteboardReader.color(fromHex: "not-a-color") == nil)
    }

    // MARK: - Writer

    private func item(_ kind: ClipKind, text: String, link: String? = nil, rtf: Data? = nil, html: Data? = nil,
                      colorHex: String? = nil, filePaths: [String] = [], imageFile: String? = nil) -> ClipItem {
        ClipItem(id: 1, kind: kind, text: text, link: link, rtf: rtf, html: html, imageFile: imageFile,
                 filePaths: filePaths, colorHex: colorHex, firstCopied: .now, lastCopied: .now)
    }

    @Test
    func writesText() {
        let pasteboard = makePasteboard()
        #expect(PasteboardWriter().write([item(.text, text: "plain")], plainText: false, to: pasteboard))
        #expect(pasteboard.string(forType: .string) == "plain")
    }

    @Test
    func writesRichTextFlavorsAndHonoursPlainText() throws {
        let rtf = try richTextData("styled")
        let rich = item(.richText, text: "styled", rtf: rtf, html: Data("<i>styled</i>".utf8))

        let flavored = makePasteboard()
        #expect(PasteboardWriter().write([rich], plainText: false, to: flavored))
        #expect(flavored.string(forType: .string) == "styled")
        #expect(flavored.data(forType: .rtf) == rtf)
        #expect(flavored.data(forType: .html) == Data("<i>styled</i>".utf8))

        let plain = makePasteboard()
        #expect(PasteboardWriter().write([rich], plainText: true, to: plain))
        #expect(plain.string(forType: .string) == "styled")
        #expect(plain.data(forType: .rtf) == nil)
        #expect(plain.data(forType: .html) == nil)
    }

    @Test
    func writesLinkAsURL() {
        let pasteboard = makePasteboard()
        let link = "https://example.com/a"
        #expect(PasteboardWriter().write([item(.link, text: link, link: link)], plainText: false, to: pasteboard))
        #expect(pasteboard.string(forType: .URL) == link)
        #expect(pasteboard.string(forType: .string) == link, "NSURL also publishes its string form")
    }

    @Test
    func writesColor() {
        let pasteboard = makePasteboard()
        #expect(PasteboardWriter().write([item(.color, text: "#00FF00", colorHex: "#00FF00")], plainText: false, to: pasteboard))
        #expect(PasteboardReader.readColorHex(in: pasteboard) == "#00FF00")
        #expect(pasteboard.string(forType: .string) == "#00FF00")
    }

    @Test
    func writesFiles() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "PasteItTests-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let pasteboard = makePasteboard()
        #expect(PasteboardWriter().write([item(.file, text: file.lastPathComponent, filePaths: [file.path])], plainText: false, to: pasteboard))
        #expect(PasteboardReader.readFileURLs(in: pasteboard) == [file.path])
    }

    @Test
    func writesImageWithTIFFFallback() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "PasteItTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = TestFixtures.png()
        try png.write(to: directory.appending(path: "img-test.png"))

        let pasteboard = makePasteboard()
        let writer = PasteboardWriter(attachmentsDirectory: directory)
        #expect(writer.write([item(.image, text: "", imageFile: "img-test.png")], plainText: false, to: pasteboard))
        #expect(pasteboard.data(forType: .png) == png)
        #expect(pasteboard.data(forType: .tiff) != nil)

        let missing = makePasteboard()
        #expect(!writer.write([item(.image, text: "", imageFile: "missing.png")], plainText: false, to: missing))
    }

    @Test
    func mergesSeveralEntries() {
        let pasteboard = makePasteboard()
        let items = [item(.text, text: "first"), item(.link, text: "https://example.com", link: "https://example.com"), item(.color, text: "#112233", colorHex: "#112233")]
        #expect(PasteboardWriter().write(items, plainText: false, to: pasteboard))
        #expect(pasteboard.string(forType: .string) == "first\nhttps://example.com\n#112233")
    }

    @Test
    func writingNothingFails() {
        let pasteboard = makePasteboard()
        pasteboard.setString("untouched", forType: .string)
        #expect(!PasteboardWriter().write([], plainText: false, to: pasteboard))
        #expect(pasteboard.string(forType: .string) == "untouched")
    }

    // MARK: - Permission

    /// Before macOS 15.4 the system has no setting to deny pasteboard access, so the
    /// bridge behind `PasteboardAccess.isDenied` has nothing to ask there and must say
    /// "not denied" — which is all it is compiled to on an SDK older than macOS 15.4.
    @Test
    func pasteboardAccessIsNotDeniedWhereTheSystemHasNoSetting() {
        guard #unavailable(macOS 15.4) else { return }
        #expect(!PasteboardAccess.isDenied)
    }
}
