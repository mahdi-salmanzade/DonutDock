import Foundation
import Testing
@testable import DonutDock

private let support = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Support").standardizedFileURL
private let languages = (try? FileManager.default.contentsOfDirectory(atPath: support.appending(path: "Languages").path))?.filter { $0.hasSuffix(".lproj") }.sorted() ?? []

private func texts(_ file: String, in language: String) throws -> [String: String] {
    let data = try Data(contentsOf: support.appending(path: "Languages/\(language)/\(file).strings"))
    return try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
}

/// What's filled in while the app runs, and what's bold or a link. The words around it are up to the language.
private func parts(of text: String) throws -> [String] {
    let styled = try AttributedString(markdown: text)
    let bold = styled.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.count
    #expect(!String(styled.characters).contains("**"), "The bold doesn't work in: \(text)")
    return text.matches(of: /%(@|lld)/).map { String($0.output.0) } + ["bold: \(bold)", "links: \(styled.runs.filter { $0.link != nil }.count)"]
}

@Test func englishListsWhatTheAppSays() throws {
    #expect(languages.count >= 13 && languages.contains("en.lproj"))
    for (key, text) in try texts("Localizable", in: "en.lproj") where key != "app.open" { #expect(key == text) }
    let info = try #require(NSDictionary(contentsOf: support.appending(path: "Info.plist")) as? [String: Any])
    let questions = info.filter { $0.key.hasSuffix("UsageDescription") } as? [String: String]
    #expect(try texts("InfoPlist", in: "en.lproj") == questions)
}

@Test(arguments: languages) func translatesEverything(into language: String) throws {
    for file in ["Localizable", "InfoPlist"] {
        let english = try texts(file, in: "en.lproj"), translated = try texts(file, in: language)
        #expect(Set(translated.keys) == Set(english.keys))
        for (key, text) in translated {
            #expect(!text.trimmingCharacters(in: .whitespaces).isEmpty, "\(key)")
            #expect(try parts(of: text) == parts(of: english[key] ?? ""), "\(key)")
        }
    }
}
