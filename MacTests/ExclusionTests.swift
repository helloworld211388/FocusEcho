import Foundation
import Testing
@testable import FocusEcho

private let testApp = AppChoice(name: "邮件", bundle: "com.example.Mail", url: URL(fileURLWithPath: "/Applications/Mail.app"))

@Test func legacyExclusionsPreserveManualEntriesAndAllowRemovingAliases() throws {
    let data = Data(#"{"rules":[],"finish":"锁定屏幕","online":false,"record":true,"useHistory":false,"excluded":"邮件， Mail, mail\nNot Installed, com.example.Other"}"#.utf8)
    var settings = try JSONDecoder().decode(Settings.self, from: data)
    var draft = settings.exclusions
    #expect(draft.includes(testApp))
    #expect(draft.entries.count == 4)
    draft.set(testApp, excluded: false)
    #expect(settings.excludes("邮件", bundle: "com.example.Mail"))
    settings.exclusions = draft
    #expect(!settings.excludes("邮件", bundle: "com.example.Mail"))
    #expect(settings.excludes("not installed", bundle: "x"))
    #expect(settings.excludes("x", bundle: "COM.EXAMPLE.OTHER"))
    #expect(!settings.excludes("not installed 2", bundle: ""))
}

@Test func selectedAppPersistsByBundleAfterMovingOrRenaming() throws {
    var settings = Settings()
    settings.excluded = ""
    settings.exclusions.set(testApp, excluded: true)
    settings.exclusions.set(testApp, excluded: true)
    #expect(settings.exclusions.entries == ["com.example.Mail"])
    let stored = try JSONEncoder().encode(settings)
    let restored = try JSONDecoder().decode(Settings.self, from: stored)
    #expect(restored.excludes("Changed", bundle: "com.example.mail", url: URL(fileURLWithPath: "/other/Changed.app")))
    #expect(!restored.excludes("邮件", bundle: "unrelated"))
}

@Test func excludedFolderUsesPathComponentsAndIncludesFutureApps() throws {
    var settings = Settings()
    settings.excluded = ""
    let folder = URL(fileURLWithPath: "/Applications/Private Stuff/", isDirectory: true)
    settings.exclusions.addFolder(folder)
    settings.exclusions.addFolder(folder)
    let stored = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
    #expect(stored.exclusions.folders.count == 1)
    #expect(stored.excludes("New", bundle: "test", url: folder.appendingPathComponent("New.app")))
    #expect(stored.excludes("Sub", bundle: "test", url: folder.appendingPathComponent("Games/Sub.app")))
    #expect(!stored.excludes("Other", bundle: "test", url: URL(fileURLWithPath: "/Applications/Private Stuff 2/Other.app")))
    #expect(!stored.excludes("Other", bundle: "test", url: folder.appendingPathComponent("../Other.app")))
    #expect(!stored.excludes("Other", bundle: "test"))
}

@MainActor @Test func applyingFolderFilterClearsPendingVisualsAndKeepsAISettings() throws {
    let archive = Archive(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: archive.folder) }
    let model = Workspace(archive: archive)
    let service = AIService(name: "Local", address: "http://localhost:11434", model: "test")
    try model.saveService(service, key: "", makeDefault: true)
    model.includeVisuals = true
    model.settings.exclusions.addFolder(URL(fileURLWithPath: "/Applications/Private"))
    #expect(!model.includeVisuals)
    let restored = Workspace(archive: archive)
    #expect(restored.settings.activeService == service)
    #expect(restored.settings.exclusions.folders == ["/Applications/Private"])
    #expect(restored.settings.excludes("微信", bundle: "example"))
}

@Test func applicationListIncludesBundlesHiddenByFinder() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    var app = root.appendingPathComponent("Browser.app", isDirectory: true)
    try fm.createDirectory(at: app, withIntermediateDirectories: true)
    var flags = URLResourceValues()
    flags.isHidden = true
    try app.setResourceValues(flags)
    #expect(AppChoice.installed(in: [root]).contains { $0.url?.lastPathComponent == "Browser.app" })
}
