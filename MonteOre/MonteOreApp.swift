import SwiftUI
import UniformTypeIdentifiers

// MARK: - Color Extensions
extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255,
                            (int >> 8) * 17,
                            (int >> 4 & 0xF) * 17,
                            (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255,
                            int >> 16,
                            int >> 8 & 0xFF,
                            int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24,
                            int >> 16 & 0xFF,
                            int >> 8 & 0xFF,
                            int & 0xFF)
        default:
            // ← AGGIUNTO: fallback sicuro
            (a, r, g, b) = (255, 0, 0, 0)
            print("⚠️ Invalid hex color: \(hex)")
        }
        
        // ← AGGIUNTO: verifica che i valori siano validi
        let red = Double(r) / 255.0
        let green = Double(g) / 255.0
        let blue = Double(b) / 255.0
        let opacity = Double(a) / 255.0
        
        guard red.isFinite, green.isFinite, blue.isFinite, opacity.isFinite else {
            print("⚠️ NaN detected in color calculation!")
            self.init(.sRGB, red: 0, green: 0, blue: 0, opacity: 1)
            return
        }
        
        self.init(.sRGB,
                  red: red,
                  green: green,
                  blue: blue,
                  opacity: opacity)
    }
}

extension UIColor {
    var toHex: String {
        var r: CGFloat=0, g: CGFloat=0, b: CGFloat=0, a: CGFloat=0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X",
                      Int(r*255), Int(g*255), Int(b*255))
    }
}

// MARK: - Data Models
struct NoteRow: Identifiable, Codable, Equatable {
    var id = UUID()
    var giorno: String
    var orari: String
    var note: String = ""

    enum CodingKeys: String, CodingKey { case id, giorno, orari, note }

    init(giorno: String, orari: String, note: String = "") {
        self.giorno = giorno; self.orari = orari; self.note = note
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id     = try c.decode(UUID.self, forKey: .id)
        giorno = try c.decode(String.self, forKey: .giorno)
        orari  = try c.decode(String.self, forKey: .orari)
        note   = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }

    var totalMinutes: Int {
        orari.split(separator: " ").reduce(0) { sum, seg in
            let parts = seg.split(separator: "-")
            guard parts.count == 2,
                  let s = minutes(from: String(parts[0])),
                  let e = minutes(from: String(parts[1])) else {
                return sum
            }
            return addingMinutes(sum, max(0, e - s))
        }
    }
    var totalTimeString: String {
        minutesString(totalMinutes)
    }
    private func minutes(from str: String) -> Int? {
        let p = str.split(separator: ":")
        guard p.count == 2,
              let h = Int(p[0]), let m = Int(p[1]),
              h >= 0, m >= 0, h <= (Int.max - m) / 60 else { return nil }
        return h*60 + m
    }
}

// Evita overflow con valori estremi digitati o importati, senza limitare le ore a 24 o i minuti a 59.
private func addingMinutes(_ lhs: Int, _ rhs: Int) -> Int {
    let sum = lhs.addingReportingOverflow(rhs)
    return sum.overflow ? Int.max : sum.partialValue
}

private func minutesString(_ minutes: Int) -> String {
    "\(minutes / 60)h \(minutes % 60)m"
}

struct ProjectLabel: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var color: String

    // Il pallino mantiene la tinta scelta. Il testo deve restare leggibile anche in modalità scura.
    var titleColor: Color {
        let tint = UIColor(Color(hex: color))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard tint.getRed(&r, green: &g, blue: &b, alpha: &a) else { return .primary }
        let brightness = 0.299 * r + 0.587 * g + 0.114 * b
        return Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            return (dark ? brightness < 0.5 : brightness > 0.65) ? .label : tint
        })
    }
}

// MARK: - Date delle note

enum DayIssue: String, Error {
    case empty = "Data mancante"
    case missingYear = "Manca l'anno"
    case invalid = "Data non valida"
}

enum NoteDay {
    // Il nome del giorno è facoltativo e non determina la data.
    private static let pattern = try! NSRegularExpression(
        pattern: #"^(?:[\p{L}\p{M}.]+[ ,]+)?([0-9]{1,2})\s*/\s*([0-9]{1,2})(?:\s*/\s*([0-9]{4}|[0-9]{2})?)?$"#
    )

    static var calendar: Calendar { Calendar(identifier: .gregorian) }

    static var allowedDates: ClosedRange<Date> {
        let cal = calendar
        let start = cal.date(from: DateComponents(year: 2000, month: 1, day: 1)) ?? .distantPast
        let end = cal.date(from: DateComponents(year: 2099, month: 12, day: 31, hour: 23, minute: 59, second: 59)) ?? .distantFuture
        return start...end
    }

    static func parse(_ text: String) -> Result<Date, DayIssue> {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return .failure(.empty) }
        guard let match = pattern.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let day = Range(match.range(at: 1), in: s).flatMap({ Int(s[$0]) }),
              let month = Range(match.range(at: 2), in: s).flatMap({ Int(s[$0]) })
        else { return .failure(.invalid) }
        guard let range = Range(match.range(at: 3), in: s) else { return .failure(.missingYear) }
        guard let number = Int(s[range]) else { return .failure(.invalid) }
        let year = s[range].count == 2 ? 2000 + number : number
        let components = DateComponents(year: year, month: month, day: day)
        let cal = calendar
        guard (2000...2099).contains(year), components.isValidDate(in: cal),
              let date = cal.date(from: components) else { return .failure(.invalid) }
        return .success(date)
    }

    static func string(_ date: Date, format: String = "EEEE dd/MM/yy") -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "it_IT")
        formatter.calendar = calendar
        formatter.dateFormat = format
        return formatter.string(from: date).capitalized
    }

    static func sorted(_ rows: [NoteRow]) -> [NoteRow] {
        // Mantiene l'ordine tra righe dello stesso giorno e tra le date da riparare.
        rows.map { (row: $0, day: $0.date ?? .distantPast) }
            .sorted { $0.day < $1.day }.map(\.row)
    }
}

extension NoteRow {
    var date: Date? { try? NoteDay.parse(giorno).get() }
    var isEmpty: Bool {
        [giorno, orari, note].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

struct Project: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var noteRows: [NoteRow] = []
    var labelID: UUID?
    var archiveYear: Int?

    var totalProjectMinutes: Int {
        noteRows.reduce(0) { addingMinutes($0, $1.totalMinutes) }
    }

    var totalProjectTimeString: String {
        minutesString(totalProjectMinutes)
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query) || noteRows.contains {
            $0.note.localizedCaseInsensitiveContains(query) || $0.giorno.localizedCaseInsensitiveContains(query)
        }
    }

    // Solo per gli archivi precedenti al campo archiveYear.
    static func legacyYear(_ title: String) -> Int? {
        let tokens = title.lowercased().split { !$0.isLetter && !$0.isNumber }
        let months = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno",
                      "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"]
        func year(_ token: Substring) -> Int? {
            guard let n = Int(token) else { return nil }
            if token.count == 4 && (2000...2099).contains(n) { return n }
            if token.count == 2 || token.count == 1 { return 2000 + n }
            return nil
        }
        for i in tokens.indices.reversed() where i > 0 {
            if months.contains(String(tokens[i - 1])), let value = year(tokens[i]) { return value }
        }
        if let full = tokens.reversed().first(where: { $0.count == 4 && year($0) != nil }) {
            return year(full)
        }
        guard let last = tokens.last, last.count == 2, last != "00",
              tokens.dropLast().last != "copia" else { return nil }
        return year(last)
    }

    mutating func setLegacyYearIfNeeded() {
        guard archiveYear == nil else { return }
        archiveYear = Self.legacyYear(name)
        if archiveYear == nil {
            let cal = NoteDay.calendar
            let years = Set(noteRows.compactMap { $0.date.map { cal.component(.year, from: $0) } })
            if years.count == 1 { archiveYear = years.first }
        }
    }
}

// MARK: - Conteggio ore

struct HoursIndex {
    struct Issue: Identifiable {
        let projectID: UUID
        let rowID: UUID
        let projectName: String
        let rowNumber: Int
        let rawDate: String
        let reason: DayIssue
        var id: String { "\(projectID)-\(rowID)" }
    }

    private var days: [Date: [UUID?: Int]] = [:]
    private(set) var issues: [Issue] = []

    init(projects: [Project]) {
        for project in projects {
            for (index, row) in project.noteRows.enumerated() where !row.isEmpty {
                switch NoteDay.parse(row.giorno) {
                case .failure(let reason):
                    issues.append(Issue(projectID: project.id, rowID: row.id, projectName: project.name,
                                        rowNumber: index + 1, rawDate: row.giorno, reason: reason))
                case .success(let day):
                    let current = days[day]?[project.labelID] ?? 0
                    days[day, default: [:]][project.labelID] = addingMinutes(current, row.totalMinutes)
                }
            }
        }
    }

    func totals(from: Date, to: Date) -> [UUID?: Int] {
        let cal = NoteDay.calendar
        let range = cal.startOfDay(for: min(from, to))...cal.startOfDay(for: max(from, to))
        var minutes: [UUID?: Int] = [:]
        for (day, labels) in days where range.contains(day) {
            for (label, value) in labels { minutes[label] = addingMinutes(minutes[label] ?? 0, value) }
        }
        return minutes
    }
}

// MARK: - Dati e compatibilità con i backup JSON

struct StoreError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct ProjectPreferences: Codable, Equatable {
    var lockedLabelID: UUID?
    var lockedBackupLabelID: UUID?
    var pastMonthsVisible = true
    var selectedBackupYears: Set<Int> = []
    var hiddenBackupLabelIDs: Set<UUID> = []
    var hiddenCurrentLabelIDs: Set<UUID> = []
    var collapsedCurrentLabelIDs: Set<UUID> = []
    var collapsedBackupLabelIDs: Set<UUID> = []
    var cycleIncludesCollapsedLabels = true

    init() {}

    // Nella vecchia versione l'elenco vuoto delle visibili significava "tutte".
    // Salvando le nascoste si può deselezionare anche l'ultima etichetta.
    static func hiddenIDs(legacyVisible: Set<UUID>, labels: [ProjectLabel]) -> Set<UUID> {
        let all = Set(labels.map(\.id))
        let visible = all.intersection(legacyVisible)
        return visible.isEmpty ? [] : all.subtracting(visible)
    }

    init(legacy defaults: UserDefaults, labels: [ProjectLabel]) {
        func ids(_ key: String) -> Set<UUID> {
            Set((defaults.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)))
        }
        lockedLabelID = defaults.string(forKey: "lockedLabelID").flatMap(UUID.init(uuidString:))
        lockedBackupLabelID = defaults.string(forKey: "lockedBackupLabelID").flatMap(UUID.init(uuidString:))
        pastMonthsVisible = defaults.object(forKey: "pastMonthsVisible") as? Bool ?? true
        selectedBackupYears = Set((defaults.stringArray(forKey: "selectedBackupYears") ?? []).compactMap(Int.init))
        hiddenBackupLabelIDs = Self.hiddenIDs(legacyVisible: ids("visibleBackupLabelIDs"), labels: labels)
        hiddenCurrentLabelIDs = Self.hiddenIDs(legacyVisible: ids("visibleCurrentLabelIDs"), labels: labels)
        collapsedCurrentLabelIDs = ids("collapsedCurrentLabelIDs")
        collapsedBackupLabelIDs = ids("collapsedBackupLabelIDs")
        cycleIncludesCollapsedLabels = defaults.object(forKey: "cycleIncludesCollapsedLabels") as? Bool ?? true
    }
}

struct ProjectLibrary: Codable, Equatable {
    var projects: [Project] = []
    var backupProjects: [Project] = []
    var labels: [ProjectLabel] = []
    var preferences = ProjectPreferences()

    init() {}

    // La condivisione JSON mantiene le vecchie chiavi al primo livello.
    enum CodingKeys: String, CodingKey {
        case projects, backupProjects, labels, lockedLabelID, lockedBackupLabelID
        case pastMonthsVisible, selectedBackupYears, visibleBackupLabelIDs, visibleCurrentLabelIDs
        case hiddenBackupLabelIDs, hiddenCurrentLabelIDs
        case collapsedCurrentLabelIDs, collapsedBackupLabelIDs, cycleIncludesCollapsedLabels
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projects = try c.decode([Project].self, forKey: .projects)
        backupProjects = try c.decode([Project].self, forKey: .backupProjects)
        labels = try c.decode([ProjectLabel].self, forKey: .labels)
        preferences.lockedLabelID = try c.decodeIfPresent(UUID.self, forKey: .lockedLabelID)
        preferences.lockedBackupLabelID = try c.decodeIfPresent(UUID.self, forKey: .lockedBackupLabelID)
        preferences.pastMonthsVisible = try c.decodeIfPresent(Bool.self, forKey: .pastMonthsVisible) ?? true
        preferences.selectedBackupYears = try c.decodeIfPresent(Set<Int>.self, forKey: .selectedBackupYears) ?? []
        func hidden(_ key: CodingKeys, legacy: CodingKeys) throws -> Set<UUID> {
            if let ids = try c.decodeIfPresent(Set<UUID>.self, forKey: key) { return ids }
            let visible = try c.decodeIfPresent(Set<UUID>.self, forKey: legacy) ?? []
            return ProjectPreferences.hiddenIDs(legacyVisible: visible, labels: labels)
        }
        preferences.hiddenBackupLabelIDs = try hidden(.hiddenBackupLabelIDs, legacy: .visibleBackupLabelIDs)
        preferences.hiddenCurrentLabelIDs = try hidden(.hiddenCurrentLabelIDs, legacy: .visibleCurrentLabelIDs)
        preferences.collapsedCurrentLabelIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .collapsedCurrentLabelIDs) ?? []
        preferences.collapsedBackupLabelIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .collapsedBackupLabelIDs) ?? []
        preferences.cycleIncludesCollapsedLabels = try c.decodeIfPresent(Bool.self, forKey: .cycleIncludesCollapsedLabels) ?? true
        try prepareForImport()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(projects, forKey: .projects)
        try c.encode(backupProjects, forKey: .backupProjects)
        try c.encode(labels, forKey: .labels)
        let all = Set(labels.map(\.id))
        try c.encode(all.subtracting(preferences.hiddenBackupLabelIDs), forKey: .visibleBackupLabelIDs)
        try c.encode(all.subtracting(preferences.hiddenCurrentLabelIDs), forKey: .visibleCurrentLabelIDs)
        try preferences.encode(to: encoder)
    }

    mutating func prepareForImport() throws {
        for i in backupProjects.indices { backupProjects[i].setLegacyYearIfNeeded() }
        try validate()
        cleanPreferences()
    }

    func validate(reusing existing: [UUID: Project] = [:]) throws {
        let all = projects + backupProjects
        guard Set(all.map(\.id)).count == all.count, Set(labels.map(\.id)).count == labels.count else {
            throw StoreError("Il file contiene identificatori duplicati di progetti o etichette.")
        }
        let labelIDs = Set(labels.map(\.id))
        for project in all {
            if let label = project.labelID, !labelIDs.contains(label) {
                throw StoreError("Etichetta mancante per «\(project.name)».")
            }
            if existing[project.id] == project { continue }
            guard Set(project.noteRows.map(\.id)).count == project.noteRows.count else {
                throw StoreError("Righe duplicate nel progetto «\(project.name)».")
            }
            if let year = project.archiveYear, !(2000...2099).contains(year) {
                throw StoreError("Anno di archivio non valido per «\(project.name)».")
            }
        }
    }

    mutating func cleanPreferences() {
        let ids = Set(labels.map(\.id))
        preferences.hiddenCurrentLabelIDs.formIntersection(ids)
        preferences.hiddenBackupLabelIDs.formIntersection(ids)
        preferences.collapsedCurrentLabelIDs.formIntersection(ids)
        preferences.collapsedBackupLabelIDs.formIntersection(ids)
        let years = preferences.selectedBackupYears.map { (1...99).contains($0) ? 2000 + $0 : $0 }
        preferences.selectedBackupYears = Set(years).intersection(backupProjects.compactMap(\.archiveYear))
        if let id = preferences.lockedLabelID, !canLock(id, backup: false) {
            preferences.lockedLabelID = nil
        }
        if let id = preferences.lockedBackupLabelID, !canLock(id, backup: true) {
            preferences.lockedBackupLabelID = nil
        }
    }

    func isVisible(_ project: Project, backup: Bool) -> Bool {
        if backup {
            guard preferences.pastMonthsVisible else { return false }
            if !preferences.selectedBackupYears.isEmpty {
                guard let year = project.archiveYear, preferences.selectedBackupYears.contains(year)
                else { return false }
            }
        }
        guard let id = project.labelID else { return true }
        let hidden = backup ? preferences.hiddenBackupLabelIDs : preferences.hiddenCurrentLabelIDs
        return !hidden.contains(id)
    }

    func includesInCycle(_ label: UUID?, backup: Bool) -> Bool {
        guard let label, !preferences.cycleIncludesCollapsedLabels else { return true }
        let collapsed = backup ? preferences.collapsedBackupLabelIDs : preferences.collapsedCurrentLabelIDs
        return !collapsed.contains(label)
    }

    func canLock(_ label: UUID, backup: Bool) -> Bool {
        guard includesInCycle(label, backup: backup) else { return false }
        return (backup ? backupProjects : projects).contains {
            $0.labelID == label && isVisible($0, backup: backup)
        }
    }
}

// MARK: - Salvataggio locale

/// Ogni versione di un progetto è immutabile. Il solo punto di commit è la
/// sostituzione atomica dell'indice, anche per spostamenti, archivi e import.
final class LibraryStore {
    struct Entry: Codable, Hashable {
        let id: UUID
        let version: UUID
    }

    struct Index: Codable, Equatable {
        var generation = UUID()
        var importCopy: UUID?
        var current: [Entry]
        var archived: [Entry]
        var labels: [ProjectLabel]
        var preferences: ProjectPreferences

        var entries: [Entry] { current + archived }
    }

    let documents: URL
    private let defaults: UserDefaults
    private let files = FileManager.default
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var active: Index?
    private var directory: URL { documents.appendingPathComponent("MonteOre-v2", isDirectory: true) }
    private var indexURL: URL { directory.appendingPathComponent("indice.json") }
    private var previousURL: URL { directory.appendingPathComponent("precedente.json") }
    private func importURL(_ id: UUID) -> URL {
        directory.appendingPathComponent("prima-importazione-\(id.uuidString).json")
    }

    // Anche se un progetto non si apre, l'indice può ancora indicare una copia utilizzabile.
    private var importCopyID: UUID? {
        if let active { return active.importCopy }
        for url in [indexURL, previousURL] where files.fileExists(atPath: url.path) {
            if let index = try? read(Index.self, at: url), let id = index.importCopy,
               files.fileExists(atPath: importURL(id).path) { return id }
        }
        return nil
    }

    var hasImportCopy: Bool { importCopyID != nil }

    func readImportCopy() throws -> ProjectLibrary {
        guard let id = importCopyID else {
            throw StoreError("Nessuna copia precedente all'importazione.")
        }
        return try read(ProjectLibrary.self, at: importURL(id))
    }
    var hasPrevious: Bool { files.fileExists(atPath: previousURL.path) }

    init(documents: URL, defaults: UserDefaults) {
        self.documents = documents
        self.defaults = defaults
    }

    private func url(for entry: Entry) -> URL {
        directory.appendingPathComponent("\(entry.id.uuidString)-\(entry.version.uuidString).json")
    }

    private func read<T: Decodable>(_ type: T.Type, at url: URL) throws -> T {
        do {
            return try decoder.decode(type, from: Data(contentsOf: url))
        } catch {
            throw StoreError("Impossibile leggere \(url.lastPathComponent). \(error.localizedDescription)")
        }
    }

    private func readLibrary(_ index: Index) throws -> ProjectLibrary {
        func load(_ entry: Entry) throws -> Project {
            let item = try read(Project.self, at: url(for: entry))
            guard item.id == entry.id else { throw StoreError("Progetto non corrispondente all'indice.") }
            return item
        }
        var result = ProjectLibrary()
        result.projects = try index.current.map(load)
        result.backupProjects = try index.archived.map(load)
        result.labels = index.labels
        result.preferences = index.preferences
        try result.validate()
        return result
    }

    func open() throws -> ProjectLibrary {
        active = nil
        let contents = try files.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)
        if contents.contains(directory) || files.fileExists(atPath: directory.path) {
            let names = try files.contentsOfDirectory(atPath: directory.path)
            if names.contains(indexURL.lastPathComponent) {
                let index = try read(Index.self, at: indexURL)
                let library = try readLibrary(index)
                active = index
                return library
            }
            if names.contains(previousURL.lastPathComponent) || defaults.bool(forKey: "libraryMigrated") {
                throw StoreError("Indice dei progetti mancante.")
            }
        } else if defaults.bool(forKey: "libraryMigrated") {
            throw StoreError("Cartella dei progetti mancante.")
        }

        // I file delle versioni precedenti rimangono intatti anche dopo la migrazione.
        var library = ProjectLibrary()
        var order: [UUID] = []
        for url in contents where url.pathExtension.lowercased() == "json" {
            switch url.lastPathComponent {
            case "projects.json":
                library.projects = try read([Project].self, at: url)
            case "labels.json":
                library.labels = try read([ProjectLabel].self, at: url)
            case "backupOrder.json":
                order = try read([UUID].self, at: url)
            default:
                library.backupProjects.append(try read(Project.self, at: url))
            }
        }
        library.preferences = ProjectPreferences(legacy: defaults, labels: library.labels)
        let positions = Dictionary(order.enumerated().map { ($0.element, $0.offset) },
                                   uniquingKeysWith: min)
        library.backupProjects.sort {
            (positions[$0.id] ?? Int.max) < (positions[$1.id] ?? Int.max)
        }
        try library.prepareForImport()
        try save(library, replacing: ProjectLibrary())
        return library
    }

    func save(_ library: ProjectLibrary, replacing old: ProjectLibrary, importing: Bool = false) throws {
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        if let active {
            guard try read(Index.self, at: indexURL) == active else {
                throw StoreError("L'archivio è cambiato. Riapri l'app prima di continuare.")
            }
        } else if files.fileExists(atPath: indexURL.path) {
            throw StoreError("Archivio già presente. Riapri l'app.")
        }
        let prior = Dictionary(uniqueKeysWithValues: (old.projects + old.backupProjects).map { ($0.id, $0) })
        try library.validate(reusing: prior)
        let versions = Dictionary(uniqueKeysWithValues: (active?.entries ?? []).map { ($0.id, $0) })
        var created: [URL] = []
        func stage(_ project: Project) throws -> Entry {
            if let entry = versions[project.id], prior[project.id] == project {
                return entry
            }
            let entry = Entry(id: project.id, version: UUID())
            let destination = url(for: entry)
            let data = try encoder.encode(project)
            try data.write(to: destination, options: .atomic)
            created.append(destination)
            guard try read(Project.self, at: destination) == project else {
                throw StoreError("Verifica del progetto «\(project.name)» non riuscita.")
            }
            return entry
        }

        do {
            let copyID = importing ? UUID() : active?.importCopy
            let index = try Index(importCopy: copyID, current: library.projects.map(stage),
                                  archived: library.backupProjects.map(stage),
                                  labels: library.labels, preferences: library.preferences)
            let data = try encoder.encode(index)
            guard try decoder.decode(Index.self, from: data) == index else {
                throw StoreError("Verifica dell'indice non riuscita.")
            }
            let expired = hasPrevious ? try? read(Index.self, at: previousURL) : nil
            if importing, let copyID {
                let destination = importURL(copyID)
                created.append(destination)
                try writeBackup(old, to: destination)
            }
            if let active {
                try encoder.encode(active).write(to: previousURL, options: .atomic)
            }
            try data.write(to: indexURL, options: .atomic)
            let retained = Set(index.entries + (active?.entries ?? []))
            if let id = expired?.importCopy, id != index.importCopy, id != active?.importCopy {
                try? files.removeItem(at: importURL(id))
            }
            self.active = index
            defaults.set(true, forKey: "libraryMigrated")
            // Eliminare solo versioni note, dopo il commit e mai file della vecchia app.
            for entry in expired?.entries ?? [] where !retained.contains(entry) {
                try? files.removeItem(at: url(for: entry))
            }
        } catch {
            for file in created { try? files.removeItem(at: file) }
            throw error
        }
    }

    /// Solo dopo conferma esplicita, conserva l'indice guasto per il recupero.
    func recover(using backup: ProjectLibrary? = nil) throws -> ProjectLibrary {
        var library = try backup ?? readLibrary(read(Index.self, at: previousURL))
        try library.prepareForImport()
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let damaged = directory.appendingPathComponent("indice-originale-\(UUID()).json")
        if files.fileExists(atPath: indexURL.path) {
            try files.copyItem(at: indexURL, to: damaged)
        }
        let index = try stageRecovery(library, importCopy: importCopyID)
        try encoder.encode(index).write(to: indexURL, options: .atomic)
        active = index
        defaults.set(true, forKey: "libraryMigrated")
        // Il prossimo salvataggio non deve raccogliere file del vecchio archivio
        // come se fossero versioni scadute della libreria ripristinata.
        if hasPrevious {
            let original = directory.appendingPathComponent("precedente-originale-\(UUID()).json")
            try? files.moveItem(at: previousURL, to: original)
        }
        return library
    }

    private func stageRecovery(_ library: ProjectLibrary, importCopy: UUID?) throws -> Index {
        var created: [URL] = []
        func store(_ project: Project) throws -> Entry {
            let entry = Entry(id: project.id, version: UUID())
            let file = url(for: entry)
            try encoder.encode(project).write(to: file, options: .atomic)
            created.append(file)
            return entry
        }
        do {
            let index = try Index(importCopy: importCopy, current: library.projects.map(store),
                                  archived: library.backupProjects.map(store),
                                  labels: library.labels, preferences: library.preferences)
            guard try readLibrary(index) == library else { throw StoreError("Verifica del recupero non riuscita.") }
            return index
        } catch {
            for file in created { try? files.removeItem(at: file) }
            throw error
        }
    }

    func writeBackup(_ library: ProjectLibrary, to url: URL) throws {
        let data = try encoder.encode(library)
        guard try decoder.decode(ProjectLibrary.self, from: data) == library else {
            throw StoreError("Verifica del backup non riuscita.")
        }
        try data.write(to: url, options: .atomic)
        guard try Data(contentsOf: url) == data else { throw StoreError("Backup incompleto.") }
    }
}

// MARK: - Gestione progetti

final class ProjectManager: ObservableObject {
    @Published private(set) var library = ProjectLibrary()
    @Published private(set) var currentID: UUID?
    @Published private(set) var loadError: String?
    @Published var operationError: String?

    private let store: LibraryStore
    private let defaults: UserDefaults

    var projects: [Project] { library.projects }
    var backupProjects: [Project] { library.backupProjects }
    var labels: [ProjectLabel] { library.labels }
    var preferences: ProjectPreferences { library.preferences }
    var currentProject: Project? {
        guard let id = currentID else { return nil }
        return projects.first { $0.id == id } ?? backupProjects.first { $0.id == id }
    }
    var isBackup: Bool { backupProjects.contains { $0.id == currentID } }
    var hasPrevious: Bool { store.hasPrevious }
    var hasImportCopy: Bool { store.hasImportCopy }

    init(documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
         defaults: UserDefaults = .standard) {
        self.defaults = defaults
        store = LibraryStore(documents: documents, defaults: defaults)
        reload()
    }

    func reload() {
        do {
            library = try store.open()
            loadError = nil
            let last = defaults.string(forKey: "lastProjectId").flatMap(UUID.init(uuidString:))
            selectInitialProject(last)
        } catch {
            loadError = error.localizedDescription
        }
    }

    func recover(using backup: ProjectLibrary? = nil) {
        guard loadError != nil else { return }
        do {
            library = try store.recover(using: backup)
            loadError = nil
            selectInitialProject(nil)
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func selectInitialProject(_ id: UUID?) {
        let all = projects + backupProjects
        select(all.first { $0.id == id } ?? navigationProjects(backup: false).first
               ?? projects.first ?? navigationProjects(backup: true).first)
    }

    func select(_ project: Project?) {
        if let project, !projects.contains(where: { $0.id == project.id }),
           !backupProjects.contains(where: { $0.id == project.id }) { return }
        currentID = project?.id
        defaults.set(currentID?.uuidString, forKey: "lastProjectId")
    }

    // Le modifiche avvengono su valori Swift indipendenti. La UI riceve la
    // nuova versione solo se il salvataggio di tutti i dati è riuscito.
    @discardableResult
    private func commit(importing: Bool = false, _ change: (inout ProjectLibrary) throws -> Void) -> Bool {
        guard loadError == nil else { return false }
        do {
            var next = library
            try change(&next)
            next.cleanPreferences()
            guard importing || next != library else {
                operationError = nil
                return true
            }
            try store.save(next, replacing: library, importing: importing)
            operationError = nil
            library = next
            return true
        } catch {
            operationError = "Modifica non salvata. \(error.localizedDescription)"
            return false
        }
    }

    func setPreference<T>(_ key: WritableKeyPath<ProjectPreferences, T>, _ value: T) {
        commit { $0.preferences[keyPath: key] = value }
    }

    @discardableResult
    func importLibrary(_ incoming: ProjectLibrary) -> Bool {
        guard commit(importing: true, { library in
            library = incoming
            try library.prepareForImport()
        }) else { return false }
        selectInitialProject(nil)
        return true
    }

    func readImportCopy() throws -> ProjectLibrary {
        try store.readImportCopy()
    }

    @discardableResult
    func addProject(name: String, labelID: UUID? = nil) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { operationError = "Inserisci il nome del progetto."; return false }
        let item = Project(name: name, labelID: labelID)
        guard commit({ data in
            data.projects.append(item)
            if data.preferences.lockedLabelID != labelID { data.preferences.lockedLabelID = nil }
        }) else { return false }
        select(item)
        return true
    }

    @discardableResult
    func update(_ project: Project, change: (inout Project) -> Void) -> Bool {
        commit { data in
            try data.update(project.id) { item in
                let oldName = item.name
                change(&item)
                if oldName != item.name {
                    item.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !item.name.isEmpty else { throw StoreError("Inserisci il nome del progetto.") }
                }
            }
        }
    }

    func saveRows(_ rows: [NoteRow], for original: Project) -> Bool {
        commit { data in
            try data.update(original.id) { item in
                guard item.noteRows == original.noteRows else {
                    throw StoreError("La nota è cambiata in un'altra finestra. Controlla le modifiche prima di riaprirla.")
                }
                item.noteRows = NoteDay.sorted(rows.filter { !$0.isEmpty })
            }
        }
    }

    @discardableResult
    func deleteProject(project: Project) -> Bool {
        let wasBackup = backupProjects.contains { $0.id == project.id }
        guard commit({ data in
            data.projects.removeAll { $0.id == project.id }
            data.backupProjects.removeAll { $0.id == project.id }
        }) else { return false }
        if currentID == project.id {
            select(navigationProjects(backup: wasBackup).first ?? navigationProjects(backup: false).first
                   ?? projects.first ?? navigationProjects(backup: true).first)
        }
        return true
    }

    func isProjectRunning(_ project: Project, now: Date = Date()) -> Bool {
        guard let last = project.noteRows.last, project.noteRows.contains(where: { $0.orari.hasSuffix("-") })
        else { return false }
        let today = NoteDay.calendar.startOfDay(for: now)
        let active = project.noteRows.last { $0.date == today } ?? last
        return active.orari.hasSuffix("-")
    }

    @discardableResult
    func tapTimer(now: Date = Date()) -> Bool {
        guard let id = currentID, let index = projects.firstIndex(where: { $0.id == id }) else { return false }
        let cal = NoteDay.calendar
        let today = cal.startOfDay(for: now)
        let time = NoteDay.string(now, format: "HH:mm")
        return commit { data in
            var current = data.projects[index]
            // Archivia ogni mese concluso separatamente. Una data illeggibile
            // rimane correggibile nel progetto, senza attribuirle un anno.
            guard let monthStart = cal.dateInterval(of: .month, for: today)?.start else {
                throw StoreError("Impossibile determinare l'inizio del mese.")
            }
            var archived: [Date: [NoteRow]] = [:]
            current.noteRows.removeAll { row in
                guard let day = row.date, day < monthStart,
                      let month = cal.dateInterval(of: .month, for: day)?.start else { return false }
                archived[month, default: []].append(row)
                return true
            }
            for month in archived.keys.sorted() {
                let name = current.name + " " + NoteDay.string(month, format: "LLLL yy")
                let archive = Project(name: name, noteRows: archived[month] ?? [], labelID: current.labelID,
                                      archiveYear: cal.component(.year, from: month))
                data.backupProjects.append(archive)
            }
            if let i = current.noteRows.lastIndex(where: { $0.date == today }) {
                if current.noteRows[i].orari.hasSuffix("-") {
                    current.noteRows[i].orari += time
                } else {
                    current.noteRows[i].orari += (current.noteRows[i].orari.isEmpty ? "" : " ") + time + "-"
                }
            } else {
                current.noteRows.append(NoteRow(giorno: NoteDay.string(today), orari: time + "-"))
            }
            data.projects[index] = current
        }
    }

    @discardableResult
    func moveRow(_ row: NoteRow, from source: Project, to target: Project, isDraft: Bool = false) -> Bool {
        return commit { data in
            guard !row.isEmpty, source.id != target.id else {
                throw StoreError("Scegli una riga non vuota e un progetto diverso.")
            }
            if isDraft, (data.projects + data.backupProjects).contains(where: { project in
                project.noteRows.contains { $0.id == row.id }
            }) {
                throw StoreError("La riga è già stata salvata. Riapri la nota.")
            }
            try data.update(source.id) { origin in
                if !isDraft {
                    guard let i = origin.noteRows.firstIndex(where: { $0.id == row.id }) else {
                        throw StoreError("La riga non è più nel progetto di origine.")
                    }
                    guard source.noteRows.first(where: { $0.id == row.id }) == origin.noteRows[i] else {
                        throw StoreError("La riga è cambiata. Riapri la nota prima di spostarla.")
                    }
                    origin.noteRows.remove(at: i)
                }
            }
            try data.update(target.id) { dest in
                guard !dest.noteRows.contains(where: { $0.id == row.id }) else {
                    throw StoreError("Riga già presente nel progetto di destinazione.")
                }
                dest.noteRows.append(row)
                dest.noteRows = NoteDay.sorted(dest.noteRows)
            }
        }
    }

    @discardableResult
    func addLabel(title: String, color: String) -> Bool {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { operationError = "Inserisci il nome dell'etichetta."; return false }
        let label = ProjectLabel(title: title, color: color)
        return commit { $0.labels.append(label) }
    }

    func updateLabel(_ label: ProjectLabel, change: (inout ProjectLabel) -> Void) -> Bool {
        commit { data in
            guard let i = data.labels.firstIndex(where: { $0.id == label.id }) else {
                throw StoreError("Etichetta non trovata.")
            }
            change(&data.labels[i])
            if data.labels[i].title != label.title {
                let title = data.labels[i].title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { throw StoreError("Inserisci il nome dell'etichetta.") }
                data.labels[i].title = title
            }
        }
    }

    func deleteLabel(label: ProjectLabel) -> Bool {
        commit { data in
            data.labels.removeAll { $0.id == label.id }
            for i in data.projects.indices where data.projects[i].labelID == label.id {
                data.projects[i].labelID = nil
            }
            for i in data.backupProjects.indices where data.backupProjects[i].labelID == label.id {
                data.backupProjects[i].labelID = nil
            }
        }
    }

    func moveLabels(indices: IndexSet, offset: Int) {
        guard indices.allSatisfy(labels.indices.contains), (0...labels.count).contains(offset) else { return }
        commit { $0.labels.move(fromOffsets: indices, toOffset: offset) }
    }

    func moveProjects(_ group: [Project], backup: Bool, indices: IndexSet, offset: Int) {
        guard indices.allSatisfy(group.indices.contains), (0...group.count).contains(offset) else { return }
        let ids = Set(group.map(\.id))
        commit { data in
            var list = backup ? data.backupProjects : data.projects
            let slots = list.indices.filter { ids.contains(list[$0].id) }
            var ordered = slots.map { list[$0] }
            guard ordered.map(\.id) == group.map(\.id) else {
                throw StoreError("Elenco modificato. Riprova il riordino.")
            }
            ordered.move(fromOffsets: indices, toOffset: offset)
            for (slot, item) in zip(slots, ordered) { list[slot] = item }
            if backup { data.backupProjects = list } else { data.projects = list }
        }
    }

    // MARK: - Visualizzazione e navigazione

    func availableBackupYears() -> [Int] {
        Set(backupProjects.compactMap(\.archiveYear)).sorted()
    }

    func grouped(backup: Bool, includeHidden: Bool = false, query: String = "") -> [Project] {
        let list = (backup ? backupProjects : projects).filter { project in
            (includeHidden || library.isVisible(project, backup: backup)) && project.matches(query)
        }
        let groups = Dictionary(grouping: list, by: \.labelID)
        return (groups[nil] ?? []) + labels.flatMap { groups[$0.id] ?? [] }
    }

    func displayedBackupProjects() -> [Project] { grouped(backup: true) }

    func lock(backup: Bool) -> UUID? {
        backup ? preferences.lockedBackupLabelID : preferences.lockedLabelID
    }

    func toggleLock(_ label: ProjectLabel, backup: Bool) {
        let id = lock(backup: backup) == label.id ? nil : label.id
        if let id, !library.canLock(id, backup: backup) {
            operationError = "Per bloccare questa etichetta, rendi visibile almeno un suo progetto nello scorrimento."
            return
        }
        guard commit({ data in
            if backup { data.preferences.lockedBackupLabelID = id }
            else { data.preferences.lockedLabelID = id }
        }) else { return }
        if id != nil, let first = navigationProjects(backup: backup).first { select(first) }
    }

    func navigationProjects(backup: Bool, query: String = "") -> [Project] {
        let locked = lock(backup: backup)
        return grouped(backup: backup, query: query).filter { project in
            if let locked, locked != project.labelID { return false }
            return library.includesInCycle(project.labelID, backup: backup)
        }
    }

    func step(_ direction: Int, in list: [Project]) {
        guard !list.isEmpty else { return }
        guard let i = list.firstIndex(where: { $0.id == currentID }) else {
            select(direction > 0 ? list.first : list.last)
            return
        }
        select(list[(i + direction + list.count) % list.count])
    }

    func returnToCurrent() {
        if preferences.lockedBackupLabelID != nil { setPreference(\.lockedBackupLabelID, nil) }
        select(navigationProjects(backup: false).first ?? grouped(backup: false).first ?? projects.first)
    }

    // MARK: - Esportazione

    private func exportURL(_ name: String, directory: URL) throws -> URL {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(name)
    }

    func getExportURL(directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        guard loadError == nil else { throw StoreError("Dati non disponibili.") }
        let url = try exportURL("MonteOreExport.json", directory: directory)
        try store.writeBackup(library, to: url)
        return url
    }

    func getCSVExportURL(labelFilter: UUID? = nil,
                         directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        guard loadError == nil else { throw StoreError("Dati non disponibili.") }
        let url = try exportURL("MonteoreCSV.txt", directory: directory)
        func escape(_ text: String) -> String {
            guard text.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return text }
            return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        var txt = ""
        for backup in [false, true] {
            if backup { txt += "=== Mensilità Passate ===\n" }
            for p in grouped(backup: backup, includeHidden: true) where labelFilter == nil || p.labelID == labelFilter {
                txt += "\(escape(p.name)),\(p.totalProjectTimeString)\n"
                for r in p.noteRows {
                    txt += "\(escape(r.giorno)),,\(r.totalTimeString),\(escape(r.orari)),\(escape(r.note))\n"
                }
                txt += "\n"
            }
        }
        try txt.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

extension ProjectLibrary {
    mutating func update(_ id: UUID, change: (inout Project) throws -> Void) throws {
        if let i = projects.firstIndex(where: { $0.id == id }) {
            try change(&projects[i])
        } else if let i = backupProjects.firstIndex(where: { $0.id == id }) {
            try change(&backupProjects[i])
            backupProjects[i].setLegacyYearIfNeeded()
        } else {
            throw StoreError("Il progetto non è più disponibile.")
        }
    }
}

// MARK: - ActivityView
private struct ActivityView: UIViewControllerRepresentable {
    let file: ExportFile
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, error in
            file.discard()
            if let error {
                DispatchQueue.main.async { onError(error.localizedDescription) }
            }
        }
        return controller
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - LabelAssignmentView
struct LabelAssignmentView: View {
    let project: Project
    @ObservedObject var projectManager: ProjectManager
    @Environment(\.presentationMode) var presentationMode
    @State private var selectedID: UUID?

    init(project: Project, projectManager: ProjectManager) {
        self.project = project
        self.projectManager = projectManager
        _selectedID = State(initialValue: project.labelID)
    }

    var body: some View {
        NavigationStack {
            VStack {
                List {
                    ForEach(projectManager.labels) { label in
                        HStack {
                            Circle()
                                .fill(Color(hex: label.color))
                                .frame(width: 20, height: 20)
                            Text(label.title)
                            Spacer()
                            if selectedID == label.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.blue)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedID = selectedID == label.id ? nil : label.id
                        }
                    }
                }

                if selectedID != project.labelID {
                    Button(action: {
                        if projectManager.update(project, change: { $0.labelID = selectedID }) {
                            presentationMode.wrappedValue.dismiss()
                        }
                    }) {
                        Text("Salva")
                            .font(.title2)
                            .foregroundColor(.white)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(Color.green)
                            .cornerRadius(8)
                    }
                    .contentShape(Rectangle())
                    .padding(.horizontal)
                }
            }
            .navigationTitle("Assegna Etichetta")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") {
                        presentationMode.wrappedValue.dismiss()
                    }
                    .contentShape(Rectangle())
                }
            }
        }
        .storageErrors(projectManager)
    }
}

// MARK: - CombinedProjectEditSheet
struct CombinedProjectEditSheet: View {
    let project: Project
    @ObservedObject var projectManager: ProjectManager
    @Environment(\.presentationMode) var presentationMode
    @State private var newName: String
    @State private var showDelete = false

    init(project: Project, projectManager: ProjectManager) {
        self.project = project
        self.projectManager = projectManager
        _newName = State(initialValue: project.name)
    }

    var body: some View {
        VStack(spacing: 30) {
            VStack {
                Text("Rinomina").font(.headline)
                TextField("Nuovo nome", text: $newName)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .padding(.horizontal)
                Button(action: {
                    if projectManager.update(project, change: { $0.name = newName }) {
                        presentationMode.wrappedValue.dismiss()
                    }
                }) {
                    Text("Conferma")
                        .font(.title2)
                        .foregroundColor(.white)
                        .padding()
                        .frame(maxWidth: .infinity)
                        .background(Color.green)
                        .cornerRadius(8)
                }
                .contentShape(Rectangle())
            }

            Divider()

            VStack {
                Text("Elimina").font(.headline)
                Button(action: {
                    showDelete = true
                }) {
                    Text("Elimina")
                        .font(.title2)
                        .foregroundColor(.white)
                        .padding()
                        .frame(maxWidth: .infinity)
                        .background(Color.red)
                        .cornerRadius(8)
                }
                .contentShape(Rectangle())
                .alert(isPresented: $showDelete) {
                    Alert(
                      title: Text("Elimina progetto"),
                      message: Text("Sei sicuro di voler eliminare \(project.name)?"),
                      primaryButton: .destructive(Text("Elimina")) {
                          if projectManager.deleteProject(project: project) {
                              presentationMode.wrappedValue.dismiss()
                          }
                      },
                      secondaryButton: .cancel()
                    )
                }
            }
        }
        .padding()
        .storageErrors(projectManager)
    }
}

// MARK: - ProjectEditToggleButton
struct ProjectEditToggleButton: View {
    @Binding var isEditing: Bool
    var body: some View {
        Button(action: { isEditing.toggle() }) {
            Text(isEditing ? "Fatto" : "Modifica")
                .font(.headline)
                .padding(8)
                .foregroundColor(.blue)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - ProjectRowView
struct ProjectRowView: View {
    let project: Project
    let isBackupRow: Bool
    @ObservedObject var projectManager: ProjectManager
    var editingProjects: Bool

    @State private var isHighlighted = false
    @State private var showSheet      = false

    var body: some View {
        let running = projectManager.isProjectRunning(project)

        HStack(spacing: 0) {
            Button(action: {
                projectManager.select(project)
                withAnimation(.easeIn(duration: 0.2)) { isHighlighted = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    isHighlighted = false
                }
            }) {
                HStack {
                    Text(project.name)
                        .foregroundColor(running ? .black : .primary)
                    Spacer()
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
            }
            .disabled(projectManager.lock(backup: isBackupRow).map { $0 != project.labelID } ?? false)
            .buttonStyle(PlainButtonStyle())
            .contentShape(Rectangle())

            Divider().frame(width: 1).background(Color.gray)

            Button(action: { showSheet = true }) {
                Text(editingProjects ? "Rinomina o Elimina" : "Etichetta")
                    .font(.footnote)
                    .foregroundColor(.blue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)
            }
            .contentShape(Rectangle())
        }
        .background(
            running
            ? Color.yellow
            : (isHighlighted ? Color.gray.opacity(0.3) : Color.clear)
        )
        .sheet(isPresented: $showSheet) {
            if editingProjects {
                CombinedProjectEditSheet(
                  project: project,
                  projectManager: projectManager)
            } else {
                LabelAssignmentView(
                  project: project,
                  projectManager: projectManager)
            }
        }
        .onDrag {
            NSItemProvider(object: project.id.uuidString as NSString)
        }
    }
}

// MARK: - LabelHeaderView
struct LabelHeaderView: View {
    let label: ProjectLabel
    @ObservedObject var projectManager: ProjectManager
    var isBackup = false
    var onCreateWithLabel: (() -> Void)? = nil
    var isCollapsed: Bool = false
    var onToggleCollapse: (() -> Void)? = nil

    @State private var isTargeted = false

    private var hasInSection: Bool {
        isBackup
            ? projectManager.backupProjects.contains(where: { $0.labelID == label.id })
            : projectManager.projects.contains(where: { $0.labelID == label.id })
    }

    private var isLocked: Bool {
        projectManager.lock(backup: isBackup) == label.id
    }

    @ViewBuilder
    private var labelTitleView: some View {
        if !isBackup, let onCreate = onCreateWithLabel {
            Button(action: onCreate) {
                Text(label.title)
                    .font(.headline)
                    .underline()
                    .foregroundColor(label.titleColor)
                    .frame(minWidth: 50) // ← AGGIUNTO: dimensione minima
            }
            .buttonStyle(PlainButtonStyle())
        } else {
            Text(label.title)
                .font(.headline)
                .underline()
                .foregroundColor(label.titleColor)
                .frame(minWidth: 50) // ← AGGIUNTO: dimensione minima
        }
    }

    @ViewBuilder
    private var lockButtonView: some View {
        if hasInSection {
            Button(action: toggleLock) {
                Image(systemName: isLocked ? "lock.fill" : "lock.open")
                    .foregroundColor(.primary)
                    .frame(width: 36, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(isLocked ? "Sblocca \(label.title)" : "Blocca \(label.title)")
            .buttonStyle(PlainButtonStyle())
            .contentShape(Rectangle())
        }
    }

    @ViewBuilder
    private var collapseButtonView: some View {
        if hasInSection, let onToggleCollapse = onToggleCollapse {
            Button(action: onToggleCollapse) {
                Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                    .foregroundColor(.primary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(isCollapsed ? "Espandi \(label.title)" : "Comprimi \(label.title)")
            .buttonStyle(PlainButtonStyle())
            .contentShape(Rectangle())
        }
    }

    private func toggleLock() {
        projectManager.toggleLock(label, backup: isBackup)
    }

    var body: some View {
        HStack {
            Circle()
                .fill(Color(hex: label.color))
                .frame(width: 16, height: 16)
            labelTitleView
            collapseButtonView
            Spacer()
            lockButtonView
        }
        .padding(.vertical, 8)
        .background(isTargeted ? Color.blue.opacity(0.2) : Color.clear)
        .onDrop(of: [UTType.text.identifier], isTargeted: $isTargeted) { providers in
            providers.first?.loadItem(forTypeIdentifier: UTType.text.identifier,
                                      options: nil) { data, _ in
                guard let data = data as? Data,
                      let str = String(data: data, encoding: .utf8),
                      let uuid = UUID(uuidString: str)
                else { return }
                DispatchQueue.main.async {
                    let list = isBackup ? projectManager.backupProjects : projectManager.projects
                    if let item = list.first(where: { $0.id == uuid }) {
                        projectManager.update(item) { $0.labelID = label.id }
                    }
                }
            }
            return true
        }
    }
}

// MARK: - LabelFramePreferenceKey
struct LabelFramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

// MARK: - BubbleView
struct BubbleView: View {
    let label: ProjectLabel
    let labelFrame: CGRect
    let onTap: () -> Void
    
    var body: some View {
        GeometryReader { geo in
            Button(action: onTap) {
                HStack(alignment: .top, spacing: 6) {
                    Text("Crea nuovo progetto con etichetta")
                        .font(.caption)
                    Text(label.title)
                        .foregroundColor(Color(hex: label.color))
                        .bold()
                        .font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.gray.opacity(0.95))
                .cornerRadius(10)
                .shadow(color: Color.black.opacity(0.3), radius: 8)
                .fixedSize()
            }
            .buttonStyle(PlainButtonStyle())
            .allowsHitTesting(true)
            .position(
                x: min(max(labelFrame.midX, geo.size.width * 0.3), geo.size.width * 0.7),
                y: labelFrame.minY - 30
            )
        }
        .allowsHitTesting(true)
    }
}

// MARK: - LabelsManagerView
enum LabelActionType: Identifiable {
    case rename(label: ProjectLabel, initialText: String)
    case delete(label: ProjectLabel)
    case changeColor(label: ProjectLabel)
    var id: UUID {
        switch self {
        case .rename(let l, _):  return l.id
        case .delete(let l):     return l.id
        case .changeColor(let l):return l.id
        }
    }
}

struct LabelsManagerView: View {
    @ObservedObject var projectManager: ProjectManager
    @Environment(\.presentationMode) var presentationMode
    @State private var newLabelTitle = ""
    @State private var newLabelColor: Color = .black
    @State private var activeAction: LabelActionType? = nil
    @State private var isEditingLabels = false

    var body: some View {
        NavigationStack {
            VStack {
                List {
                    ForEach(projectManager.labels) { label in
                        HStack(spacing: 12) {
                            Button(action: {
                                activeAction = .changeColor(label: label)
                            }) {
                                Circle()
                                    .fill(Color(hex: label.color))
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(PlainButtonStyle())
                            .contentShape(Rectangle())

                            Text(label.title)
                            Spacer()
                            Button("Rinomina") {
                                activeAction = .rename(label: label,
                                                       initialText: label.title)
                            }
                            .foregroundColor(.blue)
                            .buttonStyle(BorderlessButtonStyle())
                            .contentShape(Rectangle())
                            Button("Elimina") {
                                activeAction = .delete(label: label)
                            }
                            .foregroundColor(.red)
                            .buttonStyle(BorderlessButtonStyle())
                            .contentShape(Rectangle())
                        }
                    }
                    .onMove { idx, off in
                        projectManager.moveLabels(indices: idx, offset: off)
                    }
                }
                .listStyle(PlainListStyle())

                HStack {
                    TextField("Nuova etichetta", text: $newLabelTitle)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                    ColorPicker("", selection: $newLabelColor,
                                supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 50)
                    Button("Crea") {
                        guard !newLabelTitle.isEmpty else { return }
                        if projectManager.addLabel(title: newLabelTitle, color: UIColor(newLabelColor).toHex) {
                            newLabelTitle = ""
                            newLabelColor = .black
                        }
                    }
                    .foregroundColor(.green)
                    .padding(8)
                    .overlay(
                      RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.green, lineWidth: 2))
                    .contentShape(Rectangle())
                }
                .padding()
            }
            .navigationTitle("Etichette")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") {
                        presentationMode.wrappedValue.dismiss()
                    }
                    .contentShape(Rectangle())
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(isEditingLabels ? "Fatto" : "Ordina") {
                        isEditingLabels.toggle()
                    }
                    .font(.headline)
                    .foregroundColor(.blue)
                    .contentShape(Rectangle())
                }
            }
            .environment(\.editMode,
                         .constant(isEditingLabels ? .active : .inactive))
            .sheet(item: $activeAction) { action in
                switch action {
                case .rename(let l, let txt):
                    RenameLabelSheetWrapper(projectManager: projectManager,
                                            label: l,
                                            initialText: txt) {
                        activeAction = nil
                    }
                case .delete(let l):
                    DeleteLabelSheetWrapper(projectManager: projectManager,
                                            label: l) {
                        activeAction = nil
                    }
                case .changeColor(let l):
                    ChangeLabelColorDirectSheet(projectManager: projectManager,
                                                label: l) {
                        activeAction = nil
                    }
                }
            }
        }
        .storageErrors(projectManager)
    }
}

// MARK: - Rename / Delete / Color Sheets
struct RenameLabelSheetWrapper: View {
    @ObservedObject var projectManager: ProjectManager
    @State var label: ProjectLabel
    @State var newName: String
    var onDismiss: ()->Void

    init(projectManager: ProjectManager,
         label: ProjectLabel,
         initialText: String,
         onDismiss: @escaping ()->Void)
    {
        self.projectManager = projectManager
        _label   = State(initialValue: label)
        _newName = State(initialValue: initialText)
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(spacing: 20) {
            Text("Rinomina Etichetta").font(.title)
            TextField("Nuovo nome", text: $newName)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .padding()
            Button(action: {
                if projectManager.updateLabel(label, change: { $0.title = newName }) { onDismiss() }
            }) {
                Text("Conferma")
                    .font(.title2)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.blue)
                    .cornerRadius(8)
            }
            .contentShape(Rectangle())
        }
        .padding()
        .storageErrors(projectManager)
    }
}

struct DeleteLabelSheetWrapper: View {
    @ObservedObject var projectManager: ProjectManager
    var label: ProjectLabel
    var onDismiss: ()->Void

    var body: some View {
        VStack(spacing: 20) {
            Text("Elimina Etichetta").font(.title).bold()
            Text("Sei sicuro di voler eliminare l'etichetta \(label.title)?")
                .multilineTextAlignment(.center)
                .padding()
            Button(action: {
                if projectManager.deleteLabel(label: label) { onDismiss() }
            }) {
                Text("Elimina")
                    .font(.title2)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.red)
                    .cornerRadius(8)
            }
            .contentShape(Rectangle())
            Button(action: { onDismiss() }) {
                Text("Annulla")
                    .font(.title2)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.gray)
                    .cornerRadius(8)
            }
            .contentShape(Rectangle())
        }
        .padding()
        .storageErrors(projectManager)
    }
}

struct ChangeLabelColorDirectSheet: View {
    @ObservedObject var projectManager: ProjectManager
    @State var label: ProjectLabel
    @State var selectedColor: Color
    var onDismiss: ()->Void

    init(projectManager: ProjectManager,
         label: ProjectLabel,
         onDismiss: @escaping ()->Void)
    {
        self.projectManager = projectManager
        _label         = State(initialValue: label)
        _selectedColor = State(initialValue: Color(hex: label.color))
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(spacing: 20) {
            Circle()
                .fill(selectedColor)
                .frame(width: 150, height: 150)
                .offset(y: -50)
            Text("Scegli un Colore").font(.title)
            ColorPicker("", selection: $selectedColor,
                        supportsOpacity: false)
                .labelsHidden()
                .padding()
            Button(action: {
                if projectManager.updateLabel(label, change: { $0.color = UIColor(selectedColor).toHex }) {
                    onDismiss()
                }
            }) {
                Text("Conferma")
                    .font(.title2)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.green)
                    .cornerRadius(8)
            }
            .contentShape(Rectangle())
            Button(action: { onDismiss() }) {
                Text("Annulla")
                    .font(.title2)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.red)
                    .cornerRadius(8)
            }
            .contentShape(Rectangle())
        }
        .padding()
        .storageErrors(projectManager)
    }
}

// MARK: - MoveRowSheet
struct MoveRowSheet: View {
    @ObservedObject var projectManager: ProjectManager
    let sourceProject: Project
    let onMove: (Project) -> Void
    let onCancel: () -> Void

    private func groups(backup: Bool) -> [(label: ProjectLabel?, projects: [Project])] {
        let options = projectManager.grouped(backup: backup).filter { $0.id != sourceProject.id }
        let grouped = Dictionary(grouping: options, by: \.labelID)
        return ([nil] + projectManager.labels.map(Optional.some)).compactMap { label in
            guard let list = grouped[label?.id] else { return nil }
            return (label, list)
        }
    }

    @ViewBuilder
    private func groupHeader(_ label: ProjectLabel?) -> some View {
        HStack(spacing: 8) {
            if let label = label {
                Circle()
                    .fill(Color(hex: label.color))
                    .frame(width: 12, height: 12)
                Text(label.title)
                    .foregroundColor(label.titleColor)
            } else {
                Text("Senza etichetta")
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .font(.subheadline)
        .padding(.top, 6)
    }

    var body: some View {
        NavigationStack {
            List {
                let currentProjectGroups = groups(backup: false)
                let backupProjectGroups = groups(backup: true)

                if currentProjectGroups.isEmpty && backupProjectGroups.isEmpty {
                    Text("Nessun altro progetto disponibile.")
                        .foregroundColor(.secondary)
                }

                if !currentProjectGroups.isEmpty {
                    Section(header: Text("Progetti Correnti")) {
                        ForEach(Array(currentProjectGroups.enumerated()), id: \.offset) { _, group in
                            groupHeader(group.label)
                            ForEach(group.projects) { p in
                                Button(action: { onMove(p) }) {
                                    HStack {
                                        Text(p.name)
                                        Spacer()
                                    }
                                }
                            }
                        }
                    }
                }

                if !backupProjectGroups.isEmpty {
                    Section(header: Text("Mensilità Passate")) {
                        ForEach(Array(backupProjectGroups.enumerated()), id: \.offset) { _, group in
                            groupHeader(group.label)
                            ForEach(group.projects) { p in
                                Button(action: { onMove(p) }) {
                                    HStack {
                                        Text(p.name)
                                        Spacer()
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Sposta riga")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { onCancel() }
                }
            }
        }
    }
}

// MARK: - NoteView
struct NoteView: View {
    let project: Project
    var projectManager: ProjectManager
    let compact: Bool
    @Binding var editingProject: Project?
    private var isEditingNote: Bool { editingProject != nil }
    @State private var editedRows: [NoteRow] = []
    @State private var isFullscreenEdit = false
    @State private var moveRowRequest: NoteRow?
    @State private var showMoveSuccess = false

    @State private var calendarRow: NoteRow?
    @State private var selectedDay = Date()

    private var projectNameColor: Color {
        if let lid = project.labelID,
           let hex = projectManager.labels.first(where: {
            $0.id == lid })?.color {
            return Color(hex: hex)
        }
        return .black
    }

    private func calendarButton(_ row: NoteRow) -> some View {
        Button {
            selectedDay = row.date ?? Date()
            calendarRow = row
        } label: {
            Image(systemName: "calendar").font(.title2).frame(width: 34, height: 38)
        }
        .accessibilityLabel("Scegli data")
    }

    private func rowActions(_ row: NoteRow) -> some View {
        HStack(spacing: 4) {
            Button {
                moveRowRequest = row
            } label: {
                Image(systemName: "arrow.up.right.circle").frame(width: 34, height: 38)
            }
            .disabled(row.isEmpty)
            .accessibilityLabel("Sposta riga")
            Button(role: .destructive) {
                editedRows.removeAll { $0.id == row.id }
            } label: {
                Image(systemName: "minus.circle.fill").frame(width: 34, height: 38)
            }
            .accessibilityLabel("Elimina riga")
        }
        .font(.title2)
    }

    private func rowEditor(_ binding: Binding<NoteRow>) -> some View {
        let row = binding.wrappedValue
        return Group {
            if isFullscreenEdit {
                HStack(spacing: 8) {
                    calendarButton(row)
                    TextField("Giorno", text: binding.giorno).frame(width: 180)
                    Divider()
                    TextEditor(text: binding.orari).frame(width: 140).accessibilityLabel("Orari")
                    Divider()
                    Text(row.totalTimeString).frame(width: 80)
                    Divider()
                    TextEditor(text: binding.note).frame(width: 300).accessibilityLabel("Note")
                    rowActions(row)
                }
                .frame(height: 100)
            } else {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        calendarButton(row)
                        TextField("Giorno", text: binding.giorno)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                        rowActions(row)
                    }
                    HStack(spacing: 10) {
                        TextEditor(text: binding.orari)
                            .frame(height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .accessibilityLabel("Orari")
                        Text(row.totalTimeString).monospacedDigit().fixedSize()
                    }
                    TextField("Note", text: binding.note).textFieldStyle(.roundedBorder)
                }
            }
        }
        .font(.system(size: 16))
        .padding(8)
        .background(.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }

    private var editList: some View {
        ScrollViewReader { proxy in
            ScrollView(isFullscreenEdit ? [.vertical, .horizontal] : .vertical) {
                VStack(spacing: 10) {
                    ForEach($editedRows) { $row in
                        rowEditor($row).id(row.id)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: editedRows.last?.id, initial: true) { _, last in
                if let last { proxy.scrollTo(last, anchor: .bottomLeading) }
            }
        }
    }

    private func calendarSheet(for rowID: UUID) -> some View {
        NavigationStack {
            ScrollView {
                DatePicker("Data", selection: $selectedDay, in: NoteDay.allowedDates, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.locale, Locale(identifier: "it_IT"))
                    .environment(\.calendar, NoteDay.calendar)
                    .padding()
            }
            .navigationTitle("Scegli data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { calendarRow = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Conferma") {
                        if let index = editedRows.firstIndex(where: { $0.id == rowID }) {
                            editedRows[index].giorno = NoteDay.string(selectedDay)
                        }
                        calendarRow = nil
                    }
                }
            }
        }
        .presentationDetents([.height(470), .large])
    }

    var body: some View {
        ZStack {
            if projectManager.isProjectRunning(project) {
                Color.yellow
            } else {
                Color.white.opacity(0.2)
            }

            VStack(alignment: .leading, spacing: 8) {
                // ─── Header: label badge + project name + edit controls ───
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        if !compact, let lid = project.labelID,
                           let lab = projectManager.labels.first(where: {
                            $0.id == lid }) {
                            HStack(spacing: 8) {
                                Text(lab.title)
                                    .font(.headline)
                                    .bold()
                                Circle()
                                    .fill(Color(hex: lab.color))
                                    .frame(width: 24, height: 24)
                                    .overlay(
                                      Circle().stroke(Color.black,
                                                      lineWidth: 1))
                            }
                            .foregroundColor(.black)
                        }
                        Text("\(project.name): \(project.totalProjectTimeString)")
                            .font(.title3)
                            .lineLimit(compact ? 1 : 3)
                            .bold()
                            .underline(true, color: projectNameColor)
                            .foregroundColor(.black)
                    }
                    Spacer()
                    if isEditingNote {
                        VStack {
                            Button(action: {
                                guard projectManager.saveRows(editedRows, for: project) else { return }
                                editingProject = nil
                                isFullscreenEdit = false
                            }) {
                                Text("Salva").foregroundColor(.blue)
                            }
                            .contentShape(Rectangle())

                            Button(action: {
                                editingProject = nil
                                isFullscreenEdit = false
                            }) {
                                Text("Annulla").foregroundColor(.red)
                            }
                            .contentShape(Rectangle())
                        }
                        .font(.body)
                        .fixedSize()
                    } else {
                        Button(action: {
                            editedRows = project.noteRows
                            editingProject = project
                        }) {
                            Text("Modifica")
                                .font(.body)
                                .foregroundColor(.blue)
                        }
                        .contentShape(Rectangle())
                    }
                }
                .padding(.bottom, 5)

                // ─── Edit mode ───
                if isEditingNote {
                    VStack {
                        // Toolbar: fullscreen toggle + add row
                        HStack {
                            Button(action: {
                                isFullscreenEdit.toggle()
                            }) {
                                Image(systemName: isFullscreenEdit
                                      ? "arrow.down.right.and.arrow.up.left"
                                      : "arrow.up.left.and.arrow.down.right")
                                    .font(.title2)
                                    .foregroundColor(.blue)
                            }
                            .contentShape(Rectangle())
                            .accessibilityLabel(isFullscreenEdit ? "Vista compatta" : "Vista estesa")

                            Spacer()

                            Button(action: {
                                editedRows.append(
                                  NoteRow(giorno: "", orari: "", note: ""))
                            }) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title)
                            }
                            .padding(.trailing)
                            .accessibilityLabel("Aggiungi riga")
                        }

                        editList
                    }
                } else {
                    ScrollViewReader { readProxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(project.noteRows) { row in
                                    HStack(spacing: 8) {
                                        Text(row.giorno)
                                            .font(.system(size: 14))
                                            .frame(minHeight: 60)
                                        Divider().frame(height: 60)
                                            .background(Color.black)
                                        Text(row.orari)
                                            .font(.system(size: 14))
                                            .frame(minHeight: 60)
                                        Divider().frame(height: 60)
                                            .background(Color.black)
                                        Text(row.totalTimeString)
                                            .font(.system(size: 14))
                                            .frame(minHeight: 60)
                                        Divider().frame(height: 60)
                                            .background(Color.black)
                                        Text(row.note)
                                            .font(.system(size: 14))
                                            .frame(minHeight: 60)
                                    }
                                    .padding(.vertical, 2)
                                    .id(row.id)
                                }
                            }
                            .padding(.horizontal, 8)
                        }
                        .onChange(of: project.noteRows.last?.id, initial: true) { _, last in
                            if let last { readProxy.scrollTo(last, anchor: .bottom) }
                        }
                    }
                }
            }
            .padding(compact || isEditingNote ? 8 : 20)

            if showMoveSuccess {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64))
                    .foregroundColor(.green)
                    .padding(18)
                    .background(
                        Circle().fill(Color.white.opacity(0.95))
                            .shadow(color: Color.black.opacity(0.2), radius: 6)
                    )
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .cornerRadius(25)
        .clipped()
        .sheet(item: $calendarRow) { row in
            calendarSheet(for: row.id)
        }
        .sheet(item: $moveRowRequest) { row in
            MoveRowSheet(
                projectManager: projectManager,
                sourceProject: project,
                onMove: { target in
                    let draft = !project.noteRows.contains { $0.id == row.id }
                    guard projectManager.moveRow(row, from: project, to: target, isDraft: draft) else { return }
                    editedRows.removeAll { $0.id == row.id }
                    editingProject?.noteRows.removeAll { $0.id == row.id }
                    moveRowRequest = nil
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        showMoveSuccess = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        withAnimation(.easeOut(duration: 0.3)) {
                            showMoveSuccess = false
                        }
                    }
                },
                onCancel: {
                    moveRowRequest = nil
                }
            ).storageErrors(projectManager)
        }
    }
}

// MARK: - ComeFunzionaSheetView
struct ComeFunzionaSheetView: View {
    var onDismiss: ()->Void

    var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Titolo principale
                    Text("Monte Ore")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .padding(.bottom, 8)

                    // 🏔️ Panoramica Generale
                    Group {
                        Text("""
                        Al fianco di colui che, inerpicatosi su di sentieri ombrosi o assolati, smarrisce sovente la traccia del tempo.
                        
                        🏔️ Vie della Mappa del Tempo
                        """)
                            .font(.headline)
                        
                        Text("""
                        MonteOre è un traccia-tempo. Strumento tanto intuitivo quanto potente:
                        • Pigia il grande pulsante scuro per avviare o frenare l'orologio, come in partenza a valle o dopo una sosta in quota.
                        • Ogni riga rappresenta la scalata del giorno corrente, con orari tracciati e un taccuino sulla destra per le note. 
                        • Un percorso corrente (determinato dal trattino '-' sospeso) è tinto di giallo (così come il verde-oro che spunta fra i rami al di là del sentiero, in una bella giornata vissuta, di sole alto e luminoso).
                        • Quando usi il pulsante scuro, le righe dei mesi conclusi passano nelle Mensilità Passate, raggruppate per mese e anno. Le righe senza data valida restano nella nota da correggere.
                        """)
                            .font(.body)
                            .lineSpacing(4)
                    }
                    
                    // 🏔️ Modifica Note e Righe
                    Group {
                        Text("🏔️ Mentre cammini")
                            .font(.headline)
                                
                        Text("""
                        • Tocca ‘Modifica’ nella vista del progetto per aggiornare le tracce del tempo e gli appunti.
                        • Le righe svuotate interamente vengono rimosse al salvataggio.
                        • Lo spostamento di una riga tra due progetti è immediato. ‘Annulla’ scarta solo le altre modifiche non salvate.
                        • Se necessario aggiungi nuove righe con ‘+’.
                        • Cambiando la data, le righe si riordinano secondo la sequenza cronologica.
                        • Se un'attività eccede la mezzanotte, al momento di pigiarne il termine col pulsante scuro verrebbe creato un nuovo giorno: modifica invece le tracce del tempo inserendo un termine di fine orario che fuoriesca le 24. Ad esempio, se l'attività si è conclusa all'1:29, inserisci: -25:29.
                        """)
                            .font(.body)
                            .lineSpacing(4)
                    }

                    // 🏔️ Progetti e Backup Mensili
                    Group {
                        Text("🏔️ Di sera (Gestione Progetti)")
                            .font(.headline)

                        
                        Text("""
                        • I Progetti Correnti rappresentano i percorsi che attraversi ogni giorno, le Mensilità Passate i ricordi rievocati davanti al focolare d'un rifugio.
                        • In Gestione Progetti trovi i progetti correnti e quelli archiviati nelle Mensilità Passate.
                        • Rinomina, elimina o riordina i tuoi itinerari con un semplice trascinamento.
                        • L’ordine eletto determina la mappa dei percorsi, sempre rispettata.
                        • Nei progetti archiviati puoi correggere le righe, ma il cronometro non si attiva. Rinominarli non cambia l’anno di archiviazione.
                        """)
                            .font(.body)
                            .lineSpacing(4)
                    }

                    // 🏔️ Etichette
                    Group {
                        Text("🏔️ Etichette: riordina la mappa dei sentieri secondo colore")
                            .font(.headline)
                        
                        Text("""
                        • Crea e assegna un’etichetta per cartografare i tuoi percorsi per categoria.
                        • Tocca ‘Etichetta’ per applicarla o cambiarla in base al tuo itinerario.
                        • Nella sala 'Etichette', effettua un semplice trascinamento per riorganizzare i tuoi sentieri tematici.
                        """)
                            .font(.body)
                            .lineSpacing(4)
                    }

                    // 🏔️ Navigazione Progetti
                    Group {
                        Text("🏔️ Orientamento tra Progetti")
                            .font(.headline)

                        Text("""
                        • Il pulsante giallo con le frecce funge da bussola: spostati avanti e indietro tra i percorsi.
                        • Se esplori il rifugio (coi registri delle Mensilità Passate), il cronometro lascerà posto ad una scorciatoia per tornare ai percorsi attivi.
                        • La lente nella Home filtra le frecce rispettando anni, etichette visibili e lucchetto. In Impostazioni puoi escludere anche i gruppi chiusi. Se un filtro esclude l’intera etichetta bloccata, il lucchetto si apre.
                        • La lente in Gestione Progetti cerca anche in tutti i gruppi nascosti o chiusi. Alla chiusura della ricerca ritroverai i tuoi filtri.
                        • L’orologio somma le ore dei giorni selezionati, estremi inclusi, per tutte le etichette. Il punto esclamativo indica le date da correggere. Usa giorno, mese e anno, ad esempio 27/03/26 o 27/03/2026.
                        """)
                            .font(.body)
                            .lineSpacing(4)
                    }

                    // 🏔️ Buone Pratiche
                    Group {
                        Text("🏔️ Consigli di Alpinista")
                            .font(.headline)
                        Text("""
                        • Assegna nomi brevi ai tuoi percorsi (es. ‘Excel’ o 'Riunioni' o 'Giardinaggio') e usa le etichette per il contesto (es. 'Lavoro', o 'Passione X', o 'MacroProgetto Y'). O fai te: l'uso dell'app è flessibile e adattabile alle proprie esigenze.
                        • Potresti aggiungere la spunta ✅ nelle note a destra per segnalare i giorni già annotati altrove (come registri aziendali).
                        """)
                            .font(.body)
                            .lineSpacing(4)
                    }
                    
                    // 🏔️ Import/Export
                    Group {
                        Text("🏔️ Passaggi di Importazione ed Esportazione")
                            .font(.headline)

                        Text("""
                        • Tocca ‘Condividi MonteOre’ per esportare il tuo cammino in JSON (per Backup omnicomprensivo della presente app) o CSV (per spostare il monte orario su Excel).
                        • Entrambi i file includono progetti correnti e mensilità passate, anche se nascosti. Nell’esportazione CSV puoi limitarti a un’etichetta.
                        • Importa un backup in JSON: ATTENZIONE, tutti i dati correnti saranno sovrascritti.
                        • Prima della sostituzione viene salvata una copia dei dati. Da Importa File puoi tornare ai dati precedenti all’ultima importazione.
                        
                        
                        
                        """)
                            .font(.body)
                            .lineSpacing(4)
                    }
                    
                }
                .padding(24)
                .background(.regularMaterial)                        // Sfondo “vetroso” moderno
                .cornerRadius(16)                                    // Angoli arrotondati
                .shadow(color: Color.black.opacity(0.1), radius: 8)  // Ombra leggera
                .padding(.horizontal)
                .padding(.top)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .overlay(
                Button(action: onDismiss) {
                    Text("Chiudi il Campo Base")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)          // altezza fissa più bassa
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)               // dimensione piccola
                .padding(.horizontal)
                .padding(.bottom, 10),              // ridotto anche il padding inferiore
                alignment: .bottom
            )

        }
}

struct CSVExportOptionsView: View {
    @ObservedObject var projectManager: ProjectManager
    let onExport: (_ labelID: UUID?) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                // ——— Esporta tutto ———
                VStack {
                    Button(action: { onExport(nil) }) {
                        Text("Esporta Tutto")
                            .font(.title2)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(RoundedRectangle(cornerRadius: 8).strokeBorder())
                    }
                    Spacer()
                }
                .frame(width: 150)
                
                Divider()
                
                // ——— Filtra per etichetta ———
                VStack(alignment: .leading) {
                    Text("Filtra per Etichetta")
                        .font(.headline)
                        .padding(.bottom, 8)
                    ScrollView {
                        ForEach(projectManager.labels) { label in
                            Button(action: { onExport(label.id) }) {
                                HStack {
                                    Circle()
                                        .fill(Color(hex: label.color))
                                        .frame(width: 20, height: 20)
                                    Text(label.title)
                                    Spacer()
                                }
                                .padding(.vertical, 6)
                            }
                            Divider()
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Esporta CSV")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annulla") { onCancel() }
                }
            }
        }
    }
}

// Wrapper Identifiable per il file da esportare
private struct ExportFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }

    func discard() {
        let folder = url.deletingLastPathComponent()
        guard UUID(uuidString: folder.lastPathComponent) != nil,
              folder.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL
        else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}

// MARK: - Anni mostrati (Mensilità Passate)
struct AnniMostratiSheet: View {
    @ObservedObject var projectManager: ProjectManager
    var onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Button {
                    projectManager.setPreference(\.selectedBackupYears, [])
                } label: {
                    HStack {
                        Text("Tutti gli anni")
                        Spacer()
                        if projectManager.preferences.selectedBackupYears.isEmpty {
                            Image(systemName: "checkmark.circle.fill")
                        }
                    }
                }
                ForEach(projectManager.availableBackupYears(), id: \.self) { year in
                    Button(action: {
                        var set = projectManager.preferences.selectedBackupYears
                        if set.contains(year) {
                            set.remove(year)
                        } else {
                            set.insert(year)
                        }
                        projectManager.setPreference(\.selectedBackupYears, set)
                    }) {
                        HStack {
                            Text(String(year))
                            Spacer()
                            if projectManager.preferences.selectedBackupYears.contains(year) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                }
                if projectManager.backupProjects.contains(where: { $0.archiveYear == nil }) {
                    Text("Le mensilità senza un anno riconoscibile compaiono solo con “Tutti gli anni”. Puoi indicare l’anno nel titolo o correggere la data nella nota.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Anni mostrati")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fatto") { onDismiss() }
                }
            }
        }
        .storageErrors(projectManager)
    }
}

// MARK: - Etichette mostrate (Mensilità Passate o Progetti Correnti)
struct EtichetteMostrateSheet: View {
    @ObservedObject var projectManager: ProjectManager
    var forBackup: Bool
    var onDismiss: () -> Void

    private var hiddenKey: WritableKeyPath<ProjectPreferences, Set<UUID>> {
        forBackup ? \.hiddenBackupLabelIDs : \.hiddenCurrentLabelIDs
    }

    private func toggle(_ label: ProjectLabel) {
        var hidden = projectManager.preferences[keyPath: hiddenKey]
        if !hidden.insert(label.id).inserted { hidden.remove(label.id) }
        projectManager.setPreference(hiddenKey, hidden)
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(projectManager.labels) { label in
                    Button(action: { toggle(label) }) {
                        HStack {
                            Circle()
                                .fill(Color(hex: label.color))
                                .frame(width: 20, height: 20)
                            Text(label.title)
                            Spacer()
                            if !projectManager.preferences[keyPath: hiddenKey].contains(label.id) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.blue)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Etichette mostrate")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fatto") { onDismiss() }
                }
            }
        }
        .storageErrors(projectManager)
    }
}

// MARK: - Conteggio Ore
struct HoursCountSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var fromDate = Date()
    @State private var toDate = Date()
    @State private var showIssues = false
    @State private var index: HoursIndex?
    let projects: [Project]
    let labels: [ProjectLabel]

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack { dateFilters.fixedSize() }
                    VStack { dateFilters }
                }
                .environment(\.locale, Locale(identifier: "it_IT"))
                .environment(\.calendar, NoteDay.calendar)
                .padding(.horizontal)
                Divider()

                if let index {
                    let totals = index.totals(from: fromDate, to: toDate)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(labels) { label in
                                HStack {
                                    Circle()
                                        .fill(Color(hex: label.color))
                                        .frame(width: 14, height: 14)
                                    Text(label.title)
                                    Spacer()
                                    Text(minutesString(totals[label.id] ?? 0))
                                }
                                .padding(.horizontal)
                            }

                            Divider().padding(.horizontal)

                            HStack {
                                Text("Senza etichetta")
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text(minutesString(totals[nil] ?? 0))
                            }
                            .padding(.horizontal)
                        }
                        .padding(.vertical, 8)
                    }
                } else {
                    ProgressView("Calcolo in corso…").frame(maxHeight: .infinity)
                }
            }
            .navigationTitle("Conteggio ore")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let index, !index.issues.isEmpty {
                        Button(action: { showIssues = true }) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundColor(.red).font(.title2)
                        }.accessibilityLabel("Date da correggere")
                    }
                }
            }
        }
        .task {
            let input = projects
            index = await Task.detached(priority: .userInitiated) { HoursIndex(projects: input) }.value
        }
        .sheet(isPresented: $showIssues) {
            NavigationStack {
                List(index?.issues ?? []) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.projectName).font(.headline)
                        Text("\(item.reason.rawValue) nella riga \(item.rowNumber)")
                        Text("Cella data: \(item.rawDate.isEmpty ? "vuota" : item.rawDate)")
                            .foregroundStyle(.secondary)
                    }
                }
                .safeAreaInset(edge: .top) {
                    Text("Queste righe sono escluse dal conteggio finché la data non viene corretta.")
                        .font(.subheadline).padding(.horizontal)
                }
                .navigationTitle("Date da correggere")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Chiudi") { showIssues = false }
                    }
                }
            }
        }
    }

    @ViewBuilder private var dateFilters: some View {
        DatePicker("Da", selection: $fromDate, in: NoteDay.allowedDates, displayedComponents: .date)
        DatePicker("A", selection: $toDate, in: NoteDay.allowedDates, displayedComponents: .date)
    }
}

// MARK: - Impostazioni
struct SettingsSheetView: View {
    @ObservedObject var projectManager: ProjectManager
    @Environment(\.presentationMode) var presentationMode

    var body: some View {
        NavigationStack {
            List {
                HStack(spacing: 12) {
                    Text("Pulsante giallo scorre attraverso le etichette collassate con '>'")
                        .font(.headline)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 16)

                    Button(action: {
                        projectManager.setPreference(\.cycleIncludesCollapsedLabels, !projectManager.preferences.cycleIncludesCollapsedLabels)
                    }) {
                        Text(projectManager.preferences.cycleIncludesCollapsedLabels ? "ON" : "OFF")
                            .font(.headline)
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(
                                Capsule()
                                    .fill(projectManager.preferences.cycleIncludesCollapsedLabels ? Color.green : Color.red)
                            )
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityLabel("Includi etichette collassate")
                    .accessibilityValue(projectManager.preferences.cycleIncludesCollapsedLabels ? "Attivo" : "Disattivo")
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            }
            .listStyle(PlainListStyle())
            .navigationTitle("Impostazioni")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
            }
        }
        .storageErrors(projectManager)
    }
}

// MARK: - Crea progetto con etichetta
struct CreateProjectWithLabelSheet: View {
    @ObservedObject var projectManager: ProjectManager
    let label: ProjectLabel
    @Environment(\.presentationMode) var presentationMode
    @State private var projectName = ""
    @FocusState private var isTextFieldFocused: Bool  // ← AGGIUNTO

    var body: some View {
        VStack(spacing: 30) {
            Text("Nuovo progetto con etichetta")
                .font(.title2)
                .padding(.top, 40)
            
            Text(label.title)
                .font(.title)
                .foregroundColor(label.titleColor)
                .bold()
            
            TextField("Nome progetto", text: $projectName)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .focused($isTextFieldFocused)  // ← AGGIUNTO
                .disableAutocorrection(true)   // ← AGGIUNTO: riduce interazioni UIKit
                .autocapitalization(.none)     // ← AGGIUNTO: riduce interazioni UIKit
                .frame(minHeight: 44)          // ← AGGIUNTO: dimensione touch standard iOS
                .padding(.horizontal, 30)
            
            Spacer()
            
            HStack(spacing: 20) {
                Button("Annulla") {
                    isTextFieldFocused = false  // ← rimuovi focus prima di chiudere
                    presentationMode.wrappedValue.dismiss()
                }
                .font(.headline)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.gray)
                .cornerRadius(10)
                
                Button("CREA") {
                    let trimmed = projectName.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return }
                    
                    isTextFieldFocused = false  // ← rimuovi focus prima di chiudere
                    
                    if projectManager.addProject(name: trimmed, labelID: label.id) {
                        presentationMode.wrappedValue.dismiss()
                    }
                }
                .font(.headline)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.green)
                .cornerRadius(10)
            }
            .padding(.horizontal, 30)
            .padding(.bottom, 40)
        }
        .onAppear {
            // ← Attendi un frame prima di dare focus (migliora stabilità layout)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                isTextFieldFocused = true
            }
        }
        .storageErrors(projectManager)
    }
}

struct ProjectManagerView: View {
    @ObservedObject var projectManager: ProjectManager

    @State private var newProjectName = ""
    @State private var showEtichette = false

    @State private var showImport = false
    @State private var showImportOptions = false
    @State private var pendingImport: ProjectLibrary?
    @State private var showImportConfirm = false

    @State private var showHow = false
    @State private var showHowButton = false
    @State private var showSearch = false
    @State private var searchText = ""
    @State private var showHoursCount = false
    @State private var showSettings = false

    @State private var editingProjects = false

    // — Stati per l’export CSV/JSON —
    @State private var showExportOpts = false
    @State private var showCSVExportOptions = false
    @State private var exportFile: ExportFile? = nil
    @State private var csvToShare: ExportFile?

    @State private var showAnniMostratiBackup = false
    @State private var showEtichetteMostrateBackup = false
    @State private var showEtichetteMostrateCurrent = false

    //Stato per quando in gestione progetti correnti clicco sul titolo di un'etichetta
    @State private var createProjectWithLabel: ProjectLabel? = nil

    private var searchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var isSearching: Bool {
        !searchQuery.isEmpty
    }
    @FocusState private var isSearchFocused: Bool

    @ViewBuilder
    private func projectRows(_ group: [Project], backup: Bool) -> some View {
        ForEach(group) { item in
            ProjectRowView(project: item, isBackupRow: backup,
                           projectManager: projectManager, editingProjects: editingProjects)
        }
        .onMove { indices, offset in
            projectManager.moveProjects(group, backup: backup, indices: indices, offset: offset)
        }
    }

    private func section(backup: Bool) -> some View {
        let prefs = projectManager.preferences
        let hidden = backup ? prefs.hiddenBackupLabelIDs : prefs.hiddenCurrentLabelIDs
        let collapseKey: WritableKeyPath<ProjectPreferences, Set<UUID>> = backup
            ? \.collapsedBackupLabelIDs : \.collapsedCurrentLabelIDs
        let items = projectManager.grouped(backup: backup, includeHidden: isSearching, query: searchQuery)
        let groups = Dictionary(grouping: items, by: \.labelID)
        return Section {
            if !backup || prefs.pastMonthsVisible || isSearching {
                if let unlabelled = groups[nil] {
                    projectRows(unlabelled, backup: backup)
                }
                ForEach(projectManager.labels) { label in
                    let group = groups[label.id] ?? []
                    let visibleEmptyLabel = !backup && !isSearching && !hidden.contains(label.id)
                    if !group.isEmpty || visibleEmptyLabel {
                        let collapsed = !isSearching && prefs[keyPath: collapseKey].contains(label.id)
                        LabelHeaderView(
                            label: label, projectManager: projectManager, isBackup: backup,
                            onCreateWithLabel: backup ? nil : { createProjectWithLabel = label },
                            isCollapsed: collapsed,
                            onToggleCollapse: isSearching ? nil : {
                                var ids = prefs[keyPath: collapseKey]
                                if collapsed { ids.remove(label.id) } else { ids.insert(label.id) }
                                projectManager.setPreference(collapseKey, ids)
                            }
                        )
                        if !collapsed && !group.isEmpty {
                            projectRows(group, backup: backup)
                        }
                    }
                }
                if isSearching && items.isEmpty {
                    Text("Nessun risultato").foregroundStyle(.secondary)
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: 8) {
                Text(backup ? "Mensilità Passate" : "Progetti Correnti")
                    .font(isSearching ? .headline : .largeTitle).bold()
                    .padding(.top, isSearching ? 6 : (backup ? 32 : 10))
                if !isSearching {
                    HStack(spacing: 12) {
                        if backup {
                            Toggle("Mensilità passate", isOn: Binding(
                                get: { projectManager.preferences.pastMonthsVisible },
                                set: { projectManager.setPreference(\.pastMonthsVisible, $0) }
                            )).labelsHidden()
                            Button("Anni mostrati") { showAnniMostratiBackup = true }
                        }
                        Button("Etichette mostrate") {
                            if backup { showEtichetteMostrateBackup = true }
                            else { showEtichetteMostrateCurrent = true }
                        }
                    }
                    .font(.subheadline)
                    .foregroundColor(.blue)
                }
            }
        }
    }

    private var searchBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                TextField("Cerca titolo, note o data", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($isSearchFocused)
                if !searchText.isEmpty {
                    Button(action: { searchText = "" }) {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.gray)
                    }.accessibilityLabel("Cancella ricerca")
                }
                Button("Chiudi") {
                    isSearchFocused = false
                    showSearch = false
                    searchText = ""
                }
            }
            Text("Cerca in tutti gli anni e in tutte le etichette, anche nascoste o chiuse.")
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if isSearchFocused {
                    Spacer()
                    Button("Fine") { isSearchFocused = false }.foregroundColor(.blue)
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack {
                if showSearch { searchBar }
                List {
                    section(backup: false)
                    section(backup: true)
                }
                .listStyle(.plain)
                .environment(\.editMode, .constant(editingProjects ? .active : .inactive))

                if !isSearchFocused {
                    // ───────────── CREAZIONE PROGETTO & ETICHETTE ─────────────
                    HStack {
                        TextField("Nuovo progetto", text: $newProjectName)
                            .font(.title3)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                        Button(action: {
                            guard !newProjectName.isEmpty else { return }
                            if projectManager.addProject(name: newProjectName) { newProjectName = "" }
                        }) {
                            Text("Crea")
                                .font(.title3)
                                .foregroundColor(.green)
                                .padding(8)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color.green, lineWidth: 2)
                                )
                        }
                        .contentShape(Rectangle())

                        Button(action: { showEtichette = true }) {
                            Text("Etichette")
                                .font(.title3)
                                .foregroundColor(.red)
                                .padding(8)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color.red, lineWidth: 2)
                                )
                        }
                        .contentShape(Rectangle())
                    }
                    .padding()

                    // ───────────── EXPORT / IMPORT ─────────────
                    HStack {
                        Button(action: { showExportOpts = true }) {
                            Text("Condividi Monte Ore")
                                .font(.title3)
                                .foregroundColor(.purple)
                                .padding()
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color.purple, lineWidth: 2)
                                )
                        }
                        .contentShape(Rectangle())

                        Spacer()

                        Button(action: {
                            if projectManager.hasImportCopy { showImportOptions = true }
                            else { showImport = true }
                        }) {
                            Text("Importa File")
                                .font(.title3)
                                .foregroundColor(.orange)
                                .padding()
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(Color.orange, lineWidth: 2)
                                )
                        }
                        .contentShape(Rectangle())
                    }
                    .padding(.horizontal)
                }
            }
            .navigationBarTitle("", displayMode: .inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    ProjectEditToggleButton(isEditing: $editingProjects)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button(action: { showSettings = true }) {
                            Image(systemName: "gearshape")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(.primary)
                        }
                        .accessibilityLabel("Impostazioni")
                        .contentShape(Rectangle())

                        Button(action: { showHoursCount = true }) {
                            Image(systemName: "clock")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(.primary)
                        }
                        .accessibilityLabel("Conteggio ore")
                        .contentShape(Rectangle())

                        Button(action: {
                            withAnimation {
                                showSearch.toggle()
                            }
                            if !showSearch {
                                isSearchFocused = false
                                searchText = ""
                            }
                        }) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(.primary)
                        }
                        .accessibilityLabel(showSearch ? "Chiudi ricerca" : "Cerca progetti")
                        .contentShape(Rectangle())

                        if showHowButton {
                            Button(action: { showHow = true }) {
                                Text("Campo Base")
                                    .font(.custom("Permanent Marker", size: 20))
                                    .foregroundColor(.black)
                                    .padding(8)
                                    .background(Color.yellow)
                                    .cornerRadius(8)
                            }
                            .contentShape(Rectangle())
                        } else {
                            Button(action: { showHowButton = true }) {
                                Text("?")
                                    .font(.system(size: 40))
                                    .bold()
                                    .foregroundColor(.yellow)
                            }
                            .contentShape(Rectangle())
                        }
                    }
                }
            }
            .sheet(isPresented: $showEtichette) {
                LabelsManagerView(projectManager: projectManager)
            }
            .sheet(isPresented: $showSettings) {
                SettingsSheetView(projectManager: projectManager)
            }
            .sheet(isPresented: $showHoursCount) {
                HoursCountSheetView(projects: projectManager.projects + projectManager.backupProjects, labels: projectManager.labels)
            }
            .sheet(isPresented: $showAnniMostratiBackup) {
                AnniMostratiSheet(projectManager: projectManager) {
                    showAnniMostratiBackup = false
                }
            }
            .sheet(isPresented: $showEtichetteMostrateBackup) {
                EtichetteMostrateSheet(projectManager: projectManager, forBackup: true) {
                    showEtichetteMostrateBackup = false
                }
            }
            .sheet(isPresented: $showEtichetteMostrateCurrent) {
                EtichetteMostrateSheet(projectManager: projectManager, forBackup: false) {
                    showEtichetteMostrateCurrent = false
                }
            }
            .sheet(item: $createProjectWithLabel) { label in
                CreateProjectWithLabelSheet(projectManager: projectManager, label: label)
            }
            

            .confirmationDialog("Esporta Monte Ore", isPresented: $showExportOpts, titleVisibility: .visible) {
                Button("Backup (JSON)") {
                    do {
                        exportFile = ExportFile(url: try projectManager.getExportURL())
                    } catch { projectManager.operationError = error.localizedDescription }
                }
                Button("Esporta CSV monte ore") { showCSVExportOptions = true }
                Button("Annulla", role: .cancel) {}
            }
            .sheet(isPresented: $showCSVExportOptions, onDismiss: {
                if let file = csvToShare {
                    exportFile = file
                    csvToShare = nil
                }
            }) {
                CSVExportOptionsView(
                    projectManager: projectManager,
                    onExport: { labelID in
                        do {
                            csvToShare = ExportFile(url: try projectManager.getCSVExportURL(labelFilter: labelID))
                        } catch { projectManager.operationError = error.localizedDescription }
                        showCSVExportOptions = false
                    },
                    onCancel: { showCSVExportOptions = false }
                )
            }
            .sheet(item: $exportFile) { file in
                ActivityView(file: file) { projectManager.operationError = $0 }
            }
            .confirmationDialog("Importa dati", isPresented: $showImportOptions, titleVisibility: .visible) {
                Button("Scegli un file JSON") { showImport = true }
                Button("Ripristina copia precedente all'ultima importazione") {
                    do {
                        pendingImport = try projectManager.readImportCopy()
                        showImportConfirm = true
                    } catch { projectManager.operationError = error.localizedDescription }
                }
                Button("Annulla", role: .cancel) {}
            }
            .fileImporter(isPresented: $showImport, allowedContentTypes: [.json]) { result in
                do {
                    pendingImport = try ProjectLibrary.importFile(result.get())
                    showImportConfirm = true
                } catch { projectManager.operationError = error.localizedDescription }
            }
            .sheet(isPresented: $showImportConfirm, onDismiss: { pendingImport = nil }) {
                if let pending = pendingImport {
                    ImportConfirmationView(
                        message: "Sostituire tutti i dati con \(pending.projects.count) progetti correnti e \(pending.backupProjects.count) mensilità passate? Verrà conservata una copia dei dati attuali.",
                        importAction: {
                            if projectManager.importLibrary(pending) {
                                searchText = ""
                                showSearch = false
                                showImportConfirm = false
                            }
                        },
                        cancelAction: { showImportConfirm = false }
                    )
                    .storageErrors(projectManager)
                }
            }
            .sheet(isPresented: $showHow, onDismiss: { showHowButton = false }) {
                ComeFunzionaSheetView { showHow = false }
            }
        }
        .storageErrors(projectManager)
    }
}


// MARK: - Errori e recupero

extension ProjectLibrary {
    static func importFile(_ url: URL) throws -> ProjectLibrary {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            return try JSONDecoder().decode(ProjectLibrary.self, from: Data(contentsOf: url))
        } catch is DecodingError {
            throw StoreError("Il file non è un backup Monte Ore valido. I dati attuali sono intatti.")
        }
    }
}

private extension View {
    func storageErrors(_ manager: ProjectManager) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            if let message = manager.operationError {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(message).font(.subheadline)
                    Spacer()
                    Button("Chiudi") { manager.operationError = nil }.foregroundStyle(.white).bold()
                }
                .padding().foregroundStyle(.white).background(.red)
            }
        }
    }
}

private struct RecoveryView: View {
    @ObservedObject var manager: ProjectManager
    @State private var chooseFile = false
    @State private var confirm = false
    @State private var incoming: ProjectLibrary?

    var body: some View {
        NavigationStack {
            List {
                Section("Caricamento non riuscito") {
                    Text(manager.loadError ?? "")
                    Text("I dati originali sono stati conservati. Riprova oppure scegli una copia da ripristinare.")
                    Button("Riprova") { manager.reload() }
                }
                Section("Recupero") {
                    if manager.hasPrevious {
                        Button("Ripristina l'ultimo salvataggio precedente") {
                            incoming = nil
                            confirm = true
                        }
                    }
                    if manager.hasImportCopy {
                        Button("Ripristina copia precedente all'ultima importazione") {
                            do {
                                incoming = try manager.readImportCopy()
                                confirm = true
                            } catch { manager.operationError = error.localizedDescription }
                        }
                    }
                    Button("Scegli un backup JSON") { chooseFile = true }
                }
            }
            .navigationTitle("Monte Ore")
            .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.json]) { result in
                do {
                    incoming = try ProjectLibrary.importFile(result.get())
                    confirm = true
                } catch { manager.operationError = error.localizedDescription }
            }
            .alert("Ripristinare la copia?", isPresented: $confirm) {
                Button("Annulla", role: .cancel) {}
                Button("Ripristina") {
                    manager.operationError = nil
                    manager.recover(using: incoming)
                }
            } message: {
                Text("Le modifiche successive alla copia potrebbero non essere disponibili. I file originali verranno conservati.")
            }
        }
        .storageErrors(manager)
    }
}


// MARK: - ImportConfirmationView
struct ImportConfirmationView: View {
    let message: String
    let importAction: ()->Void
    let cancelAction: ()->Void

    var body: some View {
        VStack(spacing: 20) {
            Text("Importa File").font(.title).bold()
            Text(message).multilineTextAlignment(.center).padding()
            HStack {
                Button(action: cancelAction) {
                    Text("Annulla")
                        .foregroundColor(.red)
                        .padding()
                        .overlay(
                          RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.red, lineWidth: 2))
                }
                .contentShape(Rectangle())

                Button(action: importAction) {
                    Text("Importa")
                        .foregroundColor(.black)
                        .padding()
                        .background(Color.yellow)
                        .cornerRadius(8)
                }
                .contentShape(Rectangle())
            }
        }
        .padding()
    }
}

// MARK: - Supporting Views
struct NoNotesPromptView: View {
    var onOk: ()->Void
    var onNonCHoSbatti: ()->Void
    var body: some View {
        VStack(spacing: 20) {
            Text("Nessun progetto attivo")
                .font(.title).bold()
            Text("Per iniziare crea un progetto.")
                .multilineTextAlignment(.center)
            HStack(spacing: 20) {
                Button(action: onOk) {
                    Text("Crea Progetto")
                        .padding()
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
                .contentShape(Rectangle())
                
                /*Button(action: onNonCHoSbatti) {
                    Text("Non CHo Sbatti")
                        .padding()
                        .background(Color.orange)
                        .foregroundColor(.white)
                        .cornerRadius(8)
                }
                .contentShape(Rectangle())*/
            }
        }
        .padding()
        .background(Color.white)
        .foregroundStyle(.black)
        .cornerRadius(12)
        .shadow(radius: 8)
    }
}

struct PopupView: View {
    let message: String
    var body: some View {
        Text(message)
            .font(.headline)
            .foregroundColor(.white)
            .padding()
            .background(Color.black.opacity(0.8))
            .cornerRadius(10)
            .shadow(radius: 10)
    }
}

struct NonCHoSbattiSheetView: View {
    var onDismiss: ()->Void
    var body: some View {
        VStack(spacing: 20) {
            Text("Frate, nemmeno io...")
                .font(.custom("Permanent Marker", size: 28))
                .bold()
                .multilineTextAlignment(.center)
            Button(action: onDismiss) {
                Text("Mh")
                    .font(.title2)
                    .foregroundColor(.white)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color.green)
                    .cornerRadius(8)
            }
            .contentShape(Rectangle())
        }
        .padding(30)
    }
}

// MARK: - ContentView

struct ContentView: View {
    @ObservedObject var projectManager: ProjectManager
    @State private var showManager = false
    @State private var showNoSbatti = false
    @State private var showMedal = false
    // La selezione può cambiare in un'altra finestra mentre la nota rimane aperta.
    @State private var editingProject: Project?
    private var isEditingNote: Bool { editingProject != nil }
    @State private var showHomeSearch = false
    @State private var homeSearchCurrent = ""
    @State private var homeSearchBackup = ""
    @FocusState private var isHomeSearchFocused: Bool
    @AppStorage("medalAwarded") private var medalAwarded = false

    private var searchText: Binding<String> {
        projectManager.isBackup ? $homeSearchBackup : $homeSearchCurrent
    }

    private var query: String {
        showHomeSearch ? searchText.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    private func closeSearch() {
        isHomeSearchFocused = false
        searchText.wrappedValue = ""
        showHomeSearch = false
    }

    private func reconcileSearch(in matches: [Project]) {
        guard !isEditingNote, !showManager, !query.isEmpty else { return }
        if let first = matches.first, !matches.contains(where: { $0.id == projectManager.currentID }) {
            projectManager.select(first)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(.black)
            TextField("Filtra per titolo, note o data", text: searchText)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($isHomeSearchFocused)
            if !searchText.wrappedValue.isEmpty {
                Button(action: { searchText.wrappedValue = "" }) {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.gray)
                }
                .accessibilityLabel("Cancella filtro")
            }
            Button("Chiudi", action: closeSearch).foregroundColor(.blue)
        }
        .padding(.horizontal)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if isHomeSearchFocused {
                    Spacer()
                    Button("Fine") { isHomeSearchFocused = false }.foregroundColor(.blue)
                }
            }
        }
    }

    private func timerRow(size: CGFloat, backup: Bool) -> some View {
        HStack(spacing: 0) {
            ZStack {
                if projectManager.lock(backup: backup) != nil {
                    Button(action: {
                        if backup { projectManager.setPreference(\.lockedBackupLabelID, nil) }
                        else { projectManager.setPreference(\.lockedLabelID, nil) }
                    }) {
                        Image(systemName: "lock.fill")
                            .font(.title)
                            .frame(width: size / 2, height: size / 2)
                            .background(.white, in: Circle())
                    }
                    .accessibilityLabel("Sblocca etichetta")
                }
            }
            .frame(maxWidth: .infinity)

            if backup {
                Button(action: projectManager.returnToCurrent) {
                    Text("Torna ai progetti correnti")
                        .multilineTextAlignment(.center)
                        .frame(width: size, height: size)
                }
            } else {
                Button(action: { projectManager.tapTimer() }) {
                    Text("Pigia il tempo")
                        .font(size < 100 ? .headline : .title2)
                        .multilineTextAlignment(.center)
                        .foregroundColor(.white)
                        .frame(width: size, height: size)
                        .background(.black, in: Circle())
                }
                .disabled(projectManager.currentProject == nil)
            }

            Button(action: {
                withAnimation {
                    if showHomeSearch { closeSearch() }
                    else { showHomeSearch = true }
                }
            }) {
                let lens = max(44, size * 3 / 7)
                Image(systemName: "magnifyingglass")
                    .font(.system(size: size < 120 ? 18 : 22, weight: .bold))
                    .frame(width: lens, height: lens)
                    .background(.white, in: Circle())
                    .overlay(Circle().stroke(.black, lineWidth: 2))
            }
            .accessibilityLabel(showHomeSearch ? "Chiudi filtro" : "Filtra progetti")
            .disabled(projectManager.currentProject == nil)
            .frame(maxWidth: .infinity)
        }
        .foregroundColor(.black)
        .frame(height: size)
    }

    private func lowerRow(size: CGFloat, list: [Project]) -> some View {
        HStack {
            Button(action: { showManager = true }) {
                Text("Gestione\nProgetti")
                    .font(size < 94 ? .subheadline.bold() : .headline)
                    .multilineTextAlignment(.center)
                    .frame(width: size, height: size)
                    .background(.white, in: Circle())
                    .overlay(Circle().stroke(.black, lineWidth: 2))
            }
            Spacer()
            VStack(spacing: 0) {
                ForEach([-1, 1], id: \.self) { direction in
                    Button(action: { projectManager.step(direction, in: list) }) {
                        Image(systemName: direction < 0 ? "chevron.up" : "chevron.down")
                            .font(.title2)
                            .frame(width: size, height: size / 2)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(direction < 0 ? "Progetto precedente" : "Progetto successivo")
                }
            }
            .background(.yellow, in: Circle())
            .overlay(Rectangle().frame(height: 1).allowsHitTesting(false))
            .overlay(Circle().stroke(.black, lineWidth: 2).allowsHitTesting(false))
            .disabled(list.isEmpty)
            .opacity(list.isEmpty ? 0.55 : 1)
        }
        .foregroundColor(.black)
        .padding(.horizontal, size < 120 ? 16 : 30)
    }

    var body: some View {
        let backup = projectManager.isBackup
        let list = projectManager.navigationProjects(backup: backup, query: query)
        GeometryReader { geo in
            let compact = geo.size.height < 550
            let size: CGFloat = compact ? min(94, max(80, geo.size.height * 0.235)) : min(140, (geo.size.width - 56) / 2)
            let spacing: CGFloat = compact ? 6 : 16
            let typingInLandscape = isHomeSearchFocused && geo.size.height < 270
            VStack(spacing: spacing) {
                if let project = editingProject ?? projectManager.currentProject {
                    NoteView(project: project, projectManager: projectManager, compact: compact,
                             editingProject: $editingProject)
                        .environment(\.colorScheme, .light)
                        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .clipped()
                        .padding(.horizontal, compact || isEditingNote ? 6 : 20)
                } else {
                    NoNotesPromptView(onOk: { showManager = true }, onNonCHoSbatti: { showNoSbatti = true })
                        .frame(maxHeight: .infinity)
                }
                if showHomeSearch && projectManager.currentID != nil && !isEditingNote {
                    searchBar
                    if !query.isEmpty && list.isEmpty {
                        Text("Nessun risultato").font(.caption).foregroundStyle(.black)
                    }
                }
                if !isEditingNote && !typingInLandscape {
                    timerRow(size: size, backup: backup)
                    lowerRow(size: size, list: list)
                }
            }
            .padding(.vertical, compact ? 4 : 12)
            .frame(width: geo.size.width, height: geo.size.height)
            .background(Color(hex: "#54c0ff").ignoresSafeArea())
            .overlay {
                if showMedal {
                    PopupView(message: "Congratulazioni! Hai guadagnato la medaglia “Sbattimenti zero eh”")
                        .transition(.scale)
                }
            }
        }
        .storageErrors(projectManager)
        .sheet(isPresented: $showManager) {
            ProjectManagerView(projectManager: projectManager)
        }
        .sheet(isPresented: $showNoSbatti) {
            NonCHoSbattiSheetView {
                if !medalAwarded {
                    medalAwarded = true
                    showMedal = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                        withAnimation { showMedal = false }
                    }
                }
                showNoSbatti = false
            }
        }
        .onChange(of: query) { reconcileSearch(in: list) }
        .onChange(of: projectManager.currentID) { reconcileSearch(in: list) }
        .onChange(of: list.map(\.id)) { reconcileSearch(in: list) }
        .onChange(of: showManager) { reconcileSearch(in: list) }
        .onChange(of: isEditingNote) { reconcileSearch(in: list) }
    }
}

// MARK: - App Entry
@main
struct MyTimeTrackerApp: App {
    @StateObject private var projectManager = ProjectManager()

    var body: some Scene {
        WindowGroup {
            if projectManager.loadError != nil {
                RecoveryView(manager: projectManager)
            } else {
                ContentView(projectManager: projectManager)
            }
        }
    }
}
