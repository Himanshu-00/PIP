import AppKit

/// Standing rules in plain English: "always move invoices from Downloads to
/// Finance/Invoices". Pip's `add_rule` tool writes them; every finished
/// download is checked against them before FileTidy's suggestion, and a
/// match is moved through `UndoLog` with an Undo row in the notch.
///
/// Kept in `rules.json` in Application Support — readable by hand, a
/// handful at most. One rule per file: two matches and none is used.
/// Design notes: Docs/history/Sensors.md (FileRules).
@MainActor
final class FileRules: ObservableObject {

    struct Rule: Codable, Equatable {
        var id = UUID()
        /// Pip's kind for the file (`Kinds`, normalised): "invoice".
        var kind: String?
        /// Part of the file name, lowercased.
        var nameContains: String?
        /// The extension without the dot, lowercased.
        var fileExtension: String?
        /// The site it came from (`kMDItemWhereFroms`), "moodle.example.edu".
        var site: String?
        /// Where it goes: a folder inside the home folder.
        var folder: String
        var created = Date()

        var needsKind: Bool { kind != nil }
    }

    /// The last file a rule moved, for the notch's Undo.
    struct Done: Equatable {
        let original: URL
        let now: URL
        let undoID: UUID?
    }

    @Published private(set) var done: Done?

    /// Rules at most: a handful, not a filing system.
    static let most = 10
    /// Installers and disk images: opened once, maybe in use right now.
    private static let neverMoved: Set<String> = ["dmg", "pkg", "mpkg", "iso", "app"]
    private static let partial: Set<String> = ["crdownload", "download", "part", "partial", "tmp", "temp",
                                               "opdownload", "!ut"]

    private let extractor = TextExtractor()

    // MARK: - Stored rules

    private static var file: URL { AppFolders.support.appendingPathComponent("rules.json") }

    static func load() -> [Rule] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([Rule].self, from: data)) ?? []
    }

    static func save(_ rules: [Rule]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(rules) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    /// "invoices from Downloads go to Finance/Invoices".
    static func sentence(_ rule: Rule) -> String {
        var what: String
        if let kind = rule.kind {
            what = kind.hasSuffix("s") ? kind : kind + "s"
            if let ext = rule.fileExtension { what = ext.uppercased() + " " + what }
        } else if let ext = rule.fileExtension {
            what = ext.uppercased() + " files"
        } else {
            what = "files"
        }
        if let name = rule.nameContains { what += " with “\(name)” in the name" }
        if let site = rule.site { what += " downloaded from \(site)" }
        return "\(what) from Downloads go to \(shortName(rule.folder))"
    }

    /// "Finance/Invoices": the folder and the one above it, as said aloud.
    static func shortName(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        let parent = url.deletingLastPathComponent()
        return parent.path == NSHomeDirectory() ? url.lastPathComponent
            : parent.lastPathComponent + "/" + url.lastPathComponent
    }

    // MARK: - Matching

    /// Does `rule` take this file? `kind` is the file's, when known.
    private static func matches(_ rule: Rule, _ file: URL, kind: String?, hosts: [String]) -> Bool {
        if let ext = rule.fileExtension, file.pathExtension.lowercased() != ext { return false }
        if let name = rule.nameContains, !file.lastPathComponent.lowercased().contains(name) { return false }
        if let site = rule.site, !hosts.contains(where: { $0 == site || $0.hasSuffix("." + site) }) { return false }
        if let wanted = rule.kind {
            // "invoice" takes a "tax invoice", not a "receipt".
            guard let kind else { return false }
            let have = Set(kind.split(separator: " "))
            guard wanted.split(separator: " ").allSatisfy(have.contains) else { return false }
        }
        return true
    }

    private static func hosts(of file: URL) -> [String] {
        (DirectScan.whereFrom(file) ?? "").split(separator: " ")
            .compactMap { URL(string: String($0))?.host?.lowercased() }
    }

    /// Applies the one rule that takes a finished download, if exactly one
    /// does. True when it moved the file.
    func apply(to file: URL) async -> Bool {
        let rules = Self.load()
        guard !rules.isEmpty else { return false }
        let name = file.lastPathComponent
        let downloads = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads").standardizedFileURL.path
        let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
        // Only a finished file lying in Downloads itself.
        guard file.deletingLastPathComponent().standardizedFileURL.path == downloads,
              FileManager.default.fileExists(atPath: file.path),
              values?.isDirectory != true, values?.isPackage != true, (values?.fileSize ?? 0) > 0,
              !Self.partial.contains(file.pathExtension.lowercased()),
              !Self.neverMoved.contains(file.pathExtension.lowercased()) else { return false }

        let hosts = Self.hosts(of: file)
        // Rules that could take it whatever its kind is.
        let possible = rules.filter { Self.matches(Rule(kind: nil, nameContains: $0.nameContains,
                                                        fileExtension: $0.fileExtension, site: $0.site,
                                                        folder: $0.folder), file, kind: nil, hosts: hosts) }
        guard !possible.isEmpty else { return false }
        var kind: String?
        if possible.contains(where: \.needsKind) {
            kind = await ContentStore.shared.notes(for: [file.path])[file.path]?.kind
            if kind == nil {
                // Not described yet: read and described now, for its kind.
                let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                _ = await extractor.texts(for: [Candidate(url: file, displayName: name, modified: modified,
                                                          lastOpened: nil, useCount: 0, whereFrom: nil)])
                _ = await DocumentNotes.shared.describeAll([file.path], limit: 1)
                kind = await ContentStore.shared.notes(for: [file.path])[file.path]?.kind
            }
        }
        let matched = possible.filter { Self.matches($0, file, kind: kind, hosts: hosts) }
        guard matched.count == 1, let rule = matched.first else {
            if matched.count > 1 {
                ActivityLog.write(.system, "rules: \(name) matches \(matched.count) rules — none used")
            } else if possible.contains(where: \.needsKind) {
                ActivityLog.write(.system, "rules: \(name) is \(kind ?? "not described") — no rule")
            }
            return false
        }
        ActivityLog.write(.system, "rules: \(name) [\(kind ?? "-")] matches “\(Self.sentence(rule))”")
        // Gone or moved while it was being read.
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        let (message, moved) = DailyTools.move(file, to: rule.folder)
        guard let moved else {
            ActivityLog.write(.system, "rules: didn't move \(name) — \(message)")
            return false
        }
        let undoID = UndoLog.record("Moved \(name) to \(Self.shortName(rule.folder)) (rule)", moves: [(file, moved)])
        done = Done(original: file, now: moved, undoID: undoID)
        ActivityLog.write(.system, "rules: moved \(name) → \(moved.deletingLastPathComponent().path)")
        return true
    }

    /// Puts the last moved file back in Downloads.
    func undo() {
        guard let done else { return }
        if let id = done.undoID { _ = UndoLog.undo(id: id) }
        ActivityLog.write(.system, "rules: undone for \(done.original.lastPathComponent)")
        self.done = nil
    }

    func dismiss() { done = nil }
}
