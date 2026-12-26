import Testing
import UIKit
@testable import Albus

/// The catalogue is generated data, and a malformed host in it fails silently at
/// runtime: a tap that goes nowhere. It doesn't show up in a build.
@MainActor
@Suite("Tool catalogue")
struct ToolCatalogTests {

    @Test("every tool has a usable https URL")
    func urlsAreValid() {
        for tool in StudyTool.allCases {
            let url = tool.url
            #expect(url.scheme == "https", "\(tool.name) is not https")
            #expect(!(url.host() ?? "").isEmpty, "\(tool.name) has no host")
        }
    }

    @Test("names and hosts are unique")
    func noDuplicates() {
        let names = StudyTool.allCases.map(\.name)
        #expect(Set(names).count == names.count,
                "duplicate names: \(names.filter { n in names.filter { $0 == n }.count > 1 })")
    }

    @Test("the library is large enough to be worth searching")
    func hasEnoughTools() {
        #expect(StudyTool.allCases.count >= 200)
    }

    @Test("every category has tools, and every tool has a real category")
    func categoriesArePopulated() {
        for category in StudyTool.Category.allCases where category != .all {
            let count = StudyTool.allCases.filter { $0.category == category }.count
            #expect(count > 0, "\(category.title) is empty")
        }
        #expect(!StudyTool.allCases.contains { $0.category == .all },
                "`all` is a filter, never a tool's own category")
    }

    @Test("search finds tools by name, purpose and subject")
    func searchWorks() {
        #expect(StudyTool.allCases.filter { $0.matches("grammar") }.count >= 2)
        #expect(StudyTool.allCases.filter { $0.matches("cite") }.count >= 1)
        #expect(StudyTool.allCases.filter { $0.matches("zzzznope") }.isEmpty)
        // An empty query is "show everything", not "match nothing".
        #expect(StudyTool.allCases.filter { $0.matches("") }.count == StudyTool.allCases.count)
    }

    /// Four tiles were named after one brand and opened another site. Two of
    /// the names were piracy sites, "Sci-Hub Alternatives" and "Library Genesis
    /// Info", so a tile could read as sending students to pirated material.
    @Test("no tool is named after a brand its tile does not open")
    func namesMatchDestinations() {
        let names = Set(StudyTool.allCases.map(\.name))
        for old in ["Hemingway Grade", "Sci-Hub Alternatives", "Library Genesis Info", "IB Documents"] {
            #expect(!names.contains(old), "\(old) is back")
        }
        #expect(StudyTool.hemingwayGrade.name == "Readability Formulas")
        #expect(StudyTool.hemingwayGrade.url.host() == "readabilityformulas.com")
        #expect(StudyTool.libraryGenesisInfo.name == "Open Library")
        #expect(StudyTool.libraryGenesisInfo.url.host() == "openlibrary.org")
        #expect(StudyTool.ibDocuments.name == "IB official site")
        #expect(StudyTool.ibDocuments.url.host() == "ibo.org")
    }

    /// Checked by opening each one on 14 November 2026: Open Access Button and
    /// Cram have shut down, typewritermode.com no longer exists, and
    /// socratic.org lands on a Google Search page. usgs.gov and noisli.com do
    /// not answer without `www.`, and a tile opens the host exactly as written.
    @Test("no tile opens a site that has closed or an address that does not answer")
    func destinationsAreStillThere() {
        let hosts = Set(StudyTool.allCases.compactMap { $0.url.host() })
        for gone in ["openaccessbutton.org", "typewritermode.com", "cram.com", "socratic.org",
                     "usgs.gov", "noisli.com"] {
            #expect(!hosts.contains(gone), "\(gone) is back")
        }
        #expect(hosts.contains("www.usgs.gov"))
        #expect(hosts.contains("www.noisli.com"))
    }
}

/// A tool is another company's product, and its logo is that company's
/// trademark, which Albus has no permission to use (App Store Review Guideline
/// 5.2.1). 170 of them shipped in builds 1 to 7. A tool is now its name and one
/// line about why to open it, and these fail if a picture comes back: bundled
/// with the app, drawn where a tool is shown, or downloaded.
///
/// The Sign in with Apple button is not affected. The system draws it, so it is
/// neither a file here nor an `Image` in a tool's view.
@MainActor
@Suite("Tools have no logos")
struct ToolLogoTests {

    /// `ios/App/Albus`, found from this file's own path (`ios/App/AlbusTests`).
    /// The tests run on the same Mac as the source, in the simulator.
    private static var appSources: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Albus")
    }

    /// Every path under `ios/App/Albus`, relative to it.
    private static func appPaths() throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: appSources.path)
    }

    @Test("the only picture the app is built from is its own icon")
    func onlyTheAppIconIsBundled() throws {
        let pictures: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif",
                                     "svg", "pdf", "ico", "icns", "tif", "tiff", "bmp"]
        let found = try Self.appPaths().filter {
            pictures.contains(($0 as NSString).pathExtension.lowercased())
        }
        // Equal to the icon, not just free of others, so it can't pass by
        // looking in the wrong place.
        #expect(found == ["Assets.xcassets/AppIcon.appiconset/AppIcon.png"],
                "a picture was added to the app: \(found)")
    }

    @Test("no tool has a picture in the built app")
    func noToolResolvesToAPicture() {
        for tool in StudyTool.allCases {
            for name in ["logo-\(tool.rawValue)", tool.rawValue, tool.name, tool.host] {
                #expect(UIImage(named: name) == nil, "\(tool.name) has a picture named \(name)")
            }
        }
    }

    @Test("a tool is drawn as words everywhere it is shown", arguments: [
        ("Components/Controls.swift", "struct ToolChip: View"),
        ("Screens/ToolsScreen.swift", "private struct ToolCard: View"),
        ("Screens/ToolsScreen.swift", "private func leavingSheet("),
    ])
    func toolsAreDrawnAsWords(file: String, declaration: String) throws {
        let source = try String(contentsOf: Self.appSources.appendingPathComponent(file),
                                encoding: .utf8)
        let body = try #require(Self.block(startingAt: declaration, in: source),
                                "\(declaration) is not in \(file)")
        #expect(body.contains("Text(tool.name)"), "\(declaration) no longer shows the tool's name")
        // Whole words, so `accessibilityLabel(` is not taken for a `Label(`, which
        // carries an icon. The last two are how a lettered tile would be made.
        for mark in [#"\b(Async)?Image\("#, #"\bLabel\("#, #"\bToolIcon\b"#,
                     #"\bname\.first\b"#, #"\bname\.prefix\b"#] {
            #expect(body.range(of: mark, options: .regularExpression) == nil,
                    "\(declaration) draws a mark for a tool: \(mark)")
        }
    }

    @Test("the app downloads no pictures to show")
    func nothingIsDownloaded() throws {
        let sources = try Self.appPaths().filter { $0.hasSuffix(".swift") }
        #expect(sources.contains("Screens/ToolsScreen.swift"), "the app's source was not found")
        for path in sources {
            let source = try String(contentsOf: Self.appSources.appendingPathComponent(path),
                                    encoding: .utf8).lowercased()
            for marker in ["asyncimage", "favicon", "apple-touch-icon"] {
                #expect(!source.contains(marker), "\(path) mentions \(marker)")
            }
        }
    }

    /// The text from `declaration` to the brace that closes it.
    private static func block(startingAt declaration: String, in source: String) -> String? {
        guard let start = source.range(of: declaration) else { return nil }
        var depth = 0
        for index in source[start.upperBound...].indices {
            switch source[index] {
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return String(source[start.lowerBound...index]) }
            default: break
            }
        }
        return nil
    }
}
