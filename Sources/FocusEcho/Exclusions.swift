import AppKit

struct AppChoice: Identifiable, Hashable {
    let name: String
    let bundle: String
    let url: URL?
    var rule: String { bundle.isEmpty ? name : bundle }
    var id: String { rule.lowercased() }
    private var aliases: [String] {
        [name, bundle, url?.deletingPathExtension().lastPathComponent ?? ""].filter { !$0.isEmpty }
    }

    func covers(_ entry: String) -> Bool {
        aliases.contains { $0.caseInsensitiveCompare(entry) == .orderedSame }
    }

    static func application(at url: URL) -> AppChoice? {
        guard url.pathExtension.lowercased() == "app" else { return nil }
        var title = FileManager.default.displayName(atPath: url.path)
        if title.lowercased().hasSuffix(".app") { title.removeLast(4) }
        return AppChoice(name: title, bundle: Bundle(url: url)?.bundleIdentifier ?? "", url: url)
    }

    @MainActor static func running() -> [AppChoice] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let name = app.localizedName,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
            return AppChoice(name: name, bundle: app.bundleIdentifier ?? "", url: app.bundleURL)
        }
    }

    static func installed() -> [AppChoice] {
        installed(in: [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/System/Applications"),
                     FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")])
    }

    static func installed(in roots: [URL]) -> [AppChoice] {
        let fm = FileManager.default
        var apps = [AppChoice]()
        for root in roots {
            guard let files = fm.enumerator(at: root, includingPropertiesForKeys: nil,
                                            options: [.skipsPackageDescendants]) else { continue }
            for case let url as URL in files {
                // macOS marks some application links (including Safari) as Finder-hidden.
                if url.lastPathComponent.hasPrefix(".") { files.skipDescendants(); continue }
                if files.level >= 3 { files.skipDescendants() }
                if let app = application(at: url), app.bundle != Bundle.main.bundleIdentifier { apps.append(app) }
            }
        }
        return apps
    }

    static func unique(_ applications: [AppChoice]) -> [AppChoice] {
        var seen = Set<String>()
        return applications.filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct Exclusions: Equatable {
    var text: String
    var folders: [String]

    var entries: [String] {
        var seen = Set<String>()
        return text.components(separatedBy: CharacterSet(charactersIn: ",，\n"))
            .map(\.trimmed).filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    func includes(_ app: AppChoice) -> Bool { entries.contains(where: app.covers) }

    mutating func set(_ app: AppChoice, excluded: Bool) {
        var list = entries
        if excluded {
            if !list.contains(where: { $0.caseInsensitiveCompare(app.rule) == .orderedSame }) { list.append(app.rule) }
        } else {
            list.removeAll(where: app.covers)
        }
        text = list.joined(separator: ", ")
    }

    mutating func addFolder(_ url: URL) {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        if !folders.contains(path) { folders.append(path) }
    }

    func containsInFolder(_ url: URL?) -> Bool {
        guard !folders.isEmpty, let url else { return false }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return folders.contains { path == $0 || path.hasPrefix($0 == "/" ? "/" : $0 + "/") }
    }
}

extension Settings {
    var exclusions: Exclusions {
        get { Exclusions(text: excluded, folders: excludedFolders ?? []) }
        set {
            excluded = newValue.text
            excludedFolders = newValue.folders.isEmpty ? nil : newValue.folders
        }
    }

    func excludes(_ app: String, bundle: String, url: URL? = nil) -> Bool {
        let rules = exclusions
        return rules.includes(AppChoice(name: app, bundle: bundle, url: url)) || rules.containsInFolder(url)
    }
}
