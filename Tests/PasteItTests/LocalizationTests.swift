import Foundation
import Testing
@testable import PasteItCore

/// Guards the two `Localizable.strings` files against drift: every key the sources use
/// must exist in both languages, with matching format placeholders.
@Suite final class LocalizationTests {
    private let root = URL(fileURLWithPath: #filePath)  // …/Tests/PasteItTests/LocalizationTests.swift
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func strings(for language: String) throws -> [String: String] {
        let url = root.appending(path: "Resources/\(language).lproj/Localizable.strings")
        let data = try Data(contentsOf: url)
        return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }

    private func usedKeys() throws -> Set<String> {
        let pattern = #"((?:settings|panel|card|action|kind|alert|hotkey|menu|status|time|source|pinboard|editor|stack|dateFilter|retention|limit|pause|pasteDestination|permission|shortcut)\.[A-Za-z0-9_.]+)""#
        let regex = try NSRegularExpression(pattern: pattern)
        var keys = Set<String>()
        let enumerator = try #require(FileManager.default.enumerator(at: root.appending(path: "Sources"), includingPropertiesForKeys: nil))
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let source = try String(contentsOf: url, encoding: .utf8)
            for match in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                keys.insert(String(source[Range(match.range(at: 1), in: source)!]))
            }
        }
        // Keys assembled from enums rather than written out.
        // SF Symbol names that merely look like keys.
        keys.subtract(["pause.circle", "stack.3d.up"])
        keys.formUnion(ClipKind.allCases.map(\.localizationKey))
        keys.formUnion(DateFilter.allCases.map(\.localizationKey))
        keys.formUnion(HistoryRetention.allCases.map(\.localizationKey))
        keys.formUnion(HistoryLimit.allCases.map(\.localizationKey))
        keys.formUnion(PauseDuration.allCases.map(\.localizationKey))
        keys.formUnion(PasteDestination.allCases.map(\.localizationKey))
        keys.formUnion(HotKeyAction.allCases.map(\.localizationKey))
        return keys
    }

    /// Both catalogs must contain exactly the keys the sources use: nothing missing, nothing stale.
    @Test
    func stringCatalogsMatchTheKeysUsedInSources() throws {
        let used = try usedKeys()
        #expect(!used.isEmpty)
        for language in ["zh-Hans", "en"] {
            let table = try strings(for: language)
            #expect(Set(table.keys).symmetricDifference(used) == [], Comment(rawValue: "\(language) catalog differs from the keys in use"))
            for (key, value) in table {
                #expect(!value.trimmingCharacters(in: .whitespaces).isEmpty, Comment(rawValue: "\(language): \(key) is blank"))
            }
        }
    }

    @Test
    func languagesHaveIdenticalKeysAndMatchingPlaceholders() throws {
        let chinese = try strings(for: "zh-Hans")
        let english = try strings(for: "en")
        #expect(Set(chinese.keys) == Set(english.keys))

        let placeholder = try NSRegularExpression(pattern: #"%\d*\$?(?:ld|d|%|@)"#)
        for (key, value) in chinese {
            func specifiers(_ text: String) -> [String] {
                placeholder.matches(in: text, range: NSRange(text.startIndex..., in: text))
                    .map { String(text[Range($0.range, in: text)!]) }
                    .sorted()
            }
            #expect(specifiers(value) == specifiers(english[key] ?? ""), Comment(rawValue: "placeholders differ for \(key)"))
        }
    }
}
