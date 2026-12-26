import AppKit
import XCTest
@testable import ClipDeckCore

final class PasteboardTests: XCTestCase {
    private let reader = PasteboardReader()

    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: .init("ClipDeckTests-\(UUID().uuidString)"))
    }

    private func richTextData(_ string: String) throws -> Data {
        try NSAttributedString(string: string).data(
            from: NSRange(location: 0, length: string.count),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
    }

    // MARK: - Reader

    func testReadsPlainText() {
        let pasteboard = makePasteboard()
        pasteboard.setString("hello world", forType: .string)

        let draft = reader.read(pasteboard)
        XCTAssertEqual(draft?.kind, .text)
        XCTAssertEqual(draft?.text, "hello world")
        XCTAssertNil(draft?.rtf)
    }

    func testReadsLink() {
        let pasteboard = makePasteboard()
        pasteboard.setString("https://example.com/path?q=1", forType: .string)

        let draft = reader.read(pasteboard)
        XCTAssertEqual(draft?.kind, .link)
        XCTAssertEqual(draft?.link, "https://example.com/path?q=1")
    }

    func testLinkDetection() {
        XCTAssertTrue(PasteboardReader.looksLikeLink("https://example.com"))
        XCTAssertTrue(PasteboardReader.looksLikeLink("mailto:someone@example.com"))
        XCTAssertFalse(PasteboardReader.looksLikeLink("https://example.com has words"))
        XCTAssertFalse(PasteboardReader.looksLikeLink("example.com"))
        XCTAssertFalse(PasteboardReader.looksLikeLink("Note: this is prose"), "a colon does not make it a link")
    }

    func testDetectsRichText() throws {
        let pasteboard = makePasteboard()
        let rtf = try richTextData("styled")
        pasteboard.declareTypes([.string, .rtf], owner: nil)
        pasteboard.setString("styled", forType: .string)
        pasteboard.setData(rtf, forType: .rtf)

        let draft = reader.read(pasteboard)
        XCTAssertEqual(draft?.kind, .richText)
        XCTAssertEqual(draft?.text, "styled")
        XCTAssertEqual(draft?.rtf, rtf)
    }

    func testPrefersFilesOverTheTextPathThatAccompaniesThem() {
        let pasteboard = makePasteboard()
        let url = URL(fileURLWithPath: "/tmp/hello world.txt")
        pasteboard.writeObjects([url as NSURL])
        pasteboard.setString(url.path, forType: .string)

        let draft = reader.read(pasteboard)
        XCTAssertEqual(draft?.kind, .file)
        XCTAssertEqual(draft?.filePaths, ["/tmp/hello world.txt"])
        XCTAssertEqual(draft?.text, "hello world.txt")
    }

    func testReadsColor() {
        let pasteboard = makePasteboard()
        NSColor.red.write(to: pasteboard)  // legacy API, verified below not to publish a color
        XCTAssertNil(reader.read(pasteboard), "writeToPasteboard: no longer publishes anything")

        pasteboard.clearContents()
        pasteboard.writeObjects([NSColor.red])
        let draft = reader.read(pasteboard)
        XCTAssertEqual(draft?.kind, .color)
        XCTAssertEqual(draft?.colorHex, "#FF0000")
    }

    func testReadsPNGImage() {
        let pasteboard = makePasteboard()
        let png = TestFixtures.png()
        pasteboard.setData(png, forType: .png)

        let draft = reader.read(pasteboard)
        XCTAssertEqual(draft?.kind, .image)
        XCTAssertEqual(draft?.imageData, png)
    }

    func testConvertsTIFFToPNG() throws {
        let pasteboard = makePasteboard()
        let tiff = try XCTUnwrap(NSImage(data: TestFixtures.png(width: 4, height: 3))?.tiffRepresentation)
        pasteboard.setData(tiff, forType: .tiff)

        let draft = reader.read(pasteboard)
        XCTAssertEqual(draft?.kind, .image)
        XCTAssertEqual(try XCTUnwrap(draft?.imageData).prefix(4), Data([0x89, 0x50, 0x4E, 0x47]), "PNG signature")
    }

    func testPrefersRichTextOverAnEmbeddedSnapshotImage() throws {
        let pasteboard = makePasteboard()
        let rtf = try richTextData("cell A1")
        pasteboard.declareTypes([.string, .rtf, .png], owner: nil)
        pasteboard.setString("cell A1", forType: .string)
        pasteboard.setData(rtf, forType: .rtf)
        pasteboard.setData(TestFixtures.png(), forType: .png)

        let draft = reader.read(pasteboard)
        XCTAssertEqual(draft?.kind, .richText)
        XCTAssertNotNil(draft?.imageData, "the snapshot is kept so it can still be pasted as an image")
    }

    func testIgnoresEmptyAndWhitespaceOnlyContent() {
        let empty = makePasteboard()
        XCTAssertNil(reader.read(empty))

        let blank = makePasteboard()
        blank.setString("  \n ", forType: .string)
        XCTAssertNil(reader.read(blank))
    }

    func testFallsBackToRTFWhenNoPlainStringIsProvided() throws {
        let pasteboard = makePasteboard()
        pasteboard.setData(try richTextData("only rtf"), forType: .rtf)

        let draft = reader.read(pasteboard)
        XCTAssertEqual(draft?.kind, .richText)
        XCTAssertEqual(draft?.text, "only rtf")
    }

    func testHexColorRoundTrip() {
        XCTAssertEqual(PasteboardReader.color(fromHex: "#00FF7F").map(PasteboardReader.hexString(for:)), "#00FF7F")
        XCTAssertEqual(PasteboardReader.hexString(for: NSColor(srgbRed: 0, green: 1, blue: 0.5, alpha: 0.5)), "#00FF8080", "0.5 × 255 rounds to 0x80")
        XCTAssertNil(PasteboardReader.color(fromHex: "not-a-color"))
    }

    // MARK: - Writer

    private func item(_ kind: ClipKind, text: String, link: String? = nil, rtf: Data? = nil, html: Data? = nil,
                      colorHex: String? = nil, filePaths: [String] = [], imageFile: String? = nil) -> ClipItem {
        ClipItem(id: 1, kind: kind, text: text, link: link, rtf: rtf, html: html, imageFile: imageFile,
                 filePaths: filePaths, colorHex: colorHex, firstCopied: .now, lastCopied: .now)
    }

    func testWritesText() {
        let pasteboard = makePasteboard()
        XCTAssertTrue(PasteboardWriter().write([item(.text, text: "plain")], plainText: false, to: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .string), "plain")
    }

    func testWritesRichTextFlavorsAndHonoursPlainText() throws {
        let rtf = try richTextData("styled")
        let rich = item(.richText, text: "styled", rtf: rtf, html: Data("<i>styled</i>".utf8))

        let flavored = makePasteboard()
        XCTAssertTrue(PasteboardWriter().write([rich], plainText: false, to: flavored))
        XCTAssertEqual(flavored.string(forType: .string), "styled")
        XCTAssertEqual(flavored.data(forType: .rtf), rtf)
        XCTAssertEqual(flavored.data(forType: .html), Data("<i>styled</i>".utf8))

        let plain = makePasteboard()
        XCTAssertTrue(PasteboardWriter().write([rich], plainText: true, to: plain))
        XCTAssertEqual(plain.string(forType: .string), "styled")
        XCTAssertNil(plain.data(forType: .rtf))
        XCTAssertNil(plain.data(forType: .html))
    }

    func testWritesLinkAsURL() {
        let pasteboard = makePasteboard()
        let link = "https://example.com/a"
        XCTAssertTrue(PasteboardWriter().write([item(.link, text: link, link: link)], plainText: false, to: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .URL), link)
        XCTAssertEqual(pasteboard.string(forType: .string), link, "NSURL also publishes its string form")
    }

    func testWritesColor() {
        let pasteboard = makePasteboard()
        XCTAssertTrue(PasteboardWriter().write([item(.color, text: "#00FF00", colorHex: "#00FF00")], plainText: false, to: pasteboard))
        XCTAssertEqual(PasteboardReader.readColorHex(in: pasteboard), "#00FF00")
        XCTAssertEqual(pasteboard.string(forType: .string), "#00FF00")
    }

    func testWritesFiles() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "ClipDeckTests-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let pasteboard = makePasteboard()
        XCTAssertTrue(PasteboardWriter().write([item(.file, text: file.lastPathComponent, filePaths: [file.path])], plainText: false, to: pasteboard))
        XCTAssertEqual(PasteboardReader.readFileURLs(in: pasteboard), [file.path])
    }

    func testWritesImageWithTIFFFallback() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "ClipDeckTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = TestFixtures.png()
        try png.write(to: directory.appending(path: "img-test.png"))

        let pasteboard = makePasteboard()
        let writer = PasteboardWriter(attachmentsDirectory: directory)
        XCTAssertTrue(writer.write([item(.image, text: "", imageFile: "img-test.png")], plainText: false, to: pasteboard))
        XCTAssertEqual(pasteboard.data(forType: .png), png)
        XCTAssertNotNil(pasteboard.data(forType: .tiff))

        let missing = makePasteboard()
        XCTAssertFalse(writer.write([item(.image, text: "", imageFile: "missing.png")], plainText: false, to: missing))
    }

    func testMergesSeveralEntries() {
        let pasteboard = makePasteboard()
        let items = [item(.text, text: "first"), item(.link, text: "https://example.com", link: "https://example.com"), item(.color, text: "#112233", colorHex: "#112233")]
        XCTAssertTrue(PasteboardWriter().write(items, plainText: false, to: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .string), "first\nhttps://example.com\n#112233")
    }

    func testWritingNothingFails() {
        let pasteboard = makePasteboard()
        pasteboard.setString("untouched", forType: .string)
        XCTAssertFalse(PasteboardWriter().write([], plainText: false, to: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .string), "untouched")
    }
}
