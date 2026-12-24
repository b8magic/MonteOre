import SwiftUI
import UniformTypeIdentifiers
import ActivityKit
import AppIntents
import WidgetKit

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
    var giorno: String { didSet { if giorno != oldValue { timerStartedAt = nil; keepInPlace = nil } } }
    var orari: String {
        didSet {
            guard orari != oldValue else { return }
            timerStartedAt = nil
            if recalled == true || recalledPositions != nil { remapEstimates(from: oldValue) }
        }
    }
    var note: String = ""
    // I secondi distinguono due partenze nello stesso minuto. Il registro resta in HH:mm.
    var timerStartedAt: Date?
    var reported: ReportStamp?
    // Attributi separati dal testo: anche i vecchi lettori possono sommare gli orari.
    var recalled: Bool?
    // Il vecchio flag indica una riga interamente ricostruita. Solo le righe miste
    // hanno bisogno delle posizioni dei singoli intervalli, a partire da zero.
    private(set) var recalledPositions: Set<Int>?
    var keepInPlace: Bool?
    var displayedTimes: String {
        guard recalled == true || recalledPositions != nil else { return orari }
        return orari.split(whereSeparator: \.isWhitespace).enumerated().map {
            displayToken($0.element, at: $0.offset)
        }.joined(separator: " ")
    }

    func isRecalled(at position: Int) -> Bool {
        recalled == true || recalledPositions?.contains(position) == true
    }

    func displayToken(_ token: Substring, at position: Int) -> String {
        (isRecalled(at: position) ? "≈ " : "") + String(token)
    }

    fileprivate mutating func setEstimates(_ indices: Set<Int>, count: Int) {
        let all = count > 0 && indices.count == count
        recalled = all ? true : nil
        recalledPositions = all || indices.isEmpty ? nil : indices
    }

    // Modificare un orario a mano rende preciso solo quello. Tiene conto anche
    // di inserimenti, riordini e ripetizioni dello stesso identico intervallo.
    private mutating func remapEstimates(from previous: String) {
        let before = previous.split(whereSeparator: \.isWhitespace)
        let after = orari.split(whereSeparator: \.isWhitespace)
        var estimated = Set<Int>()
        var first = 0, oldEnd = before.count, newEnd = after.count
        while first < min(oldEnd, newEnd), before[first] == after[first] {
            if isRecalled(at: first) { estimated.insert(first) }
            first += 1
        }
        while oldEnd > first, newEnd > first, before[oldEnd - 1] == after[newEnd - 1] {
            oldEnd -= 1
            newEnd -= 1
            if isRecalled(at: oldEnd) { estimated.insert(newEnd) }
        }
        var occurrences: [Substring: [Int]] = [:]
        for i in (first..<oldEnd).reversed() { occurrences[before[i], default: []].append(i) }
        for i in first..<newEnd {
            if let original = occurrences[after[i]]?.popLast(), isRecalled(at: original) {
                estimated.insert(i)
            }
        }
        setEstimates(estimated, count: after.count)
    }

    enum CodingKeys: String, CodingKey {
        case id, giorno, orari, note, timerStartedAt, reported, recalled, recalledPositions, keepInPlace
    }

    init(giorno: String, orari: String, note: String = "") {
        self.giorno = giorno; self.orari = orari; self.note = note
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id     = try c.decode(UUID.self, forKey: .id)
        giorno = try c.decode(String.self, forKey: .giorno)
        orari  = try c.decode(String.self, forKey: .orari)
        note   = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        timerStartedAt = try c.decodeIfPresent(Date.self, forKey: .timerStartedAt)
        reported = try c.decodeIfPresent(ReportStamp.self, forKey: .reported)
        recalled = try c.decodeIfPresent(Bool.self, forKey: .recalled)
        recalledPositions = try c.decodeIfPresent(Set<Int>.self, forKey: .recalledPositions)
        keepInPlace = try c.decodeIfPresent(Bool.self, forKey: .keepInPlace)
    }

    var segments: [TimeSegment] {
        orari.split(whereSeparator: \.isWhitespace).enumerated().compactMap {
            TimeSegment(token: $0.element, position: $0.offset)
        }
    }

    var totalMinutes: Int {
        segments.reduce(0) { addingMinutes($0, $1.duration) }
    }
    var totalTimeString: String {
        minutesString(totalMinutes)
    }
}

struct TimeSegment: Equatable {
    let position: Int
    let start: Int
    let end: Int?
    var duration: Int { max(0, (end ?? start) - start) }

    init?(token: Substring, position: Int) {
        let parts = token.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let start = Self.minutes(parts[0]) else { return nil }
        self.start = start
        self.position = position
        if parts[1].isEmpty {
            // Un orario aperto deve essere un istante del giorno, non un termine esteso.
            guard start < 1440, let m = parts[0].split(separator: ":").last,
                  let minute = Int(m), minute < 60 else { return nil }
            end = nil
        } else {
            guard let stop = Self.minutes(parts[1]) else { return nil }
            end = stop
        }
    }

    private static func minutes(_ str: Substring) -> Int? {
        let p = str.split(separator: ":", omittingEmptySubsequences: false)
        guard p.count == 2,
              let h = Int(p[0]), let m = Int(p[1]),
              h >= 0, m >= 0, h <= (Int.max - m) / 60 else { return nil }
        return h*60 + m
    }

    static func clock(_ value: Int) -> String {
        let hours = value / 60
        return (hours < 10 ? "0" : "") + String(hours) + String(format: ":%02d", value % 60)
    }

    static func display(_ value: Int) -> String {
        let days = value / 1440
        return clock(value % 1440) + (days == 0 ? "" : " (+\(days))")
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
    var weeklyGoalMinutes: Int?
    var monthlyGoalMinutes: Int?

    // WidgetKit riceve solo il colore RGB, nei formati già usati dalla libreria.
    var liveRGB: UInt32? {
        let hex = color.trimmingCharacters(in: .alphanumerics.inverted)
        guard [3, 6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit) else { return nil }
        if hex.count == 3 {
            return UInt32(hex.map { "\($0)\($0)" }.joined(), radix: 16)
        }
        return UInt32(hex.suffix(6), radix: 16)
    }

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

    // I registri contano i minuti dell'orologio locale anche al cambio dell'ora.
    static func minute(_ time: Date, on day: Date) -> Int {
        let cal = calendar
        let days = cal.dateComponents([.day], from: day, to: cal.startOfDay(for: time)).day ?? 0
        return days * 1440 + cal.component(.hour, from: time) * 60 + cal.component(.minute, from: time)
    }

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

    static func completingYear(_ raw: String, with year: Int) -> Date? {
        guard case .failure(.missingYear) = parse(raw), (2000...2099).contains(year) else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return try? parse(value + (value.hasSuffix("/") ? "" : "/") + String(year)).get()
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

extension NoteDay {
    // Solo nella nota che si sta salvando. Non normalizzare mai il registro
    // all'apertura, durante un'importazione o mentre si sta ancora scrivendo.
    static func consolidated(_ rows: [NoteRow], on days: Set<Date>? = nil) -> [NoteRow] {
        var groups: [Date: [Int]] = [:]
        for (i, row) in rows.enumerated() {
            guard let date = row.date, days?.contains(date) != false else { continue }
            groups[date, default: []].append(i)
        }
        var result = rows, absorbed = Set<Int>()
        for (date, indices) in groups {
            var eligible: [Int] = []
            var intervals: [(start: Int, text: Substring, estimate: Bool)] = []
            var allReported = true
            var previous: ReportStamp?
            for i in indices {
                let row = rows[i]
                let tokens = row.orari.split(whereSeparator: \.isWhitespace)
                let segments = row.segments
                // Un timer deve conservare riga e posizione fino allo stop.
                // Un token incompleto resta intatto e correggibile separatamente.
                guard segments.count == tokens.count,
                      segments.allSatisfy({ ($0.end ?? -1) >= $0.start }) else { continue }
                eligible.append(i)
                for s in segments {
                    intervals.append((s.start, tokens[s.position], row.isRecalled(at: s.position)))
                }
                if !segments.isEmpty {
                    previous = previous ?? row.reported
                    if row.reported != ReportStamp(day: date, segments: segments) { allReported = false }
                }
            }
            guard let first = eligible.first else { continue }
            let ordered = intervals.sorted { $0.start < $1.start }
            if eligible.count == 1, intervals.elementsEqual(ordered, by: { $0.start == $1.start }) { continue }
            var merged = rows[first]
            merged.orari = ordered.map(\.text).joined(separator: " ")
            merged.setEstimates(Set(ordered.indices.filter { ordered[$0].estimate }), count: ordered.count)
            merged.note = eligible.map { rows[$0].note }.filter { !$0.isEmpty }.joined(separator: "\n")
            if eligible.contains(where: { rows[$0].keepInPlace == true }) { merged.keepInPlace = true }
            if let previous {
                // Il Rendiconto spunta l'intera giornata. Mai dare per trascritte
                // ore nuove solo perché una delle righe di origine era spuntata.
                let current = ReportStamp(day: date, segments: merged.segments)
                if allReported { merged.reported = current }
                else if eligible.count > 1 { merged.reported = previous.requiringReview() }
            }
            result[first] = merged
            absorbed.formUnion(eligible.dropFirst())
        }
        return absorbed.isEmpty ? result : result.indices.compactMap { absorbed.contains($0) ? nil : result[$0] }
    }
}

enum MonthTitleFormat: String, CaseIterable {
    case full = "Novembre 2026"
    case abbreviated = "Nov 26"
    case numeric = "11/26"
}

struct NoteMonth: Hashable, Comparable, Identifiable {
    let year: Int
    let month: Int
    var id: Int { year * 100 + month }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.id < rhs.id }

    init(_ date: Date) {
        let parts = NoteDay.calendar.dateComponents([.year, .month], from: date)
        year = parts.year ?? 0
        month = parts.month ?? 0
    }

    init?(year: Int?, month: Int?) {
        guard let year, let month, (2000...2099).contains(year), (1...12).contains(month) else { return nil }
        self.year = year
        self.month = month
    }

    static let names = ["Gennaio", "Febbraio", "Marzo", "Aprile", "Maggio", "Giugno",
                        "Luglio", "Agosto", "Settembre", "Ottobre", "Novembre", "Dicembre"]
    var label: String { Self.names[month - 1] }
    var title: String { "\(label) \(year)" }
    var short: String { label + String(format: " %02d", year % 100) }
    var abbreviated: String { String(label.prefix(3)) + String(format: " %02d", year % 100) }
    var numeric: String { String(format: "%02d/%02d", month, year % 100) }

    func formatted(_ format: MonthTitleFormat) -> String {
        switch format {
        case .full: return title
        case .abbreviated: return abbreviated
        case .numeric: return numeric
        }
    }
}

struct Project: Identifiable, Codable, Equatable {
    var id = UUID()
    var projectName: String
    var noteRows: [NoteRow] = []
    var labelID: UUID?
    var archiveYear: Int?
    var archiveMonth: Int?
    var seriesID: UUID?

    // L'identità della nota (id) non cambia le azioni dei timer. La serie è
    // il progetto nel tempo; mai inferirla dal nome, neppure per gli omonimi.
    var familyID: UUID { seriesID ?? id }
    var period: NoteMonth? { NoteMonth(year: archiveYear, month: archiveMonth) }
    var displayName: String { period.map { projectName + " - " + $0.title } ?? projectName }
    var name: String {
        get { period.map { projectName + " " + $0.short } ?? projectName }
        set { projectName = newValue }
    }

    enum CodingKeys: String, CodingKey {
        case id, projectName = "name", noteRows, labelID, archiveYear, archiveMonth, seriesID
    }

    init(id: UUID = UUID(), name: String, noteRows: [NoteRow] = [], labelID: UUID? = nil,
         archiveYear: Int? = nil, archiveMonth: Int? = nil, seriesID: UUID? = nil) {
        self.id = id
        self.projectName = name
        self.noteRows = noteRows
        self.labelID = labelID
        self.archiveYear = archiveYear
        self.archiveMonth = archiveMonth
        self.seriesID = seriesID
    }

    // Solo per presentare archivi precedenti alla 4.9, senza riscriverli.
    var legacyPeriod: NoteMonth? {
        if let period { return period }
        let tokens = projectName.lowercased().split(whereSeparator: \.isWhitespace)
        if tokens.count >= 2, let y = tokens.last, y.count == 2 || y.count == 4,
           let year = Int(y), let m = NoteMonth.names.firstIndex(where: { $0.lowercased() == tokens[tokens.count-2] }),
           let named = NoteMonth(year: y.count == 2 ? year + 2000 : year, month: m + 1) {
            return named
        }
        let dates = Set(noteRows.compactMap { $0.date.map(NoteMonth.init) })
        return dates.count == 1 ? dates.first : nil
    }

    var archiveSortName: String {
        guard period == nil, let m = legacyPeriod else { return projectName }
        for suffix in [" - " + m.title, " - " + m.short, " " + m.title, " " + m.short]
        where projectName.lowercased().hasSuffix(suffix.lowercased()) {
            let base = projectName.dropLast(suffix.count).trimmingCharacters(in: .whitespacesAndNewlines)
            if !base.isEmpty { return base }
        }
        return projectName
    }

    // Non aggiungere un mese dedotto dalle righe a un vecchio titolo che
    // non lo conteneva: l'abbreviazione è solo una scelta di presentazione.
    var titleMonth: NoteMonth? {
        if let period { return period }
        return archiveSortName == projectName ? nil : legacyPeriod
    }

    func archiveTitle(_ format: MonthTitleFormat) -> String {
        guard let month = titleMonth else { return displayName }
        return archiveSortName + " - " + month.formatted(format)
    }

    var totalProjectMinutes: Int {
        noteRows.reduce(0) { addingMinutes($0, $1.totalMinutes) }
    }

    var totalProjectTimeString: String {
        minutesString(totalProjectMinutes)
    }

    // Omonimi nella stessa etichetta restano progetti distinti. Mostra un
    // riferimento soltanto quando il nome da solo non basta a distinguerli.
    static func choiceNames(in projects: [Project]) -> [UUID: String] {
        struct Key: Hashable {
            let label: UUID?
            let name: String
        }
        var seen = Set<UUID>()
        let representatives = projects.filter { seen.insert($0.familyID).inserted }
        let names = Dictionary(grouping: representatives) {
            Key(label: $0.labelID, name: $0.projectName.lowercased())
        }
        var result: [UUID: String] = [:]
        for group in names.values where group.count > 1 {
            for (index, item) in group.enumerated() {
                result[item.familyID] = item.projectName + " · \(index + 1)"
            }
        }
        return result
    }

    func matches(_ query: String, archive: Bool = false) -> Bool {
        if query.isEmpty || name.localizedCaseInsensitiveContains(query) || displayName.localizedCaseInsensitiveContains(query) {
            return true
        }
        if archive, let month = titleMonth {
            let prefix = archiveSortName + " - "
            if MonthTitleFormat.allCases.contains(where: {
                (prefix + month.formatted($0)).localizedCaseInsensitiveContains(query)
            }) { return true }
        }
        return noteRows.contains {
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

// MARK: - Intervalli del registro

struct WorkInterval: Identifiable, Equatable {
    let projectID: UUID
    let familyID: UUID
    let recalled: Bool
    let projectName: String
    let labelID: UUID?
    let rowID: UUID
    let day: Date
    let segment: TimeSegment
    let startedAt: Date?

    // Anche dopo un riavvio un pulsante rimasto sullo schermo deve riferirsi
    // allo stesso intervallo, non al progetto selezionato o all'ultimo timer.
    var id: String {
        let timestamp = (startedAt ?? day).timeIntervalSinceReferenceDate.bitPattern
        return "\(projectID)/\(rowID)/\(segment.position)/\(segment.start)/\(timestamp)"
    }

    init(project: Project, row: NoteRow, day: Date, segment: TimeSegment) {
        projectID = project.id
        familyID = project.familyID
        recalled = row.isRecalled(at: segment.position)
        projectName = project.projectName
        labelID = project.labelID
        rowID = row.id
        self.day = day
        self.segment = segment
        let cal = NoteDay.calendar
        if segment.end != nil {
            startedAt = nil
        } else if let stamp = row.timerStartedAt, cal.isDate(stamp, inSameDayAs: day),
                  cal.component(.hour, from: stamp) * 60 + cal.component(.minute, from: stamp) == segment.start,
                  row.orari.split(whereSeparator: \.isWhitespace).count == segment.position + 1 {
            startedAt = stamp
        } else {
            let date = cal.date(bySettingHour: segment.start / 60, minute: segment.start % 60,
                                second: 0, of: day, matchingPolicy: .strict)
            startedAt = date.flatMap { cal.isDate($0, inSameDayAs: day) ? $0 : nil }
        }
    }

    func isActive(at now: Date) -> Bool {
        guard let startedAt else { return false }
        return startedAt <= now
    }

    // Come le note, usiamo minuti civili. Un termine alle 01:29 del
    // giorno dopo va scritto 25:29, anche al cambio di mese o di anno.
    func endMinute(at now: Date) -> Int {
        NoteDay.minute(now, on: day)
    }

    func elapsed(at now: Date) -> Int {
        max(0, endMinute(at: now) - segment.start)
    }

    // La soglia segue il cronometro (secondi reali); gli orari in nota restano civili.
    var confirmationDate: Date? {
        startedAt?.addingTimeInterval(86400)
    }

    func needsConfirmation(at now: Date) -> Bool {
        confirmationDate.map { now >= $0 } ?? false
    }

    func isOvernight(at now: Date) -> Bool {
        day < NoteDay.calendar.startOfDay(for: now)
    }

    static func open(in projects: [Project]) -> [WorkInterval] {
        var result: [WorkInterval] = []
        for project in projects {
            for row in project.noteRows where !row.orari.isEmpty {
                // Non scomporre tutte le righe chiuse dell'archivio a ogni pressione.
                let hasOpen = row.orari.hasSuffix("-") || (row.orari.contains(where: \.isWhitespace)
                    && row.orari.split(whereSeparator: \.isWhitespace).contains { $0.last == "-" })
                guard hasOpen, let day = row.date else { continue }
                for segment in row.segments where segment.end == nil {
                    result.append(WorkInterval(project: project, row: row, day: day, segment: segment))
                }
            }
        }
        return result.sorted {
            if $0.startedAt != $1.startedAt { return ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
            return $0.id < $1.id
        }
    }
}

// Gli orari rapidi conservano l'azione mostrata: una conferma tardiva
// non deve mai riavviare un cronometro già fermato dalla Live Activity.
struct DelayedPunch: Identifiable {
    let project: Project
    let day: Date
    let timer: WorkInterval?
    let closed: [TimeSegment]
    var id: UUID { project.id }
    var action: String { timer == nil ? "Avvia" : "Ferma" }

    func receipt(at time: Date) -> String {
        let verb = timer == nil ? "Avviato" : "Fermato"
        return verb + " alle " + NoteDay.string(time, format: "HH:mm")
    }

    func wheelRange(now: Date) -> ClosedRange<Date> {
        let start = timer?.startedAt ?? day
        let next = NoteDay.calendar.date(byAdding: .day, value: 1, to: day) ?? now
        return start...max(start, min(now, next.addingTimeInterval(-1)))
    }

    func wheelSelection(_ value: Date, now: Date) -> Date {
        let bounds = wheelRange(now: now)
        let minute = NoteDay.calendar.dateInterval(of: .minute, for: value)?.start ?? value
        return min(bounds.upperBound, max(minute, bounds.lowerBound))
    }

    func duration(at time: Date, now: Date) -> Int {
        timer?.elapsed(at: time) ?? max(0, NoteDay.minute(now, on: day) - NoteDay.minute(time, on: day))
    }

    func problem(at time: Date, now: Date) -> String? {
        let calendar = NoteDay.calendar
        guard day == calendar.startOfDay(for: now) else { return "È cambiato il giorno. Riapri «Pigia il tempo»." }
        guard time >= day, time <= now else { return "Scegli un orario di oggi, non nel futuro." }
        let minute = NoteDay.minute(time, on: day)
        if let timer {
            guard timer.isActive(at: time), minute >= timer.segment.start else {
                return "L'orario precede l'avvio delle \(TimeSegment.clock(timer.segment.start))."
            }
            if timer.needsConfirmation(at: now) { return "Dopo 24 ore usa «Ferma» nei cronometri attivi." }
        } else {
            let current = NoteDay.minute(now, on: day)
            guard minute <= current else { return "Con il cambio dell'ora scegli un orario precedente." }
            if closed.contains(where: { $0.duration > 0 && $0.start < current && ($0.end ?? 0) > minute }) {
                return "In questo progetto parte di quel tempo è già registrata."
            }
        }
        return nil
    }
}

struct DayGap: Identifiable, Equatable {
    let day: Date
    let start: Int
    let end: Int
    var id: String { "\(day.timeIntervalSinceReferenceDate)/\(start)/\(end)" }
    var rangeText: String { "\(TimeSegment.display(start))–\(TimeSegment.display(end))" }

    func hasElapsed(at now: Date) -> Bool {
        end <= NoteDay.minute(now, on: day)
    }
}

private extension Project {
    mutating func record(_ gap: DayGap) {
        let token = "\(TimeSegment.clock(gap.start))-\(TimeSegment.clock(gap.end))"
        // Inserisce il token senza riscrivere gli orari manuali, i separatori o le note.
        // Non spostare mai la posizione di un timer: fa parte del suo ID nella Live Activity.
        let matches = noteRows.indices.filter { noteRows[$0].date == gap.day }
        if matches.count == 1, let i = matches.first {
            let row = noteRows[i]
            let tokens = row.orari.split(whereSeparator: \.isWhitespace)
            let segments = row.segments
            if segments.count == tokens.count, segments.allSatisfy({ $0.end != nil }) {
                if let next = segments.first(where: { $0.start >= gap.end }) {
                    noteRows[i].orari.insert(contentsOf: token + " ", at: tokens[next.position].startIndex)
                } else {
                    let separator = row.orari.isEmpty || row.orari.last?.isWhitespace == true ? "" : " "
                    noteRows[i].orari += separator + token
                }
                return
            }
        }
        // Più righe: non associare il recupero a un appunto arbitrario. Non
        // inserire dopo un timer aperto: il tocco breve cerca l'ultima riga.
        let row = NoteRow(giorno: NoteDay.string(gap.day), orari: token)
        let index = matches.first { i in
            let segments = noteRows[i].segments
            return segments.isEmpty || segments.contains { $0.end == nil || $0.start >= gap.end }
        } ?? matches.last.map { $0 + 1 }
            ?? noteRows.firstIndex { ($0.date ?? .distantPast) > gap.day } ?? noteRows.endIndex
        noteRows.insert(row, at: index)
    }
}

struct DayReport {
    struct Entry: Identifiable {
        let interval: WorkInterval
        var gapBefore: Int = 0
        var overlaps = false
        var id: String { interval.id }
        var gap: DayGap? {
            guard gapBefore > 0 else { return nil }
            let end = interval.segment.start
            return DayGap(day: interval.day, start: end - gapBefore, end: end)
        }
    }

    private(set) var entries: [Entry] = []
    private(set) var registered = 0
    private(set) var covered = 0
    private(set) var provisional = 0
    private(set) var hasOpenIntervals = false
    var hasRecalledTimes: Bool { entries.contains { $0.interval.recalled && $0.interval.segment.duration > 0 } }

    init(_ intervals: [WorkInterval], now: Date) {
        let sorted = intervals.filter { $0.segment.end != nil || $0.isActive(at: now) }.sorted {
            if $0.segment.start != $1.segment.start { return $0.segment.start < $1.segment.start }
            return $0.id < $1.id
        }
        // Due frontiere: i timer aperti segnalano buchi e sovrapposizioni,
        // ma non possono aumentare né ridurre il tempo già confermato.
        var closedUntil = 0
        var visibleUntil = 0
        var furthest: Int?
        for item in sorted {
            let start = item.segment.start
            let end = item.segment.end ?? item.endMinute(at: now)
            let live = item.segment.end == nil
            if !live {
                registered = addingMinutes(registered, item.segment.duration)
                covered = addingMinutes(covered, max(0, end - max(closedUntil, start)))
                if end > start { closedUntil = max(closedUntil, end) }
            } else {
                hasOpenIntervals = true
                provisional = addingMinutes(provisional, item.elapsed(at: now))
            }
            var entry = Entry(interval: item)
            if let previous = furthest {
                // Un timer ancora aperto comprende l'istante corrente, anche
                // quando un secondo timer è partito nello stesso minuto.
                let touchingLive = start == visibleUntil && entries[previous].interval.segment.end == nil
                if (start < visibleUntil || touchingLive) && (live || end > start) {
                    entry.overlaps = true
                    entries[previous].overlaps = true
                } else if start > visibleUntil {
                    entry.gapBefore = start - visibleUntil
                }
            }
            if furthest == nil || end > visibleUntil || start > visibleUntil || (live && end == visibleUntil) {
                furthest = entries.count
                visibleUntil = max(start, end)
            }
            entries.append(entry)
        }
    }
}

enum GoalPeriod: String, CaseIterable {
    case week = "Settimana"
    case month = "Mese"

    func dates(containing date: Date) -> ClosedRange<Date> {
        var cal = NoteDay.calendar
        cal.firstWeekday = 2
        cal.minimumDaysInFirstWeek = 4
        let component: Calendar.Component = self == .week ? .weekOfYear : .month
        guard let span = cal.dateInterval(of: component, for: date),
              let last = cal.date(byAdding: .day, value: -1, to: span.end) else { return date...date }
        return span.start...last
    }

    func goal(_ label: ProjectLabel) -> Int? {
        self == .week ? label.weeklyGoalMinutes : label.monthlyGoalMinutes
    }
}

struct GoalProgress {
    let confirmed: Int
    let goal: Int
    var ratio: Double { Double(confirmed) / Double(max(1, goal)) }
    var percent: String {
        // Arrotonda al punto più vicino, ma non anticipare il traguardo.
        let value = (Double(confirmed) * 100 / Double(max(1, goal))).rounded()
        if confirmed > goal && value == 100 { return ">100%" }
        return String(format: "%.0f%%", confirmed < goal ? min(99, value) : value)
    }
    var difference: String {
        if confirmed == goal { return "Obiettivo raggiunto" }
        if confirmed > goal { return "Obiettivo superato di " + minutesString(confirmed - goal) }
        return "Mancano " + minutesString(goal - confirmed)
    }
}

// MARK: - Conteggio ore

struct HoursIndex {
    struct Group: Identifiable {
        let id: UUID
        let labelID: UUID?
        let name: String
    }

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
    private var intervals: [Date: [WorkInterval]] = [:]
    private var open: [WorkInterval] = []
    private(set) var issues: [Issue] = []
    private(set) var groups: [Group] = []

    init(projects: [Project], onlyDay: Date? = nil) {
        var seen = Set<UUID>()
        let names = onlyDay == nil ? Project.choiceNames(in: projects) : [:]
        for project in projects {
            if onlyDay == nil, seen.insert(project.familyID).inserted {
                groups.append(Group(id: project.familyID, labelID: project.labelID,
                                    name: names[project.familyID] ?? project.projectName))
            }
            for (index, row) in project.noteRows.enumerated() where !row.isEmpty {
                switch NoteDay.parse(row.giorno) {
                case .failure(let reason):
                    if onlyDay != nil { continue }
                    issues.append(Issue(projectID: project.id, rowID: row.id, projectName: project.displayName,
                                        rowNumber: index + 1, rawDate: row.giorno, reason: reason))
                case .success(let day):
                    if let onlyDay, day != onlyDay { continue }
                    for segment in row.segments {
                        let item = WorkInterval(project: project, row: row, day: day, segment: segment)
                        intervals[day, default: []].append(item)
                        if segment.end == nil { open.append(item) }
                        let current = days[day]?[project.labelID] ?? 0
                        days[day, default: [:]][project.labelID] = addingMinutes(current, segment.duration)
                    }
                }
            }
        }
        groups.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func report(for date: Date, now: Date) -> DayReport {
        DayReport(intervals[NoteDay.calendar.startOfDay(for: date)] ?? [], now: now)
    }

    func totals(on day: Date, filter: StatFilter = .all) -> [UUID?: Int] {
        switch filter {
        case .all: return days[day] ?? [:]
        case .label(let id): return [id: days[day]?[id] ?? 0]
        case .project(let id):
            var totals: [UUID?: Int] = [:]
            for item in intervals[day] ?? [] where item.familyID == id {
                totals[item.labelID] = addingMinutes(totals[item.labelID] ?? 0, item.segment.duration)
            }
            return totals
        }
    }

    func projectTotals(from: Date, to: Date) -> [UUID: Int] {
        let cal = NoteDay.calendar
        let range = cal.startOfDay(for: min(from, to))...cal.startOfDay(for: max(from, to))
        var result: [UUID: Int] = [:]
        for (day, rows) in intervals where range.contains(day) {
            for item in rows {
                result[item.familyID] = addingMinutes(result[item.familyID] ?? 0, item.segment.duration)
            }
        }
        return result
    }

    func pending(in period: ClosedRange<Date>, now: Date) -> [UUID?: Int] {
        var result: [UUID?: Int] = [:]
        for item in open where period.contains(item.day) && item.isActive(at: now) {
            result[item.labelID] = addingMinutes(result[item.labelID] ?? 0, item.elapsed(at: now))
        }
        return result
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

// MARK: - Statistiche

enum StatFilter: Equatable, Hashable {
    case all
    case label(UUID?)
    case project(UUID)
}

enum StatScale: String {
    case days = "Giorni", weeks = "Settimane", months = "Mesi"
    case calendar = "Calendario"

    func range(containing date: Date) -> ClosedRange<Date> {
        switch self {
        case .days: return GoalPeriod.week.dates(containing: date)
        case .weeks, .calendar: return GoalPeriod.month.dates(containing: date)
        case .months:
            let cal = NoteDay.calendar
            guard let year = cal.dateInterval(of: .year, for: date),
                  let end = cal.date(byAdding: .day, value: -1, to: year.end) else { return date...date }
            return year.start...end
        }
    }
}

struct HourStats {
    struct Bucket: Identifiable {
        let start: Date
        var end: Date
        var totals: [UUID?: Int] = [:]
        var minutes = 0
        var id: Date { start }
    }
    let range: ClosedRange<Date>
    var buckets: [Bucket] = []
    var days = 0
    var activeDays = 0
    var minutes = 0

    init(index: HoursIndex, scale: StatScale, date: Date, now: Date, filter: StatFilter) {
        let cal = NoteDay.calendar
        range = scale.range(containing: date)
        var day = range.lowerBound
        let today = cal.startOfDay(for: now)
        let allowed = NoteDay.allowedDates
        // I blocchi settimanali sono tagliati ai limiti del mese. I giorni
        // futuri restano visibili nel grafico ma non abbassano la media.
        while day <= range.upperBound {
            let newBucket = scale == .days || scale == .calendar || (scale == .weeks
                ? cal.component(.weekday, from: day) == 2 : cal.component(.day, from: day) == 1)
            if newBucket || buckets.isEmpty { buckets.append(Bucket(start: day, end: day)) }
            let i = buckets.count - 1
            buckets[i].end = day
            if day <= today && allowed.contains(day) {
                days += 1
                var daily = 0
                for (id, value) in index.totals(on: day, filter: filter) where value > 0 {
                    daily = addingMinutes(daily, value)
                    buckets[i].totals[id] = addingMinutes(buckets[i].totals[id] ?? 0, value)
                }
                if daily > 0 { activeDays += 1 }
                buckets[i].minutes = addingMinutes(buckets[i].minutes, daily)
                minutes = addingMinutes(minutes, daily)
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
    }

    func average(activeOnly: Bool) -> Int {
        let n = activeOnly ? activeDays : days
        guard n > 0 else { return 0 }
        return minutes / n + ((minutes % n) * 2 >= n ? 1 : 0)
    }

    // Intervalli uniformi: ad esempio 0, 2, 4, 6 h; non arrotondare le singole tacche.
    var axis: (step: Int, count: Int) {
        let maximum = buckets.map(\.minutes).max() ?? 0
        let steps = [15, 30, 60, 120, 180, 240, 300, 360, 480, 600, 720, 900, 1200, 1800, 3600]
        let step = steps.first { maximum <= $0 * 4 } ?? ((maximum / 14400 + 1) * 3600)
        return (step, max(1, maximum / step + (maximum % step == 0 ? 0 : 1)))
    }
}

// MARK: - Rendiconto

// La spunta fotografa ciò che è stato trascritto, non la nota di testo.
// Il confronto resta valido se si cambia solo il formato della data o degli orari.
struct ReportStamp: Codable, Equatable {
    let day: Int
    let times: [Int]
    private var partial: Bool?

    func requiringReview() -> ReportStamp {
        var stamp = self
        stamp.partial = true
        return stamp
    }

    init(day: Date, segments: [TimeSegment]) {
        let c = NoteDay.calendar.dateComponents([.year, .month, .day], from: day)
        self.day = (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
        times = segments.flatMap { [$0.start, $0.end ?? $0.start] }
    }
}

struct ReportRow: Identifiable, Equatable {
    struct ID: Hashable {
        let projectID, rowID: UUID
    }
    enum Status { case pending, reported, review, open, incomplete }
    let id: ID
    let name: String
    let labelID: UUID?
    let archived: Bool
    let day: Date
    let row: NoteRow
    let minutes: Int
    let status: Status
    var reported: Bool { status == .reported }
    var selectable: Bool { status != .open && status != .incomplete }

    init?(project: Project, row: NoteRow, archived: Bool) {
        let tokens = row.orari.split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty, let day = row.date else { return nil }
        let segments = row.segments
        self.id = ID(projectID: project.id, rowID: row.id)
        self.name = project.projectName
        self.labelID = project.labelID
        self.archived = archived
        self.day = day
        self.row = row
        minutes = segments.reduce(0) { addingMinutes($0, $1.duration) }
        if segments.contains(where: { $0.end == nil }) {
            status = .open
        } else if tokens.count != segments.count || minutes == 0 || segments.contains(where: { ($0.end ?? 0) < $0.start }) {
            status = .incomplete
        } else if let stamp = row.reported {
            status = stamp == ReportStamp(day: day, segments: segments) ? .reported : .review
        } else {
            status = .pending
        }
    }

    static func collect(current: [Project], past: [Project]) -> [ReportRow] {
        var result: [ReportRow] = []
        for (archived, projects) in [(false, current), (true, past)] {
            for project in projects {
                for row in project.noteRows {
                    if let item = ReportRow(project: project, row: row, archived: archived) {
                        result.append(item)
                    }
                }
            }
        }
        return result.sorted { $0.day > $1.day }
    }

    // Tornando dal registro esterno iOS aggiorna il registro dei timer.
    // Conserva la selezione in corso soltanto per righe rimaste identiche.
    static func retainedSelection(_ selected: Set<ID>, before: [ReportRow], after: [ReportRow]) -> Set<ID> {
        guard !selected.isEmpty else { return [] }
        let originals = Dictionary(uniqueKeysWithValues: before.compactMap { selected.contains($0.id) ? ($0.id, $0) : nil })
        return Set(after.compactMap { originals[$0.id] == $0 ? $0.id : nil })
    }
}

struct ReportSummary {
    enum Filter: String, CaseIterable {
        case pending = "Da riportare", all = "Tutte", reported = "Riportate"
    }
    var rows: [ReportRow] = []
    var pending = 0
    var reported = 0
    var open = 0
    var incomplete = 0

    var excludedText: String? {
        guard open + incomplete > 0 else { return nil }
        let active = open == 1 ? "1 riga aperta" : "\(open) righe aperte"
        let issues = incomplete == 1 ? "1 riga da controllare" : "\(incomplete) righe da controllare"
        let items = [open > 0 ? active : nil, incomplete > 0 ? issues : nil].compactMap { $0 }
        return "Fuori dai totali: " + items.joined(separator: ", ") + "."
    }

    init(_ records: [ReportRow], from: Date, to: Date, projects: Set<UUID>?, filter: Filter) {
        let cal = NoteDay.calendar
        let range = cal.startOfDay(for: min(from, to))...cal.startOfDay(for: max(from, to))
        for item in records where range.contains(item.day) && (projects?.contains(item.id.projectID) ?? true) {
            switch item.status {
            case .reported: reported = addingMinutes(reported, item.minutes)
            case .pending, .review: pending = addingMinutes(pending, item.minutes)
            case .open: open += 1
            case .incomplete: incomplete += 1
            }
            if filter == .all || (item.selectable && item.reported == (filter == .reported)) {
                rows.append(item)
            }
        }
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
    var openAtSelection: Bool?
    var showLocks: Bool?
    var allowCollapsing: Bool?
    var automaticPastOrder: Bool?
    var fullMonthTitles: Bool?
    var numericMonthTitles: Bool?
    var groupPastByProject: Bool?
    var expandedPastFamilies: Set<UUID>?
    // L'ordine libero è quello dei file. Il secondo ordinamento non sposta
    // quei file e conserva anche la posizione dei gruppi rimasti con un mese.
    var pastFamilyOrder: [UUID]?
    var pastMonthOrder: [UUID]?
    var opensAtSelection: Bool { openAtSelection ?? true }
    var locksVisible: Bool { showLocks ?? true }
    var groupsCanCollapse: Bool { allowCollapsing ?? true }
    var sortsPast: Bool { automaticPastOrder ?? true }
    var groupsPast: Bool { groupPastByProject ?? true }
    var monthFormat: MonthTitleFormat {
        get {
            if fullMonthTitles == true { return .full }
            return numericMonthTitles == true ? .numeric : .abbreviated
        }
        set {
            fullMonthTitles = newValue == .full
            numericMonthTitles = newValue == .numeric ? true : nil
        }
    }
    var pastMonthsVisible = true
    var selectedBackupYears: Set<Int> = []
    var hiddenBackupLabelIDs: Set<UUID> = []
    var hiddenCurrentLabelIDs: Set<UUID> = []
    var collapsedCurrentLabelIDs: Set<UUID> = []
    var collapsedBackupLabelIDs: Set<UUID> = []
    var cycleIncludesCollapsedLabels = true
    // Campo assente nell'indice 4.6 e nei relativi backup.
    var lockScreenTimers: Bool?
    // nil include anche i nuovi progetti senza doverli selezionare ogni volta.
    var reportProjectIDs: Set<UUID>?
    var showsLiveTimers: Bool { lockScreenTimers ?? true }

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

// Una famiglia contiene solo le note che hanno superato i filtri. Né il
// nome né l'anno sono chiavi: due progetti omonimi rimangono distinti.
struct ArchiveFamily: Identifiable {
    let id: UUID
    let notes: [Project]
    var name: String { notes.first?.projectName ?? "" }

    static func grouped(_ notes: [Project]) -> [Self] {
        let groups = Dictionary(grouping: notes, by: \.familyID)
        var seen = Set<UUID>()
        return notes.compactMap { project in
            let id = project.familyID
            guard seen.insert(id).inserted, let members = groups[id] else { return nil }
            return Self(id: id, notes: members)
        }
    }

    enum Link: String {
        case independent = "Indipendente", home = "In Home", archive = "Solo archivio"
    }

    func link(home: Set<UUID>) -> Link {
        if home.contains(id) { return .home }
        return notes.count > 1 || notes.first?.seriesID != nil ? .archive : .independent
    }
}

struct ArchiveOutline {
    struct Row: Identifiable {
        enum ID: Hashable { case family(UUID), note(UUID) }
        let family: ArchiveFamily
        let note: Project?
        let expanded: Bool
        var nested: Bool { note != nil && family.notes.count > 1 }
        var id: ID { note.map { .note($0.id) } ?? .family(family.id) }
    }

    let families: [ArchiveFamily]
    let rows: [Row]

    init(_ notes: [Project], expanded: Set<UUID>, searching: Bool) {
        families = ArchiveFamily.grouped(notes)
        rows = families.flatMap { group -> [Row] in
            if group.notes.count == 1 {
                return [Row(family: group, note: group.notes.first, expanded: false)]
            }
            let open = searching || expanded.contains(group.id)
            let parent = Row(family: group, note: nil, expanded: open)
            guard open else { return [parent] }
            return [parent] + group.notes.map { Row(family: group, note: $0, expanded: true) }
        }
    }

    // List restituisce le coordinate dell'elenco espanso. Un'intestazione
    // sposta l'intero blocco, un figlio non può mai uscire dalla sua Storia.
    func move(from indices: IndexSet, to offset: Int) -> (families: Bool, visible: [UUID], reordered: [UUID])? {
        guard indices.count == 1, let start = indices.first, rows.indices.contains(start),
              (0...rows.count).contains(offset) else { return nil }
        let end = offset > start ? offset - 1 : offset
        guard rows.indices.contains(end), end != start else { return nil }
        let source = rows[start], target = rows[end]
        let visible: [UUID], origin: UUID, destination: UUID
        if source.nested {
            guard source.family.id == target.family.id, let from = source.note, let to = target.note else { return nil }
            visible = source.family.notes.map(\.id)
            origin = from.id
            destination = to.id
        } else {
            visible = families.map(\.id)
            origin = source.family.id
            destination = target.family.id
        }
        guard origin != destination, let from = visible.firstIndex(of: origin),
              let to = visible.firstIndex(of: destination) else { return nil }
        var reordered = visible
        reordered.remove(at: from)
        reordered.insert(origin, at: to)
        return (!source.nested, visible, reordered)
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
        case projects, backupProjects, labels, lockedLabelID, lockedBackupLabelID, openAtSelection
        case pastMonthsVisible, selectedBackupYears, visibleBackupLabelIDs, visibleCurrentLabelIDs
        case hiddenBackupLabelIDs, hiddenCurrentLabelIDs
        case collapsedCurrentLabelIDs, collapsedBackupLabelIDs, cycleIncludesCollapsedLabels
        case lockScreenTimers, reportProjectIDs, showLocks, allowCollapsing, automaticPastOrder, fullMonthTitles
        case numericMonthTitles, groupPastByProject, expandedPastFamilies, pastFamilyOrder, pastMonthOrder
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projects = try c.decode([Project].self, forKey: .projects)
        backupProjects = try c.decode([Project].self, forKey: .backupProjects)
        labels = try c.decode([ProjectLabel].self, forKey: .labels)
        preferences.lockedLabelID = try c.decodeIfPresent(UUID.self, forKey: .lockedLabelID)
        preferences.lockedBackupLabelID = try c.decodeIfPresent(UUID.self, forKey: .lockedBackupLabelID)
        preferences.openAtSelection = try c.decodeIfPresent(Bool.self, forKey: .openAtSelection)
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
        preferences.lockScreenTimers = try c.decodeIfPresent(Bool.self, forKey: .lockScreenTimers)
        preferences.reportProjectIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .reportProjectIDs)
        preferences.showLocks = try c.decodeIfPresent(Bool.self, forKey: .showLocks)
        preferences.allowCollapsing = try c.decodeIfPresent(Bool.self, forKey: .allowCollapsing)
        preferences.automaticPastOrder = try c.decodeIfPresent(Bool.self, forKey: .automaticPastOrder)
        preferences.fullMonthTitles = try c.decodeIfPresent(Bool.self, forKey: .fullMonthTitles)
        preferences.numericMonthTitles = try c.decodeIfPresent(Bool.self, forKey: .numericMonthTitles)
        preferences.groupPastByProject = try c.decodeIfPresent(Bool.self, forKey: .groupPastByProject)
        preferences.expandedPastFamilies = try c.decodeIfPresent(Set<UUID>.self, forKey: .expandedPastFamilies)
        preferences.pastFamilyOrder = try c.decodeIfPresent([UUID].self, forKey: .pastFamilyOrder)
        preferences.pastMonthOrder = try c.decodeIfPresent([UUID].self, forKey: .pastMonthOrder)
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
        var series: [UUID: Project] = [:]
        var occupied: [UUID: Set<NoteMonth>] = [:]
        let currentIDs = Set(projects.map(\.id))
        for label in labels {
            if [label.weeklyGoalMinutes, label.monthlyGoalMinutes].compactMap({ $0 }).contains(where: { $0 <= 0 }) {
                throw StoreError("Obiettivo non valido per «\(label.title)».")
            }
        }
        for project in all {
            if project.archiveMonth != nil && project.period == nil {
                throw StoreError("Mensilità non valida per «\(project.projectName)».")
            }
            if currentIDs.contains(project.id) && (project.period != nil || project.id != project.familyID) {
                throw StoreError("Progetto corrente non valido: \(project.projectName).")
            }
            if let parent = series[project.familyID] {
                guard parent.labelID == project.labelID, parent.projectName == project.projectName else {
                    throw StoreError("Nome o etichetta incoerenti per «\(parent.projectName)».")
                }
            } else { series[project.familyID] = project }
            if let month = project.period, !occupied[project.familyID, default: []].insert(month).inserted {
                throw StoreError("Due mensilità di «\(project.projectName)» per \(month.title).")
            }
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
        let families = Set(backupProjects.map(\.familyID))
        preferences.expandedPastFamilies?.formIntersection(families)
        func clean(_ order: [UUID]?, among ids: Set<UUID>) -> [UUID]? {
            var remaining = ids
            return order?.filter { remaining.remove($0) != nil }
        }
        preferences.pastFamilyOrder = clean(preferences.pastFamilyOrder, among: families)
        if preferences.pastMonthOrder != nil {
            preferences.pastMonthOrder = clean(preferences.pastMonthOrder, among: Set(backupProjects.map(\.id)))
        }
        if var ids = preferences.reportProjectIDs {
            ids.formIntersection((projects + backupProjects).map(\.id))
            preferences.reportProjectIDs = ids.isEmpty ? nil : ids
        }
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
        guard let label, preferences.groupsCanCollapse, !preferences.cycleIncludesCollapsedLabels else { return true }
        let collapsed = backup ? preferences.collapsedBackupLabelIDs : preferences.collapsedCurrentLabelIDs
        return !collapsed.contains(label)
    }

    func canLock(_ label: UUID, backup: Bool) -> Bool {
        guard preferences.locksVisible, includesInCycle(label, backup: backup) else { return false }
        return (backup ? backupProjects : projects).contains {
            $0.labelID == label && isVisible($0, backup: backup)
        }
    }
}

// Aprire Gestione Progetti non deve modificare i filtri né salvare come
// espansi i gruppi che servono soltanto per raggiungere la nota selezionata.
struct ProjectListOpening {
    let projectID: UUID
    let backup: Bool
    var revealLabel: UUID?
    var revealFamily: UUID?

    init?(_ library: ProjectLibrary, selection: UUID?) {
        let prefs = library.preferences
        guard prefs.opensAtSelection, let selection, let project = library.item(selection) else { return nil }
        backup = library.backupProjects.contains { $0.id == selection }
        guard library.isVisible(project, backup: backup) else { return nil }
        projectID = selection
        let collapsed = backup ? prefs.collapsedBackupLabelIDs : prefs.collapsedCurrentLabelIDs
        if prefs.groupsCanCollapse, let label = project.labelID, collapsed.contains(label) {
            revealLabel = label
        }
        if backup, prefs.groupsPast, prefs.expandedPastFamilies?.contains(project.familyID) != true {
            revealFamily = project.familyID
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

// MARK: - Identità e mensilità

extension ProjectLibrary {
    var allProjects: [Project] { projects + backupProjects }

    func item(_ id: UUID) -> Project? {
        projects.first { $0.id == id } ?? backupProjects.first { $0.id == id }
    }

    func hasOtherMonths(_ project: Project) -> Bool {
        allProjects.contains { $0.id != project.id && $0.familyID == project.familyID }
    }

    private func sharesName(_ project: Project, with name: String, label: UUID?, excluding family: UUID?) -> Bool {
        guard project.labelID == label, project.familyID != family else { return false }
        let candidate = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return false }
        if project.projectName.localizedCaseInsensitiveCompare(candidate) == .orderedSame { return true }
        return project.period == nil && !projects.contains(where: { $0.id == project.id }) &&
            project.archiveSortName.localizedCaseInsensitiveCompare(candidate) == .orderedSame
    }

    func hasNamesake(_ name: String, label: UUID?, excluding family: UUID? = nil) -> Bool {
        allProjects.contains { sharesName($0, with: name, label: label, excluding: family) }
    }

    // Il nome serve solo per suggerire un'anteprima. Non associare automaticamente
    // archivi di un altro progetto ancora presente in Home o di un'altra etichetta.
    func suggestedMerge(for project: Project) -> MergeChoice? {
        let liveFamilies = Set(projects.map(\.familyID))
        guard liveFamilies.contains(project.familyID) else { return nil }
        let candidates = backupProjects.filter {
            !liveFamilies.contains($0.familyID) && !$0.noteRows.isEmpty &&
            sharesName($0, with: project.projectName, label: project.labelID, excluding: project.familyID)
        }
        guard !candidates.isEmpty else { return nil }
        return MergeChoice(sources: Set(candidates.map(\.id)), target: project.familyID)
    }

    var orderedArchives: [Project] {
        let list = preferences.sortsPast ? sortedArchives : backupProjects
        guard preferences.groupsPast else { return list }
        if preferences.sortsPast { return ArchiveFamily.grouped(list).flatMap(\.notes) }
        // Per una libreria 4.9 senza queste chiavi vale l'ordine della prima
        // occorrenza. I nuovi elementi seguono quelli posizionati a mano.
        func ordered<T: Identifiable>(_ items: [T], by ids: [UUID]?) -> [T] where T.ID == UUID {
            guard let ids, !ids.isEmpty else { return items }
            var remaining = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            let placed = ids.compactMap { remaining.removeValue(forKey: $0) }
            return placed + items.filter { remaining[$0.id] != nil }
        }
        let families = ArchiveFamily.grouped(ordered(list, by: preferences.pastMonthOrder))
        return ordered(families, by: preferences.pastFamilyOrder).flatMap(\.notes)
    }

    mutating func rememberGroupedOrder(_ notes: [Project]) {
        preferences.pastFamilyOrder = ArchiveFamily.grouped(notes).map(\.id)
        preferences.pastMonthOrder = notes.map(\.id)
    }

    private var sortedArchives: [Project] {
        // Calcola le chiavi una volta, non dentro ogni confronto. L'ordine fisico
        // resta intatto finché l'utente non trascina una riga.
        let keys = backupProjects.map { p in
            (name: p.archiveSortName, month: p.legacyPeriod?.id ?? (p.archiveYear ?? 0) * 100,
             series: p.seriesID?.uuidString ?? "")
        }
        let groups = Dictionary(grouping: backupProjects.indices, by: { backupProjects[$0].labelID })
        var ordered = backupProjects
        for slots in groups.values {
            let sorted = slots.sorted { i, j in
                let a = keys[i], b = keys[j]
                let compare = a.name.localizedStandardCompare(b.name)
                if compare != .orderedSame { return compare == .orderedAscending }
                if a.series != b.series { return a.series < b.series }
                return a.month > b.month
            }
            for (slot, index) in zip(slots, sorted) { ordered[slot] = backupProjects[index] }
        }
        return ordered
    }

    func month(of p: Project, now: Date) -> NoteMonth? {
        projects.contains(where: { $0.id == p.id }) ? NoteMonth(now) : p.legacyPeriod
    }

    func archive(in family: UUID, month: NoteMonth) -> Project? {
        backupProjects.first { $0.familyID == family && $0.legacyPeriod == month }
    }

    // Un vecchio archivio non è legato a nessun omonimo. Solo quando viene
    // usato per una nuova mensilità gli riserviamo un'identità distinta
    // dall'ID della nota, senza modificare gli altri archivi.
    mutating func seriesSource(_ source: Project) -> Project {
        guard let i = backupProjects.firstIndex(where: { $0.id == source.id }),
              backupProjects[i].seriesID == nil else { return item(source.id) ?? source }
        let id = UUID()
        let name = source.archiveSortName
        if let m = source.legacyPeriod {
            backupProjects[i].archiveMonth = m.month
            backupProjects[i].archiveYear = m.year
        }
        backupProjects[i].seriesID = id
        backupProjects[i].projectName = name
        return backupProjects[i]
    }

    // Inserimenti tardivi e rollover condividono una sola destinazione.
    mutating func destination(for source: Project, month: NoteMonth, now: Date) throws -> UUID {
        let series = source.familyID
        if month == NoteMonth(now) {
            if let current = projects.first(where: { $0.familyID == series }) { return current.id }
            if let existing = archive(in: series, month: month) { return existing.id }
            guard item(series) == nil else { throw StoreError("Impossibile creare la mensilità.") }
            projects.append(Project(id: series, name: source.projectName, labelID: source.labelID))
            return series
        }
        if let existing = archive(in: series, month: month) { return existing.id }
        let sheet = Project(name: source.projectName, labelID: source.labelID,
                            archiveYear: month.year, archiveMonth: month.month, seriesID: series)
        if preferences.reportProjectIDs?.contains(source.id) == true ||
            preferences.reportProjectIDs?.contains(series) == true {
            preferences.reportProjectIDs?.insert(sheet.id)
        }
        backupProjects.append(sheet)
        return sheet.id
    }

    mutating func append(_ rows: [NoteRow], to id: UUID, following source: UUID? = nil,
                         consolidate: Bool = true) throws {
        guard !rows.isEmpty else { return }
        try update(id) { project in
            var existing = Set(project.noteRows.map(\.id))
            for var row in rows {
                // In vecchi backup la stessa chiave può comparire in due file distinti.
                if !existing.insert(row.id).inserted { row.id = UUID() }
                project.noteRows.append(row)
            }
            if consolidate {
                project.noteRows = NoteDay.consolidated(project.noteRows, on: Set(rows.compactMap(\.date)))
            }
            project.noteRows = NoteDay.sorted(project.noteRows)
        }
        if let source, preferences.reportProjectIDs?.contains(source) == true {
            preferences.reportProjectIDs?.insert(id)
        }
    }

    mutating func rollOver(_ id: UUID, now: Date, consolidate: Bool = true) throws {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        let source = projects[i], thisMonth = NoteMonth(now)
        var groups: [NoteMonth: [NoteRow]] = [:]
        projects[i].noteRows.removeAll { row in
            guard row.keepInPlace != true, let date = row.date else { return false }
            let month = NoteMonth(date)
            guard month < thisMonth else { return false }
            groups[month, default: []].append(row)
            return true
        }
        for month in groups.keys.sorted() {
            let target = try destination(for: source, month: month, now: now)
            try append(groups[month] ?? [], to: target, following: source.id, consolidate: consolidate)
        }
    }

    func proposedMoves(_ rows: [NoteRow], from project: Project, staged: [UUID: Date] = [:],
                       now: Date) -> [MonthMove] {
        let original = Dictionary(uniqueKeysWithValues: project.noteRows.map { ($0.id, $0) })
        let current = projects.contains { $0.id == project.id }
        let period = month(of: project, now: now)
        return rows.compactMap { row in
            guard let date = row.date, original[row.id]?.date != date, staged[row.id] != date else { return nil }
            let target = NoteMonth(date)
            guard target != period, let previous = period ?? original[row.id]?.date.map(NoteMonth.init),
                  target != previous else { return nil }
            let name = current ? project.projectName : project.archiveSortName
            let details = ["Riga del " + NoteDay.string(date, format: "dd/MM/yyyy"), row.displayedTimes,
                           String(row.note.prefix(100))].filter { !$0.isEmpty }.joined(separator: "\n")
            return MonthMove(id: row.id, details: details, destination: name + " - " + target.title)
        }
    }
}

struct MonthMove: Identifiable {
    let id: UUID
    let details: String
    let destination: String
}

// Lo storico è una vista, non un'archiviazione implicita. Anche prima del
// primo "Pigia" del mese e con "Lasciala dov'è" contano le date effettive.
struct ProjectHistory {
    struct Page: Identifiable {
        let id: NoteMonth
        let presentation: Project
        let sources: [Project]
        var minutes: Int { presentation.totalProjectMinutes }
    }

    let pages: [Page]
    let totals: [Int: Int]
    let invalidCount: Int

    init(_ project: Project, in library: ProjectLibrary) {
        var groups: [NoteMonth: [(Project, NoteRow)]] = [:], invalid = 0
        var sums: [Int: Int] = [:]
        for item in library.allProjects where item.familyID == project.familyID {
            for row in item.noteRows where !row.isEmpty {
                guard let date = row.date else { invalid += 1; continue }
                let month = NoteMonth(date)
                groups[month, default: []].append((item, row))
                sums[month.year] = addingMinutes(sums[month.year] ?? 0, row.totalMinutes)
            }
        }
        pages = groups.keys.sorted().map { month in
            let entries = groups[month, default: []]
            var seen = Set<UUID>(), ids = Set<UUID>()
            let sources = entries.compactMap { seen.insert($0.0.id).inserted ? $0.0 : nil }
            var display = sources.first ?? project
            // Il titolo storico ha sempre il mese della pagina, non il suffisso
            // della prima nota legacy da cui provengono le righe.
            if library.backupProjects.contains(where: { $0.id == display.id }) {
                display.projectName = display.archiveSortName
            }
            display.noteRows = NoteDay.sorted(entries.map { _, original in
                var row = original
                if !ids.insert(row.id).inserted { row.id = UUID() }
                return row
            })
            return Page(id: month, presentation: display, sources: sources)
        }
        totals = sums
        invalidCount = invalid
    }

    func page(at month: NoteMonth?) -> Page? {
        pages.last { page in month.map { page.id <= $0 } ?? true } ?? pages.first
    }

    func adjacent(_ step: Int, to month: NoteMonth) -> Page? {
        guard let i = pages.firstIndex(where: { $0.id == month }), pages.indices.contains(i + step) else { return nil }
        return pages[i + step]
    }
}

struct LibraryUndo: Identifiable {
    let id = UUID()
    let title: String
    let before: ProjectLibrary
    let after: ProjectLibrary
    let previousSelection: UUID?
}

// MARK: - Inserimento a memoria

enum MemoryBand: String, CaseIterable {
    case morning = "Mattina", afternoon = "Pomeriggio", evening = "Sera", night = "Notte"

    var symbol: String {
        switch self {
        case .morning: return "sunrise"
        case .afternoon: return "sun.max"
        case .evening: return "sunset"
        case .night: return "moon.stars"
        }
    }

    var preferred: (start: Int, end: Int, anchor: Int) {
        switch self {
        case .morning: return (420, 780, 480)
        case .afternoon: return (780, 1140, 840)
        case .evening: return (1140, 1440, 1140)
        case .night: return (1380, 1860, 1380)
        }
    }

    func window(minutes: Int, until limit: Int) -> Range<Int> {
        let p = preferred
        let early = self == .morning || self == .afternoon
        let length = max(p.end - p.start, minutes)
        let start = early ? max(0, min(1440 - length, (p.start + p.end - length) / 2)) : p.end - length
        // Alle 10 di oggi «Sera» non può diventare una registrazione mattutina.
        return start..<max(start, min(limit, start + length))
    }

    func capacity(until limit: Int) -> Int {
        limit >= preferred.end ? 1440 : max(0, limit - preferred.start)
    }
}

struct MemoryRequest: Equatable {
    var from: Date
    var to: Date
    var minutes: Int
    var band: MemoryBand
    var includeExisting = true
    var weekdaysOnly = false
    var excluded: Set<Date> = []
    // Il lucchetto fissa il totale del giorno, non la quantità da aggiungere.
    var pinned: [Date: Int] = [:]
}

struct TimeBlock: Equatable, Hashable {
    let start: Int
    let end: Int
    var length: Int { end - start }
    var token: String { TimeSegment.clock(start) + "-" + TimeSegment.clock(end) }
    var display: String {
        let finish = end == 1440 ? "24:00" : TimeSegment.display(end)
        return TimeSegment.display(start) + "–" + finish
    }

    func clipped(_ bounds: Range<Int>) -> TimeBlock? {
        let a = max(bounds.lowerBound, start), b = min(bounds.upperBound, end)
        return a < b ? TimeBlock(start: a, end: b) : nil
    }

    static func union(_ blocks: [TimeBlock]) -> [TimeBlock] {
        var merged: [TimeBlock] = []
        for block in blocks.sorted(by: { $0.start < $1.start }) where block.length > 0 {
            if let last = merged.last, last.end >= block.start {
                merged[merged.count - 1] = TimeBlock(start: last.start, end: max(last.end, block.end))
            } else { merged.append(block) }
        }
        return merged
    }

    static func take(_ spaces: [TimeBlock], minutes: Int, anchor: Int) -> [TimeBlock] {
        func start(_ range: TimeBlock, _ length: Int) -> Int {
            min(max(range.start, anchor), range.end - length)
        }
        let sorted = spaces.sorted { a, b in
            if a.length >= minutes, b.length >= minutes {
                return abs(start(a, minutes) - anchor) < abs(start(b, minutes) - anchor)
            }
            return a.length > b.length
        }
        var left = minutes, blocks: [TimeBlock] = []
        for space in sorted where left > 0 {
            let duration = min(left, space.length)
            let begin = start(space, duration)
            blocks.append(TimeBlock(start: begin, end: begin + duration))
            left -= duration
        }
        return blocks
    }
}

// L'indice conserva l'inizio civile della riga anche per un 23:00-25:29.
// Per i conflitti, invece, l'intervallo occupa anche la mattina successiva.
struct MemoryIndex {
    struct Occupation {
        let name: String
        let start: Int
        let end: Int?
    }
    private var recorded: [Date: Int] = [:]
    private var busy: [Occupation] = []
    let family: UUID
    let revision: UUID

    static func minute(_ day: Date) -> Int {
        NoteDay.minute(day, on: NoteDay.allowedDates.lowerBound)
    }

    init(projects: [Project], family: UUID, revision: UUID = UUID()) {
        self.family = family
        self.revision = revision
        for p in projects {
            for row in p.noteRows {
                guard let date = row.date else { continue }
                let base = Self.minute(date)
                for s in row.segments {
                    if p.familyID == family {
                        recorded[date] = addingMinutes(recorded[date] ?? 0, s.duration)
                    }
                    guard s.end == nil || s.duration > 0 else { continue }
                    busy.append(Occupation(name: p.projectName, start: addingMinutes(base, s.start),
                                           end: s.end.map { addingMinutes(base, $0) }))
                }
            }
        }
        busy.sort { $0.start < $1.start }
    }

    func minutes(_ date: Date) -> Int { recorded[date] ?? 0 }

    func occupancy(_ dates: [Date], now: Date) -> [Date: [(String, TimeBlock)]] {
        guard let first = dates.first else { return [:] }
        let origin = Self.minute(first), instant = origin + NoteDay.minute(now, on: first)
        var result: [Date: [(String, TimeBlock)]] = [:]
        var active: [Occupation] = [], cursor = 0
        for (i, date) in dates.enumerated() {
            let day = origin + 1440 * i
            while cursor < busy.count, busy[cursor].start < day + 1860 {
                active.append(busy[cursor])
                cursor += 1
            }
            active.removeAll { ($0.end ?? instant) <= day }
            result[date] = active.compactMap { item in
                let block = TimeBlock(start: item.start - day, end: (item.end ?? instant) - day)
                return block.clipped(0..<1860).map { (item.name, $0) }
            }
        }
        return result
    }
}

struct MemoryPlan: Equatable {
    struct Day: Identifiable, Equatable {
        let date: Date
        let existing: Int
        let enabled: Bool
        let fixed: Int?
        var cap: Int
        var addition = 0
        var slots: [TimeBlock] = []
        var overlap = 0
        var conflicts: [String] = []
        var id: Date { date }
        var total: Int { addingMinutes(existing, addition) }
        var token: String { slots.map(\.token).joined(separator: " ") }
        var newRow: NoteRow {
            var row = NoteRow(giorno: NoteDay.string(date), orari: token)
            row.recalled = true
            return row
        }

        func places(for band: MemoryBand, minutes: Int, busy: [(String, TimeBlock)], until limit: Int)
            -> (free: [TimeBlock], used: [TimeBlock]) {
            let window = band.window(minutes: minutes, until: limit)
            let used = TimeBlock.union(busy.compactMap { $0.1.clipped(window) })
            var first = window.lowerBound, free: [TimeBlock] = []
            for block in used {
                if block.start > first { free.append(TimeBlock(start: first, end: block.start)) }
                first = block.end
            }
            if first < window.upperBound { free.append(TimeBlock(start: first, end: window.upperBound)) }
            return (free, used)
        }

        mutating func place(band: MemoryBand, busy: [(String, TimeBlock)], until limit: Int) {
            let anchor = band.preferred.anchor
            let window = places(for: band, minutes: addition, busy: busy, until: limit)
            let first = TimeBlock.take(window.free, minutes: addition, anchor: anchor)
            overlap = addition - first.reduce(0) { $0 + $1.length }
            slots = TimeBlock.union(first + TimeBlock.take(window.used, minutes: overlap, anchor: anchor))
            if overlap > 0 {
                for (title, block) in busy {
                    for slot in slots {
                        if let shared = block.clipped(slot.start..<slot.end) {
                            conflicts.append(title + " · " + shared.display)
                        }
                    }
                }
            }
        }
    }

    let request: MemoryRequest
    let family: UUID
    let revision: UUID
    private(set) var days: [Day] = []
    private(set) var existing = 0
    private(set) var added = 0
    private(set) var error: String?
    var total: Int { addingMinutes(existing, added) }
    var inserted: [Day] { days.filter { $0.addition > 0 } }
    var overlap: Int { days.reduce(0) { $0 + $1.overlap } }
    var byMonth: [(NoteMonth, Int)] {
        let months = Dictionary(grouping: inserted) { NoteMonth($0.date) }
        return months.keys.sorted().map { month in
            (month, months[month, default: []].reduce(0) { $0 + $1.addition })
        }
    }

    init(_ request: MemoryRequest, index: MemoryIndex, now: Date) {
        self.request = request
        family = index.family
        revision = index.revision
        let cal = NoteDay.calendar
        let start = cal.startOfDay(for: request.from), end = cal.startOfDay(for: request.to)
        guard start <= end, NoteDay.allowedDates.contains(start), NoteDay.allowedDates.contains(end),
              end <= now else { error = "Scegli date valide, fino a oggi."; return }
        guard let span = cal.dateComponents([.day], from: start, to: end).day, span < 366 else {
            error = "Seleziona al massimo 366 giorni per volta."; return
        }
        let dates = (0...span).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        var limits: [Date: Int] = [:]
        for date in dates {
            let old = index.minutes(date)
            existing = addingMinutes(existing, old)
            if request.weekdaysOnly, [1, 7].contains(cal.component(.weekday, from: date)) { continue }
            let enabled = !request.excluded.contains(date)
            let limit = min(1860, max(0, NoteDay.minute(now, on: date)))
            limits[date] = limit
            days.append(Day(date: date, existing: old, enabled: enabled,
                            fixed: enabled ? request.pinned[date] : nil, cap: request.band.capacity(until: limit)))
        }
        guard days.contains(where: \.enabled) else { error = "Scegli almeno un giorno per le nuove ore."; return }
        guard (1...1440*366).contains(request.minutes) else { error = "Inserisci una durata valida."; return }
        var remaining = request.minutes - (request.includeExisting ? existing : 0)
        guard remaining > 0 else {
            error = remaining == 0 ? "Totale già raggiunto." : "Il totale è inferiore alle ore già segnate. Nessuna riga sarà cancellata."
            return
        }
        let flexible = days.indices.filter { days[$0].enabled && days[$0].fixed == nil }
        for i in days.indices {
            guard let fixed = days[i].fixed else { continue }
            guard fixed >= days[i].existing, fixed <= 1440, fixed - days[i].existing <= days[i].cap else {
                error = "Rivedi la durata fissata: non può togliere ore già segnate né includere ore future."
                return
            }
            days[i].addition = fixed - days[i].existing
            remaining -= days[i].addition
            guard remaining >= 0 else { error = "Le giornate fissate superano il totale."; return }
        }
        if flexible.isEmpty && remaining > 0 {
            error = "Sblocca una giornata per distribuire le ore rimaste."; return
        }
        guard remaining <= flexible.reduce(0, { $0 + days[$1].cap }) else {
            error = "Non ci sono abbastanza ore trascorse in questa fascia. Cambia fascia, data o durata."; return
        }
        let occupied = index.occupancy(dates, now: now)
        balance(flexible, minutes: remaining)
        let band = request.band
        // Se un giorno è occupato, prima di proporre sovrapposizioni prova a
        // ridistribuire sugli altri, senza toccare le durate fissate.
        for i in flexible {
            let d = days[i], busy = occupied[d.date] ?? [], limit = limits[d.date] ?? 0
            let normal = band.preferred.end - band.preferred.start
            let spaces = d.places(for: band, minutes: d.addition, busy: busy, until: limit)
            let free = d.addition > normal && !spaces.used.isEmpty
                ? d.places(for: band, minutes: 0, busy: busy, until: limit).free : spaces.free
            days[i].cap = free.reduce(0) { $0 + $1.length }
        }
        if flexible.contains(where: { days[$0].addition > days[$0].cap }),
           flexible.reduce(0, { $0 + days[$1].cap }) >= remaining {
            balance(flexible, minutes: remaining)
        }
        for i in days.indices where days[i].addition > 0 {
            let date = days[i].date
            days[i].place(band: band, busy: occupied[date] ?? [], until: limits[date] ?? 0)
            guard days[i].slots.reduce(0, { $0 + $1.length }) == days[i].addition else {
                error = "Non è possibile inserire l'intera durata. Rivedi le date."; return
            }
            added += days[i].addition
        }
        if added != request.minutes - (request.includeExisting ? existing : 0) {
            error = "Ripartizione incompleta. Nessuna riga verrà inserita."
        }
    }

    // Alza insieme i totali giornalieri più bassi, a passi di 5 minuti
    // quando possibile. Il resto in minuti non si perde per arrotondamento.
    private mutating func balance(_ indices: [Int], minutes: Int) {
        guard !indices.isEmpty else { return }
        let step = minutes >= indices.count * 5 && indices.allSatisfy {
            days[$0].existing % 5 == 0 && days[$0].cap % 5 == 0
        } ? 5 : 1
        let baseline = indices.map { days[$0].existing }.min() ?? 0
        func allocation(_ d: Day, _ level: Int) -> Int {
            min(d.cap, max(0, step * level - (d.existing - baseline)))
        }
        var lo = 0, hi = minutes / step + 1441
        // Valori manuali estremi non devono mandare in overflow la ricerca.
        hi = max(hi, indices.map { min(Int.max / step - 1, addingMinutes(days[$0].existing - baseline, days[$0].cap) / step) }.max() ?? 0)
        while lo < hi {
            let mid = lo + (hi - lo) / 2 + (hi - lo) % 2
            if indices.reduce(0, { $0 + allocation(days[$1], mid) }) <= minutes { lo = mid }
            else { hi = mid - 1 }
        }
        var left = minutes
        for i in indices {
            let n = allocation(days[i], lo)
            days[i].addition = n
            left -= n
        }
        for i in indices.reversed() where left > 0 {
            let d = days[i]
            guard d.addition < d.cap, d.existing - baseline == lo * step - d.addition else { continue }
            let take = min(step, left, d.cap - d.addition)
            days[i].addition += take
            left -= take
        }
    }
}

extension ProjectManager {
    func memoryProjects(for project: Project, draftRows: [NoteRow]?) -> [Project] {
        var projects = library.allProjects
        if let draftRows, let i = projects.firstIndex(where: { $0.id == project.id }) {
            projects[i].noteRows = draftRows
        }
        return projects
    }

    func memoryIndex(for project: Project, draftRows: [NoteRow]? = nil) -> MemoryIndex {
        MemoryIndex(projects: memoryProjects(for: project, draftRows: draftRows),
                    family: project.familyID, revision: timeRevision)
    }

    // L'anteprima nell'editor comprende anche le righe non ancora salvate.
    // La convalida è la stessa del salvataggio diretto, ma non scrive sul disco.
    func checkMemory(_ plan: MemoryPlan, for source: Project, draftRows: [NoteRow]? = nil,
                     allowOverlap: Bool, now: Date) throws {
        guard let original = library.item(source.id), original.familyID == plan.family,
              original.projectName == source.projectName, plan.revision == timeRevision,
              draftRows == nil || original.noteRows == source.noteRows else {
            throw StoreError("Il registro è cambiato. Ricontrolla l'anteprima.")
        }
        let fresh = MemoryPlan(plan.request, index: memoryIndex(for: original, draftRows: draftRows), now: now)
        if let error = fresh.error { throw StoreError(error) }
        guard fresh == plan, plan.added > 0 else { throw StoreError("Gli orari sono cambiati. Ricontrolla l'anteprima.") }
        guard plan.overlap == 0 || allowOverlap else { throw StoreError("Conferma gli orari sovrapposti.") }
    }

    @discardableResult
    func recordMemory(_ plan: MemoryPlan, for source: Project, allowOverlap: Bool = false,
                      now: Date = Date()) -> Bool {
        batch("Inserimento a memoria") { data in
            try checkMemory(plan, for: source, allowOverlap: allowOverlap, now: now)
            guard let original = data.item(source.id) else { throw StoreError("Progetto non disponibile.") }
            let groups = Dictionary(grouping: plan.inserted) { NoteMonth($0.date) }
            let entry = groups.keys.contains(where: { $0 != data.month(of: original, now: now) })
                ? data.seriesSource(original) : original
            for month in groups.keys.sorted() {
                let target = try data.destination(for: entry, month: month, now: now)
                try data.append(groups[month, default: []].map(\.newRow), to: target, following: source.id)
            }
        }
    }
}

// MARK: - Riunione manuale degli archivi

struct MergeChoice: Equatable {
    var sources: Set<UUID> = []
    var target: UUID?
    var name = ""
    var excluded: Set<ReportRow.ID> = []
    var corrections: [ReportRow.ID: Date] = [:]
    var confirmed: Set<NoteMonth> = []
}

// I nomi servono per i suggerimenti e il controllo dei doppioni.
// Una destinazione esistente si sceglie sempre per ID.
struct MergeDestinations {
    let suggestions: [String]
    let home: [Project]
    let archived: [Project]
    let matchingIDs: Set<UUID>
    let displayNames: [UUID: String]
    private let homeByName: [String: UUID]
    private let archiveByName: [String: UUID]

    private static func key(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }

    static func nameInUse(_ name: String, among options: [Project]) -> Bool {
        let candidate = key(name)
        return !candidate.isEmpty && options.contains { key($0.projectName) == candidate }
    }

    private static func sourceName(_ project: Project) -> String {
        let name = project.projectName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard project.period == nil, project.seriesID == nil else { return name }
        let baseName = project.archiveSortName
        if baseName != project.projectName { return baseName }
        // Anche una vecchia nota rinominata a mano può contenere " - Mag 25"
        // o " - 05/25". Non troncare mai il nome reale di una Storia.
        guard let dash = name.range(of: " - ", options: .backwards) else { return name }
        let suffix = name[dash.upperBound...].lowercased()
        let parts = suffix.split(separator: suffix.contains("/") ? "/" : " ", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[1].count == 2, parts[1].allSatisfy(\.isNumber) else { return name }
        let isMonth = suffix.contains("/")
            ? parts[0].count == 2 && parts[0].allSatisfy(\.isNumber) && (1...12).contains(Int(parts[0]) ?? 0)
            : NoteMonth.names.contains { $0.lowercased().prefix(3) == parts[0] }
        let base = name[..<dash.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return isMonth && !base.isEmpty ? base : name
    }

    init(sources: [Project], options: [Project], homeIDs: Set<UUID>) {
        var keys = Set<String>()
        suggestions = sources.compactMap { project in
            let name = Self.sourceName(project)
            return !name.isEmpty && keys.insert(Self.key(name)).inserted ? name : nil
        }
        let matches = Set(options.filter { keys.contains(Self.key($0.projectName)) }.map(\.id))
        matchingIDs = matches
        displayNames = Project.choiceNames(in: options)
        let ranked = options.filter { matches.contains($0.id) } + options.filter { !matches.contains($0.id) }
        home = ranked.filter { homeIDs.contains($0.id) }
        archived = ranked.filter { !homeIDs.contains($0.id) }
        func firstByName(_ items: [Project]) -> [String: UUID] {
            Dictionary(items.map { (Self.key($0.projectName), $0.id) }, uniquingKeysWith: { first, _ in first })
        }
        homeByName = firstByName(home)
        archiveByName = firstByName(archived)
    }

    func existing(_ name: String) -> (id: UUID, caption: String)? {
        let key = Self.key(name)
        guard !key.isEmpty else { return nil }
        if let id = homeByName[key] {
            return (id, archiveByName[key] == nil ? "Vedi in Home" : "Già in Home e in archivio")
        }
        if let id = archiveByName[key] { return (id, "Vedi in archivio") }
        return nil
    }
}

struct MergeReview {
    struct Line: Identifiable {
        let source: Project
        let original: NoteRow
        let row: NoteRow
        let selected: Bool
        var id: ReportRow.ID { .init(projectID: source.id, rowID: row.id) }
        var month: NoteMonth? { row.date.map(NoteMonth.init) }
    }
    struct Section: Identifiable {
        let id: NoteMonth
        let lines: [Line]
        let existing: [NoteRow]
        let conflictIDs: Set<ReportRow.ID>
        var chosen: [Line] { lines.filter(\.selected) }
        var needsReview: Bool {
            !chosen.isEmpty && (!existing.isEmpty || Set(chosen.map(\.source.id)).count > 1 || !conflictIDs.isEmpty)
        }
        var minutes: Int {
            (existing + chosen.map(\.row)).reduce(0) { addingMinutes($0, $1.totalMinutes) }
        }
    }

    let sources: [Project]
    var title = ""
    var label: UUID?
    var destination: Project?
    var invalid: [Line] = []
    var months: [Section] = []
    var problem: String?
    var ready: Bool { problem == nil }
    var selectedCount: Int { months.reduce(0) { $0 + $1.chosen.count } }

    static func targets(_ data: ProjectLibrary, label: UUID?, excluding ids: Set<UUID>) -> [Project] {
        var seen = Set<UUID>()
        let excluded = Set(data.backupProjects.filter { ids.contains($0.id) }.map(\.familyID))
        let current = Set(data.projects.map(\.id))
        return data.allProjects.filter {
            $0.labelID == label && !excluded.contains($0.familyID) &&
            ($0.period != nil || current.contains($0.id)) && seen.insert($0.familyID).inserted
        }
    }

    init(_ choice: MergeChoice, in data: ProjectLibrary, now: Date) {
        sources = data.backupProjects.filter { choice.sources.contains($0.id) }
        guard let source = sources.first, sources.count == choice.sources.count,
              sources.allSatisfy({ $0.labelID == source.labelID }) else {
            problem = "Scegli solo note della stessa etichetta."; return
        }
        label = source.labelID
        let options = Self.targets(data, label: label, excluding: choice.sources)
        if let id = choice.target {
            guard let p = options.first(where: { $0.id == id }) else {
                problem = "Scegli un progetto della stessa etichetta."; return
            }
            destination = p
            title = p.projectName
        } else {
            title = choice.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { problem = "Inserisci il nome del progetto."; return }
            if MergeDestinations.nameInUse(title, among: options) {
                problem = "Il progetto esiste: selezionalo tra le destinazioni."; return
            }
        }
        var groups: [NoteMonth: [Line]] = [:]
        for project in sources {
            for original in project.noteRows {
                var row = original
                let key = ReportRow.ID(projectID: project.id, rowID: original.id)
                if let date = choice.corrections[key], NoteDay.allowedDates.contains(date) {
                    row.giorno = NoteDay.string(date)
                }
                let line = Line(source: project, original: original, row: row, selected: !choice.excluded.contains(key))
                if let month = line.month { groups[month, default: []].append(line) }
                else { invalid.append(line) }
            }
        }

        // Il controllo si limita alle righe scelte e al progetto di destinazione.
        // Due attività notturne possono incontrarsi anche fra mesi consecutivi.
        let existing = destination.map { target in
            data.allProjects.filter { $0.familyID == target.familyID && !choice.sources.contains($0.id) }
        } ?? []
        var byMonth: [NoteMonth: [NoteRow]] = [:]
        for project in existing {
            for row in project.noteRows {
                if let date = row.date { byMonth[NoteMonth(date), default: []].append(row) }
            }
        }
        let conflicts = Self.conflicts(groups.values.flatMap { $0 }.filter(\.selected), with: existing)
        for key in groups.keys.sorted() {
            let lines = groups[key, default: []].sorted {
                ($0.row.date ?? .distantPast) < ($1.row.date ?? .distantPast)
            }
            months.append(Section(id: key, lines: lines,
                                  existing: byMonth[key, default: []],
                                  conflictIDs: Set(lines.map(\.id)).intersection(conflicts)))
        }
        if invalid.contains(where: \.selected) {
            problem = "Correggi le date indicate o deseleziona le righe per lasciarle dove sono."
        } else if selectedCount == 0 {
            problem = "Non ci sono righe da riunire."
        } else if months.contains(where: { $0.needsReview && !choice.confirmed.contains($0.id) }) {
            problem = "Controlla e conferma i mesi segnalati."
        }
    }

    fileprivate static func conflicts(_ lines: [Line], with existing: [Project]) -> Set<ReportRow.ID> {
        struct Span {
            let id: ReportRow.ID
            let start: Int
            let end: Int
        }
        var spans: [Span] = []
        func collect(_ row: NoteRow, source: UUID) {
            guard let day = row.date else { return }
            let minute = MemoryIndex.minute(day)
            for s in row.segments where s.end == nil || s.duration > 0 {
                spans.append(Span(id: .init(projectID: source, rowID: row.id),
                                  start: addingMinutes(minute, s.start),
                                  end: s.end.map { addingMinutes(minute, $0) } ?? Int.max))
            }
        }
        for item in lines { collect(item.row, source: item.source.id) }
        for p in existing { for row in p.noteRows { collect(row, source: p.id) } }
        var result = Set<ReportRow.ID>(), active: [Span] = []
        for span in spans.sorted(by: { $0.start < $1.start }) {
            active.removeAll { $0.end <= span.start }
            for other in active where span.id != other.id {
                result.insert(other.id)
                result.insert(span.id)
            }
            active.append(span)
        }
        return result
    }
}

// A differenza del rollover al primo tocco, il comando nelle impostazioni
// valuta ogni progetto per intero. Non spezza mai una nota mista.
struct ClosedMonthsPlan: Identifiable {
    struct Entry: Identifiable {
        let project: Project
        let months: [NoteMonth]
        let reason: String?
        let existing: [NoteMonth]
        let overlaps: [String]
        var id: UUID { project.id }
        var needsReview: Bool { !overlaps.isEmpty }
    }

    let id = UUID()
    let original: ProjectLibrary
    let current: NoteMonth
    let entries: [Entry]
    var unchanged: [Entry] { entries.filter { $0.reason != nil } }
    var eligible: [Entry] { entries.filter { $0.reason == nil } }

    func selected(reviewed: Set<UUID>) -> [Entry] {
        eligible.filter { !$0.needsReview || reviewed.contains($0.id) }
    }

    init(_ data: ProjectLibrary, now: Date = Date()) {
        original = data
        let month = NoteMonth(now)
        current = month
        let archives = Dictionary(grouping: data.backupProjects, by: \.familyID)
        entries = data.projects.compactMap { project in
            let rows = project.noteRows
            guard !rows.isEmpty else { return nil }
            let dates = rows.compactMap(\.date)
            let months = Set(dates.map(NoteMonth.init)).sorted()
            let reason: String?
            if rows.contains(where: { $0.segments.contains { $0.end == nil } }) {
                reason = "Cronometro aperto"
            } else if dates.count != rows.count {
                reason = "Data da correggere"
            } else if rows.contains(where: { $0.keepInPlace == true }) {
                reason = "Riga lasciata qui per scelta"
            } else if months.contains(where: { $0 > month }) {
                reason = "Contiene date future"
            } else if months.contains(month) {
                reason = months.count > 1 ? "Mesi passati e mese corrente" : "Mese corrente"
            } else if rows.contains(where: { row in
                let parts = row.segments
                return parts.count != row.orari.split(whereSeparator: \.isWhitespace).count ||
                    parts.contains { ($0.end ?? -1) < $0.start }
            }) {
                reason = "Orario da controllare"
            } else { reason = nil }
            guard reason == nil else {
                return Entry(project: project, months: months, reason: reason, existing: [], overlaps: [])
            }
            let previous = archives[project.familyID] ?? []
            let occupied = Set(previous.compactMap(\.legacyPeriod))
            let lines = rows.map { MergeReview.Line(source: project, original: $0, row: $0, selected: true) }
            let conflicts = MergeReview.conflicts(lines, with: previous)
            let warnings = lines.filter { conflicts.contains($0.id) }.map {
                $0.row.giorno + " · " + $0.row.displayedTimes
            }
            return Entry(project: project, months: months, reason: nil,
                         existing: months.filter(occupied.contains), overlaps: warnings)
        }
    }
}

extension ProjectManager {
    @discardableResult
    func archiveClosedMonths(_ plan: ClosedMonthsPlan, reviewed: Set<UUID> = [], now: Date = Date()) -> Bool {
        batch("Archivia mesi conclusi") { data in
            guard data == plan.original, plan.current == NoteMonth(now) else {
                throw StoreError("Il registro o il mese è cambiato. Riapri l’anteprima.")
            }
            let selected = plan.selected(reviewed: reviewed)
            guard !selected.isEmpty else { throw StoreError("Nessuna mensilità da archiviare.") }
            for entry in selected {
                // Trasferimento puro: non fondere appunti, spunte o possibili
                // duplicati con le righe già presenti nella destinazione.
                try data.rollOver(entry.id, now: now, consolidate: false)
                guard data.item(entry.id)?.noteRows.isEmpty == true else {
                    throw StoreError("Impossibile archiviare l’intero progetto. Riapri l’anteprima.")
                }
            }
        }
    }

    @discardableResult
    func unite(_ choice: MergeChoice, comparedTo original: ProjectLibrary, now: Date = Date()) -> Bool {
        batch("Riunione progetti") { data in
            guard original == data else { throw StoreError("Il registro è cambiato. Riapri Riunisci progetti.") }
            let review = MergeReview(choice, in: data, now: now)
            if let problem = review.problem { throw StoreError(problem) }
            let selected = Set(review.months.flatMap(\.chosen).map(\.id))
            let touched = Set(selected.map(\.projectID))
            let family = review.destination ?? Project(name: review.title, labelID: review.label)
            for i in data.backupProjects.indices {
                let id = data.backupProjects[i].id
                guard touched.contains(id) else { continue }
                data.backupProjects[i].noteRows.removeAll { selected.contains(.init(projectID: id, rowID: $0.id)) }
                // Dopo una riunione parziale un vecchio archivio misto può avere un solo anno.
                data.backupProjects[i].setLegacyYearIfNeeded()
            }
            data.backupProjects.removeAll { touched.contains($0.id) && $0.noteRows.isEmpty }
            for section in review.months where !section.chosen.isEmpty {
                let dest = try data.destination(for: family, month: section.id, now: now)
                let rows = section.chosen.map { entry in
                    var row = entry.row
                    row.keepInPlace = nil
                    return row
                }
                // La riunione manuale deve mantenere esattamente le righe controllate
                // nell'anteprima, inclusi eventuali doppioni da verificare.
                try data.append(rows, to: dest, consolidate: false)
                if section.chosen.contains(where: { data.preferences.reportProjectIDs?.contains($0.source.id) == true }) {
                    data.preferences.reportProjectIDs?.insert(dest)
                }
            }
        }
    }
}

// MARK: - Gestione progetti

final class ProjectManager: ObservableObject {
    struct TimerFocus: Equatable {
        let token = UUID()
        let projectID: UUID
        let rowID: UUID
    }

    @Published private(set) var library = ProjectLibrary() {
        didSet {
            if oldValue.projects != projects || oldValue.backupProjects != backupProjects {
                refreshTimerCandidates()
            }
            onLibraryChange?()
        }
    }
    private(set) var timerCandidates: [WorkInterval] = []
    private(set) var timeRevision = UUID()
    var onLibraryChange: (() -> Void)?
    @Published private(set) var currentID: UUID?
    @Published private(set) var timerFocus: TimerFocus?
    @Published private(set) var loadError: String?
    @Published var operationError: String?
    @Published private(set) var lastBatch: LibraryUndo?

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
            lastBatch = nil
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
        let all = projects + (preferences.pastMonthsVisible ? backupProjects : [])
        select(all.first { $0.id == id } ?? navigationProjects(backup: false).first
               ?? projects.first ?? navigationProjects(backup: true).first)
    }

    func select(_ project: Project?) {
        if let project, !projects.contains(where: { $0.id == project.id }),
           !backupProjects.contains(where: { $0.id == project.id }) { return }
        clearTimerFocus()
        currentID = project?.id
        defaults.set(currentID?.uuidString, forKey: "lastProjectId")
    }

    func clearTimerFocus() {
        if timerFocus != nil { timerFocus = nil }
    }

    @discardableResult
    func showTimerOnHome(_ id: String, now: Date = Date()) -> Bool {
        guard let timer = activeTimers(now: now).first(where: { $0.id == id }),
              let project = library.item(timer.projectID) else { return false }
        // Navigazione esplicita, anche con etichetta nascosta o un filtro
        // incompatibile. Non cambia né i filtri né l'elenco della freccia gialla.
        select(project)
        timerFocus = TimerFocus(projectID: project.id, rowID: timer.rowID)
        return true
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
            if importing { lastBatch = nil }
            library = next
            return true
        } catch {
            operationError = "Modifica non salvata. \(error.localizedDescription)"
            return false
        }
    }

    func setPreference<T>(_ key: WritableKeyPath<ProjectPreferences, T>, _ value: T) {
        let visible = preferences.pastMonthsVisible
        if commit({ library in
            let grouped = library.preferences.groupsPast
            library.preferences[keyPath: key] = value
            if grouped && !library.preferences.groupsPast && library.preferences.pastFamilyOrder == nil {
                library.rememberGroupedOrder(library.backupProjects)
            }
        }), visible, !preferences.pastMonthsVisible, isBackup {
            returnToCurrent()
        }
    }

    @discardableResult
    func undoBatch(_ token: LibraryUndo) -> Bool {
        guard lastBatch?.id == token.id else {
            operationError = "Questa operazione non è più annullabile."
            return false
        }
        guard commit({ data in
            guard data == token.after else {
                throw StoreError("I dati sono cambiati dopo questa operazione. Per conservare le modifiche successive non è possibile annullarla.")
            }
            data = token.before
        }) else { return false }
        lastBatch = nil
        selectInitialProject(token.previousSelection)
        return true
    }

    private func batch(_ title: String, _ change: (inout ProjectLibrary) throws -> Void) -> Bool {
        let initial = library, selection = currentID
        guard commit(change), initial != library else { return false }
        lastBatch = LibraryUndo(title: title, before: initial, after: library, previousSelection: selection)
        if let selection, library.item(selection) == nil { selectInitialProject(nil) }
        return true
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
                let oldName = item.projectName
                change(&item)
                if oldName != item.projectName {
                    item.projectName = item.projectName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !item.projectName.isEmpty else { throw StoreError("Inserisci il nome del progetto.") }
                }
            }
            guard let changed = data.item(project.id) else { return }
            for i in data.projects.indices where data.projects[i].familyID == changed.familyID {
                data.projects[i].projectName = changed.projectName
                data.projects[i].labelID = changed.labelID
            }
            for i in data.backupProjects.indices where data.backupProjects[i].familyID == changed.familyID {
                data.backupProjects[i].projectName = changed.projectName
                data.backupProjects[i].labelID = changed.labelID
            }
        }
    }

    @discardableResult
    func setReported(_ selected: [ReportRow], reported: Bool) -> Bool {
        guard !selected.isEmpty else { return false }
        return commit { data in
            let stale = StoreError("Le righe sono cambiate. Ricontrolla la selezione nel rendiconto.")
            let groups = Dictionary(grouping: selected) { $0.id.projectID }
            for (projectID, items) in groups {
                try data.update(projectID) { project in
                    let indices = Dictionary(uniqueKeysWithValues: project.noteRows.indices.map { (project.noteRows[$0].id, $0) })
                    for item in items {
                        guard project.projectName == item.name, project.labelID == item.labelID,
                              item.selectable, item.reported != reported,
                              let i = indices[item.id.rowID], project.noteRows[i] == item.row else { throw stale }
                        project.noteRows[i].reported = reported ? ReportStamp(day: item.day, segments: item.row.segments) : nil
                    }
                }
            }
        }
    }

    func saveRows(_ rows: [NoteRow], for original: Project,
                  moves: [UUID: Bool] = [:], staged: [UUID: Date] = [:], now: Date = Date()) -> Bool {
        commit { data in
            guard let source = data.item(original.id), source.familyID == original.familyID,
                  Set(rows.map(\.id)).count == rows.count,
                  staged.keys.allSatisfy({ id in !original.noteRows.contains { $0.id == id } }) else {
                throw StoreError("La nota non corrisponde più a quella aperta.")
            }
            let proposed = Set(data.proposedMoves(rows, from: original, staged: staged, now: now).map(\.id))
            guard moves.isEmpty || Set(moves.keys) == proposed else {
                throw StoreError("La destinazione è cambiata. Controlla le date e riprova.")
            }
            var byMonth: [NoteMonth: [NoteRow]] = [:]
            var retained: [NoteRow] = []
            let sourceMonth = data.month(of: original, now: now)
            for var row in rows where !row.isEmpty {
                if let date = row.date, date == staged[row.id], NoteMonth(date) != sourceMonth {
                    byMonth[NoteMonth(date), default: []].append(row)
                    continue
                }
                if let move = moves[row.id], let date = row.date {
                    if move {
                        row.keepInPlace = nil
                        byMonth[NoteMonth(date), default: []].append(row)
                        continue
                    }
                    row.keepInPlace = true
                }
                retained.append(row)
            }
            var targets: [NoteMonth: UUID] = [:]
            let entry = byMonth.isEmpty ? source : data.seriesSource(source)
            for month in byMonth.keys.sorted() {
                targets[month] = try data.destination(for: entry, month: month, now: now)
            }
            try data.update(original.id) { item in
                guard item.noteRows == original.noteRows else {
                    throw StoreError("La nota è cambiata durante la modifica. Per non sovrascrivere i nuovi dati, riapri la nota e controlla le righe.")
                }
                item.noteRows = NoteDay.sorted(NoteDay.consolidated(retained))
            }
            for (month, id) in targets {
                try data.append(byMonth[month] ?? [], to: id, following: source.id)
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

    func refreshTimerCandidates() {
        timerCandidates = WorkInterval.open(in: projects + backupProjects)
        if let focus = timerFocus, !timerCandidates.contains(where: {
            $0.projectID == focus.projectID && $0.rowID == focus.rowID
        }) { clearTimerFocus() }
        timeRevision = UUID()
    }

    func activeTimers(now: Date = Date()) -> [WorkInterval] {
        timerCandidates.filter { $0.isActive(at: now) }
    }

    func isProjectRunning(_ project: Project, now: Date = Date()) -> Bool {
        timerCandidates.contains { $0.projectID == project.id && $0.isActive(at: now) }
    }

    func delayedPunch(now: Date = Date()) -> DelayedPunch? {
        guard let project = currentProject, !isBackup else { return nil }
        let day = NoteDay.calendar.startOfDay(for: now)
        let rows = project.noteRows.filter { $0.date == day }
        let today = timerCandidates.filter { $0.projectID == project.id && $0.day == day }
        let timer = today.first { $0.isActive(at: now) }
        if timer == nil, !today.isEmpty || rows.contains(where: {
            $0.orari.split(whereSeparator: \.isWhitespace).contains { $0.hasSuffix("-") }
        }) {
            operationError = "L'avvio di oggi non è valido o è nel futuro. Controlla la nota."
            return nil
        }
        let closed = rows.flatMap(\.segments).filter { $0.end != nil }
        return DelayedPunch(project: project, day: day, timer: timer, closed: closed)
    }

    func delayedProblem(_ request: DelayedPunch, at time: Date, now: Date) -> String? {
        guard currentProject == request.project, !isBackup else {
            return "Il progetto o il cronometro è cambiato. Riapri «Pigia il tempo»."
        }
        return request.problem(at: time, now: now)
    }

    @discardableResult
    func applyDelayed(_ request: DelayedPunch, at time: Date, now: Date = Date()) -> Bool {
        if let message = delayedProblem(request, at: time, now: now) {
            operationError = message
            return false
        }
        let initial = library, selection = currentID
        let saved: Bool
        if let timer = request.timer { saved = stopTimer(timer.id, now: time) }
        else { saved = tapTimer(now: time) }
        guard saved, initial != library else { return false }
        // Ripristina anche un eventuale cambio mese o una fusione di righe;
        // non basta rimuovere l'ultimo orario dal testo.
        lastBatch = LibraryUndo(title: request.receipt(at: time), before: initial,
                                after: library, previousSelection: selection)
        return true
    }

    @discardableResult
    func fillGap(_ gap: DayGap, in projectID: UUID, now: Date = Date()) -> Bool {
        commit { data in
            // Un editor o una Live Activity può aver coperto parte del buco nel frattempo.
            let index = HoursIndex(projects: data.projects + data.backupProjects, onlyDay: gap.day)
            guard gap.hasElapsed(at: now),
                  index.report(for: gap.day, now: now).entries.contains(where: { $0.gap == gap }) else {
                throw StoreError("Questo intervallo non è più disponibile. Controlla la giornata.")
            }
            try data.update(projectID) {
                $0.record(gap)
                $0.noteRows = NoteDay.consolidated($0.noteRows, on: [gap.day])
            }
        }
    }

    @discardableResult
    func stopTimer(_ id: String, now: Date = Date(), confirmLong: Bool = false) -> Bool {
        guard let item = timerCandidates.first(where: { $0.id == id && $0.isActive(at: now) }),
              confirmLong || !item.needsConfirmation(at: now) else { return false }
        return commit { data in
            try data.update(item.projectID) { project in
                let stale = StoreError("Il cronometro è cambiato. Controlla la riga prima di riprovare.")
                guard let index = project.noteRows.firstIndex(where: { $0.id == item.rowID }) else { throw stale }
                let row = project.noteRows[index]
                guard let day = row.date, let segment = row.segments.first(where: {
                    $0.position == item.segment.position && $0.end == nil
                }), WorkInterval(project: project, row: row, day: day, segment: segment).id == id else {
                    throw stale
                }
                let minute = item.endMinute(at: now)
                guard minute >= segment.start else {
                    throw StoreError("L'ora attuale precede l'inizio. Correggi l'orario nella nota.")
                }
                // Modificare il solo token selezionato, anche con più trattini aperti.
                let tokens = row.orari.split(whereSeparator: \.isWhitespace)
                var text = row.orari
                text.insert(contentsOf: TimeSegment.clock(minute), at: tokens[segment.position].endIndex)
                project.noteRows[index].orari = text
                if segment.position < tokens.count - 1 {
                    project.noteRows[index].timerStartedAt = row.timerStartedAt
                }
                project.noteRows = NoteDay.consolidated(project.noteRows, on: [day])
            }
        }
    }

    @discardableResult
    func tapTimer(now: Date = Date()) -> Bool {
        guard let id = currentID, let index = projects.firstIndex(where: { $0.id == id }) else { return false }
        let cal = NoteDay.calendar
        let today = cal.startOfDay(for: now)
        let time = NoteDay.string(now, format: "HH:mm")
        return commit { data in
            try data.rollOver(id, now: now)
            var current = data.projects[index]
            // Una riga trasferita o riunita può essere stata aggiunta dopo la partenza.
            let running = current.noteRows.lastIndex {
                $0.orari.hasSuffix("-") && $0.recalled != true && $0.date == today
            }
            if let i = running ?? current.noteRows.lastIndex(where: { $0.date == today && $0.recalled != true }) {
                if current.noteRows[i].orari.hasSuffix("-") {
                    current.noteRows[i].orari += time
                    current.noteRows = NoteDay.consolidated(current.noteRows, on: [today])
                } else {
                    current.noteRows[i].orari += (current.noteRows[i].orari.isEmpty ? "" : " ") + time + "-"
                    current.noteRows[i].timerStartedAt = now
                }
            } else {
                var row = NoteRow(giorno: NoteDay.string(today), orari: time + "-")
                row.timerStartedAt = now
                current.noteRows.append(row)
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
                var transferred = row
                transferred.keepInPlace = nil
                dest.noteRows.append(transferred)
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

    @discardableResult
    func setGoals(_ label: ProjectLabel, week: Int?, month: Int?) -> Bool {
        commit { data in
            guard let index = data.labels.firstIndex(where: { $0.id == label.id }),
                  data.labels[index].weeklyGoalMinutes == label.weeklyGoalMinutes,
                  data.labels[index].monthlyGoalMinutes == label.monthlyGoalMinutes else {
                throw StoreError("Gli obiettivi sono cambiati. Riapri l'etichetta prima di riprovare.")
            }
            data.labels[index].weeklyGoalMinutes = week
            data.labels[index].monthlyGoalMinutes = month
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

    func togglePastFamily(_ id: UUID) {
        var ids = preferences.expandedPastFamilies ?? []
        if !ids.insert(id).inserted { ids.remove(id) }
        setPreference(\.expandedPastFamilies, ids)
    }

    func moveArchive(_ outline: ArchiveOutline, indices: IndexSet, offset: Int) {
        guard preferences.groupsPast, let move = outline.move(from: indices, to: offset) else { return }
        commit { data in
            let list = data.orderedArchives
            let families = ArchiveFamily.grouped(list)
            let visible = Set(move.visible)
            var order = move.families ? families.map(\.id) : list.map(\.id)
            let slots = order.indices.filter { visible.contains(order[$0]) }
            let current = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
            guard slots.map({ order[$0] }) == move.visible,
                  outline.families.allSatisfy({ group in
                      group.notes.allSatisfy {
                          current[$0.id]?.familyID == group.id && current[$0.id]?.labelID == $0.labelID
                      }
                  }) else {
                throw StoreError("Elenco modificato. Riprova il riordino.")
            }
            for (slot, id) in zip(slots, move.reordered) { order[slot] = id }
            data.rememberGroupedOrder(list)
            if move.families { data.preferences.pastFamilyOrder = order }
            else { data.preferences.pastMonthOrder = order }
            data.preferences.automaticPastOrder = false
        }
    }

    func moveProjects(_ group: [Project], backup: Bool, indices: IndexSet, offset: Int) {
        guard !(backup && preferences.groupsPast),
              indices.allSatisfy(group.indices.contains), (0...group.count).contains(offset) else { return }
        let ids = Set(group.map(\.id))
        commit { data in
            var list = backup ? data.orderedArchives : data.projects
            let slots = list.indices.filter { ids.contains(list[$0].id) }
            var ordered = slots.map { list[$0] }
            guard ordered.map(\.id) == group.map(\.id) else {
                throw StoreError("Elenco modificato. Riprova il riordino.")
            }
            ordered.move(fromOffsets: indices, toOffset: offset)
            for (slot, item) in zip(slots, ordered) { list[slot] = item }
            if backup {
                data.backupProjects = list
                data.preferences.automaticPastOrder = false
            } else { data.projects = list }
        }
    }

    // MARK: - Visualizzazione e navigazione

    func availableBackupYears() -> [Int] {
        Set(backupProjects.compactMap(\.archiveYear)).sorted()
    }

    func grouped(backup: Bool, includeHidden: Bool = false, query: String = "") -> [Project] {
        let list = (backup ? library.orderedArchives : projects).filter { project in
            (includeHidden || library.isVisible(project, backup: backup)) && project.matches(query, archive: backup)
        }
        let groups = Dictionary(grouping: list, by: \.labelID)
        return (groups[nil] ?? []) + labels.flatMap { groups[$0.id] ?? [] }
    }

    func displayedBackupProjects() -> [Project] { grouped(backup: true) }

    func lock(backup: Bool) -> UUID? {
        guard preferences.locksVisible else { return nil }
        return backup ? preferences.lockedBackupLabelID : preferences.lockedLabelID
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
                txt += "\(escape(p.displayName)),\(p.totalProjectTimeString)\n"
                for r in p.noteRows {
                    txt += "\(escape(r.giorno)),,\(r.totalTimeString),\(escape(r.displayedTimes)),\(escape(r.note))\n"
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
    @State private var confirmFamily = false

    private func save() {
        if projectManager.update(project, change: { $0.labelID = selectedID }) {
            presentationMode.wrappedValue.dismiss()
        }
    }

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
                        if projectManager.library.hasOtherMonths(project) { confirmFamily = true }
                        else { save() }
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
            .alert("Cambiare etichetta a tutte le mensilità?", isPresented: $confirmFamily) {
                Button("Annulla", role: .cancel) {}
                Button("Conferma", action: save)
            } message: {
                Text("Anche le ore passate di \(project.projectName) verranno conteggiate sotto la nuova etichetta.")
            }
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
    @State private var nameInUse = false

    private func rename() {
        if projectManager.update(project, change: { $0.name = newName }) {
            presentationMode.wrappedValue.dismiss()
        }
    }

    init(project: Project, projectManager: ProjectManager) {
        self.project = project
        self.projectManager = projectManager
        _newName = State(initialValue: project.projectName)
    }

    var body: some View {
        VStack(spacing: 30) {
            VStack {
                Text("Rinomina progetto").font(.headline)
                if projectManager.library.hasOtherMonths(project) {
                    Text("Il nome cambia in tutte le mensilità.").font(.footnote).foregroundStyle(.secondary)
                }
                TextField("Nuovo nome", text: $newName)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .padding(.horizontal)
                Button(action: {
                    if newName != project.projectName,
                       projectManager.library.hasNamesake(newName, label: project.labelID, excluding: project.familyID) {
                        nameInUse = true
                    } else { rename() }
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
                .alert("Esiste già un progetto con questo nome", isPresented: $nameInUse) {
                    Button("Rinomina e tieni separati", action: rename)
                    Button("Annulla", role: .cancel) {}
                } message: {
                    Text("Rinominare non unisce le Storie. Per collegare le mensilità passate, usa «Riunisci progetti» e scegli come destinazione il progetto già esistente.")
                }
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
                      title: Text(projectManager.library.hasOtherMonths(project) ? "Elimina solo questa mensilità" : "Elimina progetto"),
                      message: Text("Sei sicuro di voler eliminare \(project.displayName)?"),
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

// Una sola grafia per tutto l'archivio. La larghezza può cambiare
// leggermente il corpo del testo, ma mai il formato del mese.
private struct MonthlyTitle: View {
    let name: String
    let month: NoteMonth
    let format: MonthTitleFormat

    var body: some View {
        let title = name + " - " + month.title
        if format == .full {
            Text(title)
        } else {
            let line = Text(name) + Text(" - " + month.formatted(format)).font(.subheadline)
            ViewThatFits(in: .horizontal) {
                Text(name).fixedSize().hidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .leading) {
                        line.lineLimit(1).allowsTightening(true).minimumScaleFactor(0.72)
                    }
                line
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
        }
    }
}

private struct ArchiveHeader: View {
    let family: ArchiveFamily
    let expanded: Bool
    let searching: Bool
    @ObservedObject var manager: ProjectManager
    let toggle: () -> Void
    @State private var assignLabel = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let running = family.notes.contains { manager.isProjectRunning($0) }
        Button {
            if !searching { toggle() }
        } label: {
            HStack(spacing: 7) {
                Text(family.name).fontWeight(.medium).multilineTextAlignment(.leading)
                if !searching {
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: expanded)
                }
                Spacer(minLength: 0)
                Text("\(family.notes.count) mesi").font(.subheadline).fixedSize()
                    .foregroundStyle(running ? Color.black : Color.secondary)
            }
            .foregroundStyle(running ? Color.black : Color.primary)
            .padding(.horizontal, 10).frame(minHeight: 44)
            .background(running ? Color.yellow : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((searching ? "" : (expanded ? "Comprimi " : "Espandi ")) + family.name)
        .accessibilityValue("\(family.notes.count) mesi" + (running ? ", cronometro attivo" : ""))
        .accessibilityRemoveTraits(searching ? .isButton : [])
        .contextMenu {
            Button("Etichetta", systemImage: "tag") { assignLabel = true }
        }
        .sheet(isPresented: $assignLabel) {
            if let project = family.notes.first {
                LabelAssignmentView(project: project, projectManager: manager)
            }
        }
        .onDrag { NSItemProvider(object: (family.notes.first?.id.uuidString ?? "") as NSString) }
    }
}
// MARK: - ProjectRowView
struct ProjectRowView: View {
    let project: Project
    let isBackupRow: Bool
    @ObservedObject var projectManager: ProjectManager
    var editingProjects: Bool
    var nested = false

    @State private var isHighlighted = false
    @State private var showSheet      = false

    var body: some View {
        let running = projectManager.isProjectRunning(project)
        let selected = projectManager.preferences.opensAtSelection && projectManager.currentID == project.id

        HStack(spacing: 0) {
            Button(action: {
                projectManager.select(project)
                withAnimation(.easeIn(duration: 0.2)) { isHighlighted = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    isHighlighted = false
                }
            }) {
                HStack {
                    if nested {
                        VStack(alignment: .leading, spacing: 2) {
                            if selected {
                                Text(project.projectName).font(.caption.weight(.semibold))
                                    .multilineTextAlignment(.leading).accessibilityHidden(true)
                            }
                            HStack {
                                let month = project.legacyPeriod
                                Text(month?.formatted(projectManager.preferences.monthFormat) ?? project.projectName)
                                    .accessibilityLabel(project.displayName)
                                Spacer(minLength: 4)
                                Text(project.totalProjectTimeString).monospacedDigit().font(.subheadline)
                                    .foregroundStyle(running ? Color.black : Color.secondary)
                            }
                        }
                    } else if isBackupRow, let month = project.titleMonth {
                        MonthlyTitle(name: project.archiveSortName, month: month,
                                     format: projectManager.preferences.monthFormat)
                    } else { Text(project.displayName) }
                    if !nested { Spacer(minLength: 0) }
                }
                .foregroundColor(running ? .black : .primary)
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
                .padding(.leading, nested ? 24 : 0)
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .disabled(projectManager.lock(backup: isBackupRow).map { $0 != project.labelID } ?? false)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .buttonStyle(PlainButtonStyle())
            .contentShape(Rectangle())

            if !nested || editingProjects {
                Divider().frame(width: 1).background(Color.gray)
                Button(action: { showSheet = true }) {
                    if nested {
                        Image(systemName: "ellipsis.circle")
                            .accessibilityLabel("Rinomina o Elimina")
                            .frame(width: 44, height: 44)
                    } else {
                        Text(editingProjects ? "Rinomina o Elimina" : "Etichetta")
                            .font(.footnote)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 10)
                    }
                }
                .foregroundColor(.blue)
                .buttonStyle(.plain)
                .contentShape(Rectangle())
            }
        }
        .background(running ? Color.yellow : (isHighlighted ? Color.gray.opacity(0.3) : Color.clear))
        .background(selected ? Color.blue.opacity(0.09) : Color.clear)
        .overlay(alignment: .leading) {
            if selected {
                Capsule().fill(Color.blue).frame(width: 3).padding(.vertical, 8)
            }
        }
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
    @State private var dropped: Project?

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
        if hasInSection && projectManager.preferences.locksVisible {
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
        if hasInSection, projectManager.preferences.groupsCanCollapse, let onToggleCollapse = onToggleCollapse {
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
                    if let item = list.first(where: { $0.id == uuid }), item.labelID != label.id {
                        if projectManager.library.hasOtherMonths(item) { dropped = item }
                        else { projectManager.update(item) { $0.labelID = label.id } }
                    }
                }
            }
            return true
        }
        .alert(item: $dropped) { item in
            Alert(title: Text("Spostare tutte le mensilità?"),
                  message: Text("Anche le ore passate di \(item.projectName) verranno conteggiate in \(label.title)."),
                  primaryButton: .default(Text("Conferma")) {
                      projectManager.update(item) { $0.labelID = label.id }
                  }, secondaryButton: .cancel(Text("Annulla")))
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
                                        Text(p.displayName)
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
                                        Text(p.archiveTitle(projectManager.preferences.monthFormat))
                                            .accessibilityLabel(p.displayName)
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
    var focusRowID: UUID? = nil
    var focusToken: UUID? = nil
    var startEditing = false
    var onHistory: (() -> Void)? = nil
    var storyMonth: NoteMonth? = nil
    @State private var didPresentEditor = false
    private var isEditingNote: Bool { editingProject != nil }
    @State private var editedRows: [NoteRow] = []
    @State private var isFullscreenEdit = false
    @State private var moveRowRequest: NoteRow?
    @State private var showMoveSuccess = false

    @State private var calendarRow: NoteRow?
    @State private var selectedDay = Date()
    @State private var showingMemory = false
    @State private var stagedDates: [UUID: Date] = [:]
    @State private var pendingMoves: [MonthMove] = []
    @State private var proposed: MonthMove?
    @State private var decisions: [UUID: Bool] = [:]
    @State private var saving = false

    private func requestSave() {
        guard !saving else { return }
        saving = true
        decisions = [:]
        pendingMoves = projectManager.library.proposedMoves(editedRows, from: project,
                                                            staged: stagedDates, now: Date())
        advanceSave()
    }

    private func advanceSave() {
        guard isEditingNote, saving else { return }
        if !pendingMoves.isEmpty {
            proposed = pendingMoves.removeFirst()
        } else {
            saving = false
            if projectManager.saveRows(editedRows, for: project, moves: decisions, staged: stagedDates) {
                stagedDates.removeAll()
                editingProject = nil
                isFullscreenEdit = false
            }
        }
    }

    private func decide(_ move: MonthMove, transfer: Bool) {
        decisions[move.id] = transfer
        proposed = nil
        if pendingMoves.isEmpty { advanceSave(); return }
        // Lascia terminare la chiusura dell'avviso prima della prossima riga.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { advanceSave() }
    }

    private var memoryDate: Date {
        if let focusRowID, let day = project.noteRows.first(where: { $0.id == focusRowID })?.date { return day }
        if projectManager.backupProjects.contains(where: { $0.id == project.id }) {
            return project.noteRows.compactMap(\.date).max() ?? Date()
        }
        return Date()
    }

    private var headingMonth: NoteMonth? {
        if let storyMonth { return storyMonth }
        if let period = project.period { return period }
        guard projectManager.backupProjects.contains(where: { $0.id == project.id }) else { return nil }
        return project.titleMonth
    }

    @ViewBuilder private var heading: some View {
        if let month = headingMonth {
            VStack(alignment: .leading, spacing: 3) {
                MonthlyTitle(name: storyMonth != nil ? project.projectName : project.archiveSortName, month: month,
                             format: projectManager.preferences.monthFormat)
                    .font(.title3.bold())
                    .lineLimit(compact ? 1 : 3)
                    .underline(true, color: projectNameColor)
                Text(project.totalProjectTimeString).font(.headline.monospacedDigit())
            }.foregroundStyle(.black)
        } else {
            Text("\(project.displayName): \(project.totalProjectTimeString)")
                .font(.title3.bold()).lineLimit(compact ? 1 : 3)
                .underline(true, color: projectNameColor).foregroundColor(.black)
        }
    }

    @ViewBuilder private var title: some View {
        if let onHistory, !isEditingNote {
            Button(action: onHistory) {
                HStack(spacing: 5) {
                    heading.multilineTextAlignment(.leading)
                    if storyMonth == nil {
                        Image(systemName: "clock.arrow.circlepath").font(.subheadline).foregroundStyle(.black)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            .accessibilityHint(storyMonth == nil ? "Apri storia del progetto" : "Esci da Storia")
            .accessibilityIdentifier("projectHistory")
        } else { heading }
    }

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
            if stagedDates[row.id] != nil {
                if row.recalled == true || row.recalledPositions != nil {
                    Text("≈").font(.title2.bold()).foregroundStyle(.blue)
                        .frame(width: 34, height: 38)
                        .accessibilityLabel("A memoria, da salvare")
                } else {
                    Image(systemName: "square.and.arrow.down").font(.body).foregroundStyle(.blue)
                        .frame(width: 34, height: 38).accessibilityLabel("Da salvare")
                }
            } else {
                Button {
                    moveRowRequest = row
                } label: {
                    Image(systemName: "arrow.up.right.circle").frame(width: 34, height: 38)
                }
                .disabled(row.isEmpty)
                .accessibilityLabel("Sposta riga")
            }
            Button(role: .destructive) {
                stagedDates[row.id] = nil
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
                    TextField("Note", text: binding.note, axis: .vertical)
                        .lineLimit(1...4).textFieldStyle(.roundedBorder)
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
                        rowEditor($row)
                            .overlay {
                                if row.id == focusRowID {
                                    RoundedRectangle(cornerRadius: 10).stroke(.blue, lineWidth: 2)
                                        .allowsHitTesting(false)
                                }
                            }
                            .id(row.id)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: editedRows.last?.id, initial: true) { old, last in
                if old == last, let focusRowID, editedRows.contains(where: { $0.id == focusRowID }) {
                    proxy.scrollTo(focusRowID, anchor: .leading)
                } else if let last { proxy.scrollTo(last, anchor: .bottomLeading) }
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
            if storyMonth.map({ month in
                projectManager.activeTimers().contains { $0.familyID == project.familyID && NoteMonth($0.day) == month }
            }) ?? projectManager.isProjectRunning(project) {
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
                        title
                    }
                    Spacer(minLength: 0)
                    if isEditingNote {
                        VStack {
                            Button(action: requestSave) {
                                Text("Salva").foregroundColor(.blue)
                            }
                            .contentShape(Rectangle())
                            .alert(item: $proposed) { move in
                                Alert(title: Text("Verrà trasferita in \(move.destination)"),
                                      message: Text(move.details),
                                      primaryButton: .default(Text("Conferma")) { decide(move, transfer: true) },
                                      secondaryButton: .default(Text("Lasciala dov'è")) { decide(move, transfer: false) })
                            }

                            Button(action: {
                                stagedDates.removeAll()
                                editingProject = nil
                                isFullscreenEdit = false
                            }) {
                                Text("Annulla").foregroundColor(.red)
                            }
                            .contentShape(Rectangle())
                        }
                        .font(.body)
                        .fixedSize()
                    } else if storyMonth != nil {
                        Button { onHistory?() } label: {
                            Text("Storia")
                                .font(.subheadline.bold()).padding(.horizontal, 14).frame(height: 36)
                                .foregroundStyle(.black).background(.white, in: Capsule())
                        }.fixedSize().accessibilityLabel("Esci da Storia")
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

                            Button { showingMemory = true } label: {
                                Label("A memoria", systemImage: "clock.badge.plus")
                                    .font(.subheadline.bold()).frame(minHeight: 40)
                            }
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
                                    HStack(spacing: 5) {
                                        Text(row.giorno)
                                            .font(.system(size: 14))
                                            .minimumScaleFactor(0.8)
                                            .frame(minWidth: 67, minHeight: 60, alignment: .leading)
                                        Divider().frame(height: 60)
                                            .background(Color.black)
                                        VStack(alignment: .leading, spacing: 2) {
                                            let tokens = row.orari.split(whereSeparator: \.isWhitespace)
                                            ForEach(Array(tokens.enumerated()), id: \.offset) { index, token in
                                                Text(row.displayToken(token, at: index))
                                                    .lineLimit(token.count <= 14 ? 1 : nil)
                                                    .minimumScaleFactor(0.73)
                                            }
                                        }
                                        .font(.system(size: 14).monospacedDigit())
                                        .frame(minWidth: 80, minHeight: 60, alignment: .leading)
                                        .accessibilityElement(children: .combine)
                                        .accessibilityLabel(row.displayedTimes)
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
                                    .background {
                                        if row.id == focusRowID {
                                            RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.55))
                                        }
                                    }
                                    .id(row.id)
                                }
                            }
                            .padding(.horizontal, 4)
                        }
                        .onChange(of: project.noteRows.last?.id, initial: true) { _, last in
                            if let focusRowID, project.noteRows.contains(where: { $0.id == focusRowID }) {
                                readProxy.scrollTo(focusRowID, anchor: .center)
                            } else if let last { readProxy.scrollTo(last, anchor: .bottom) }
                        }
                        .onChange(of: focusToken) {
                            if let focusRowID { readProxy.scrollTo(focusRowID, anchor: .center) }
                        }
                    }
                }
            }
            .padding(.horizontal, compact || isEditingNote ? 8 : 12)
            .padding(.vertical, compact || isEditingNote ? 8 : 20)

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
        .allowsHitTesting(!saving)
        .onAppear {
            if startEditing && !didPresentEditor {
                didPresentEditor = true
                editedRows = project.noteRows
                editingProject = project
            }
        }
        .sheet(item: $calendarRow) { row in
            calendarSheet(for: row.id)
        }
        .sheet(isPresented: $showingMemory) {
            MemorySheet(manager: projectManager, project: project, date: memoryDate,
                        destination: .editor(rows: editedRows) { rows in
                            for row in rows { stagedDates[row.id] = row.date }
                            editedRows.append(contentsOf: rows)
                        })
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
                        • Cambiando la data, le righe si riordinano. Se una riga cambia mese, «Conferma» la trasferisce nella mensilità proposta; «Lasciala dov'è» salva la nuova data mantenendola nella stessa nota, anche al prossimo cambio di mese.
                        • Un tocco su «Pigia il tempo» registra subito l’ora attuale. Scorri verso l’alto sul pulsante o tienilo premuto per gli orari rapidi. Se cambi idea, torna al centro prima di sollevare il dito.
                        • Tocca 5, 15 o 30 minuti fa per avviare o fermare all’ora mostrata. Le scelte non disponibili sono attenuate. Per un’ora diversa tocca «Altra ora», regola le rotelle e conferma in giallo. Per qualche secondo puoi annullare la registrazione rapida in Home.
                        • Il pulsante nero lavora sempre su oggi. Dopo mezzanotte usa «Ferma» nei cronometri attivi per chiudere l'intervallo precedente, oppure correggilo a mano. Per esempio, un turno iniziato alle 23:00 e terminato all'1:29 diventa 23:00-25:29, tutto sul giorno di partenza.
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
                        • In Gestione Progetti trovi i progetti correnti e quelli archiviati nelle Mensilità Passate. Con «Apri Gestione Progetti sul progetto selezionato» trovi la nota della Home evidenziata in blu. Le frecce chiuse si aprono solo per questa visita; anni ed etichette nascosti rimangono esclusi.
                        • Un progetto ha un solo nome e al massimo un’etichetta. Rinomina e cambio etichetta valgono per tutte le mensilità collegate. Elimina rimuove solo la nota scelta.
                        • Progetti omonimi possono avere Storie separate: rinominare non li collega. In «Riunisci progetti» seleziona le note della stessa etichetta e scegli il progetto esistente in Home. Se Storia trova archivi omonimi indipendenti, puoi controllarli anche da lì. Verifica le date nell’anteprima: puoi correggere o escludere singole righe, nessun orario viene eliminato automaticamente.
                        • In «Riunisci progetti», «Indipendente» indica una nota senza collegamenti, «In Home» un progetto presente anche tra i correnti, «Solo archivio» una Storia senza progetto corrente. La prima spunta disabilita le altre etichette senza spostarle. Togli tutte le spunte per cambiare etichetta.
                        • Gli omonimi sono in cima a ciascun elenco, con «Stesso nome». Sotto «Nuovo progetto» tocca un nome per inserirlo senza riscriverlo. Se è già in uso, il suggerimento porta al progetto esistente. Solo la conferma dopo l’anteprima sposta le righe.
                        • Con «Raggruppa per progetto» tocca il nome per aprire o chiudere le mensilità. Un mese singolo si apre direttamente. La ricerca apre temporaneamente i gruppi, mentre la freccia gialla scorre anche i mesi nei progetti chiusi.
                        • In Modifica puoi trascinare un progetto intero o i mesi al suo interno. Disattiva «Raggruppa per progetto» per alternare liberamente le note di progetti diversi. I due ordini manuali restano salvati separatamente. Il primo trascinamento disattiva l’ordine automatico, per etichetta e progetto dal mese più recente.
                        • Dall’ingranaggio scegli lo stesso formato per tutti i titoli (Novembre 2026, Nov 26 o 11/26), nascondi la sezione passata o i lucchetti e scegli se mantenere le etichette aperte.
                        • «Archivia mesi conclusi» mostra un’anteprima di tutti i progetti correnti, anche nascosti. Trasferisce solo note interamente di mesi passati e lascia i progetti vuoti in Home. Note miste, date incomplete, righe lasciate in sede e cronometri aperti restano dove sono. Controlla le possibili sovrapposizioni prima di includerle. Puoi annullare l’intera operazione dalla schermata di conferma.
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
                        • Tocca il titolo per consultare «Storia»: su va al mese precedente, giù al successivo, saltando i mesi vuoti. Tocca il totale annuale per vedere tutti gli anni. I totali seguono le date delle righe, anche per quelle lasciate nel mese di origine. Tocca il titolo o «Storia» per ritrovare progetto e filtri. Per modificare una nota aprila dalla Home o da Giornata.
                        • Se esplori il rifugio (coi registri delle Mensilità Passate), il cronometro lascerà posto ad una scorciatoia per tornare ai percorsi attivi.
                        • La lente nella Home filtra le frecce rispettando anni, etichette visibili e lucchetto. In Impostazioni puoi escludere anche i gruppi chiusi. Se un filtro esclude l’intera etichetta bloccata, il lucchetto si apre.
                        • La lente in Gestione Progetti cerca anche in tutti i gruppi nascosti o chiusi. Alla chiusura della ricerca ritroverai i tuoi filtri.
                        • L’orologio somma le ore dei giorni selezionati, estremi inclusi, per tutte le etichette. Tocca l’etichetta per aprire i totali per progetto, quindi un progetto per le statistiche. Il punto esclamativo indica le date da correggere. Usa giorno, mese e anno, ad esempio 27/03/26 o 27/03/2026.
                        """)
                            .font(.body)
                            .lineSpacing(4)
                    }

                    Group {
                        Text("A memoria").font(.headline)
                        Text("""
                        • Scorri verso il basso su «Pigia il tempo» per aprire direttamente «A memoria», oppure aprilo da Modifica o da Giornata. Sul calendario tocca due volte la stessa data per un solo giorno, oppure due date diverse per un periodo. Puoi anche trascinare tra due giorni.
                        • Scegli durata e fascia. Per più giorni puoi limitarti a Lun–ven, escludere giorni o toccare un totale giornaliero per fissarlo o sbloccarlo. Il testo blu alterna il totale comprensivo delle ore già segnate e le ore da aggiungere. Le sovrapposizioni richiedono conferma. La notte conta nel giorno di partenza.
                        • Da Modifica, «Aggiungi alla nota» prepara righe separate: «Annulla» le scarta, «Salva» le invia alle mensilità giuste. Da «Pigia il tempo» e Giornata registri direttamente e puoi annullare l’operazione.
                        • Nella stessa nota, al salvataggio gli intervalli del giorno si ordinano in una riga, con tutti gli appunti. I cronometri restano separati fino allo stop e le righe non valide restano da correggere. Se aggiungi ore a una giornata già riportata, ricontrollala in Rendiconto.
                        • ≈ precede solo gli intervalli ricostruiti, non la durata. Le ore si sommano normalmente; il tempo coperto è indicativo se ci sono orari ricostruiti. Correggere a mano un intervallo toglie il simbolo solo da quello.
                        """).font(.body).lineSpacing(4)
                    }

                    Group {
                        Text("Il tempo sul sentiero")
                            .font(.headline)
                        Text("""
                        • Il cronometro numerato tra Gestione Progetti e il pulsante giallo elenca tutte le attività aperte, anche nascoste o archiviate. Tocca una voce per andare alla riga nella Home, senza fermare il cronometro. «Ferma» chiude solo quell'intervallo. Dopo 24 ore devi confermare la durata oppure correggere la nota.
                        • Nelle Impostazioni puoi disattivare la visualizzazione sulla schermata di blocco e sulla Dynamic Island. Mostra il timer più recente e il numero degli altri. Tocca la scheda per aprire l'elenco o «Ferma» per chiudere il timer visibile. Il limite di 8 ore di iOS riguarda solo la visualizzazione.
                        • Nell'orologio, «Giornata» ordina gli intervalli e segnala pause non registrate e sovrapposizioni. Le ore registrate sommano gli intervalli chiusi; il tempo coperto conta una sola volta le ore in comune. Tocca un intervallo per aprire la relativa riga.
                        • Per recuperare una pausa già trascorsa, tocca «Non registrato». Scegli un progetto corrente o passato, anche nascosto, e conferma. L'intervallo viene inserito nella nota senza spostare la Home né interrompere i cronometri.
                        • In «Obiettivi» tocca un'etichetta per impostare ore e minuti a settimana (lunedì–domenica) e al mese. Le barre contano solo le ore confermate; i minuti in corso sono indicati a parte. Anche per i periodi passati il confronto è con l'obiettivo attuale.
                        • In «Statistiche», «Andamento» raggruppa le ore per giorni, settimane o mesi. La media usa i giorni con attività oppure tutti i giorni trascorsi, oggi incluso. In «Calendario» il blu più intenso indica più ore. Tocca una data per passare alla Giornata corrispondente.
                        • In «Conteggio» apri «Rendiconto» con la spunta in alto. Scegli i progetti da seguire e seleziona le righe già trascritte altrove. Conferma con il pulsante giallo. La spunta vale per la riga intera e puoi toglierla in «Riportate». Una correzione di data o orari rende la riga «Da rivedere». Le righe aperte o da correggere non si possono spuntare.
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
                    Text("Le mensilità senza un anno riconoscibile compaiono solo con “Tutti gli anni”. Correggi la data nella nota oppure usa Riunisci progetti.")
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

// MARK: - Nota da un intervallo

private struct IntervalNote: Identifiable {
    let projectID: UUID
    let rowID: UUID
    let day: Date
    let edit: Bool
    var id: String { "\(projectID)/\(rowID)" }

    init(item: WorkInterval, edit: Bool = false) {
        projectID = item.projectID
        rowID = item.rowID
        day = item.day
        self.edit = edit
    }

    init(record: ReportRow) {
        projectID = record.id.projectID
        rowID = record.id.rowID
        day = record.day
        edit = false
    }

}

private struct IntervalNoteSheet: View {
    @ObservedObject var manager: ProjectManager
    let route: IntervalNote
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Project?

    private var project: Project? {
        (manager.projects + manager.backupProjects).first { $0.id == route.projectID }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let original = editing ?? project {
                    NoteView(project: original, projectManager: manager, compact: false,
                             editingProject: $editing, focusRowID: route.rowID,
                             startEditing: route.edit)
                        .padding(8)
                        .background(Color(hex: "#54c0ff").ignoresSafeArea())
                        .environment(\.colorScheme, .light)
                } else {
                    ContentUnavailableView("Nota non disponibile", systemImage: "doc")
                }
            }
            .navigationTitle(NoteDay.string(route.day, format: "d MMMM yyyy"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if editing == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Chiudi") { dismiss() }.accessibilityIdentifier("closeIntervalNote")
                    }
                }
            }
            .storageErrors(manager)
        }
        .environment(\.colorScheme, .light)
        .interactiveDismissDisabled(editing != nil)
    }
}

private struct LabelDot: View {
    let label: ProjectLabel?

    var body: some View {
        Circle().fill(label.map { Color(hex: $0.color) } ?? Color.secondary)
            .frame(width: 12, height: 12)
            .overlay(Circle().stroke(.primary.opacity(0.15)))
            .accessibilityHidden(true)
    }
}

// MARK: - Cronometri attivi

private struct TimerStopRequest: Identifiable {
    let timer: WorkInterval
    let now: Date
    var id: String { timer.id }
}

@MainActor
private final class TimerPanel: ObservableObject {
    @Published var requestedConfirmation: String?
    init(confirming id: String?) { requestedConfirmation = id }
}

private struct TimersSheet: View {
    @ObservedObject var manager: ProjectManager
    @ObservedObject var panel: TimerPanel
    @Environment(\.dismiss) private var dismiss
    @State private var note: IntervalNote?
    @State private var pending: TimerStopRequest?

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { _ in
                let now = Date()
                let timers = manager.activeTimers(now: now)
                if timers.isEmpty {
                    ContentUnavailableView("Nessun cronometro attivo", systemImage: "stopwatch",
                                           description: Text("Usa «Pigia il tempo» per avviare un'attività."))
                } else {
                    List(timers) { item in
                        timerRow(item, now: now)
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("Cronometri attivi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
            }
            .storageErrors(manager)
        }
        .onChange(of: panel.requestedConfirmation, initial: true) {
            guard let id = panel.requestedConfirmation else { return }
            panel.requestedConfirmation = nil
            let now = Date()
            if let item = manager.activeTimers(now: now).first(where: { $0.id == id && $0.needsConfirmation(at: now) }) {
                pending = TimerStopRequest(timer: item, now: now)
            }
        }
        .fullScreenCover(item: $note) { route in
            IntervalNoteSheet(manager: manager, route: route)
        }
        .alert("Confermi la durata?", isPresented: Binding(get: { pending != nil }, set: {
            if !$0 { pending = nil }
        }), presenting: pending) { request in
            Button("Ferma", role: .destructive) {
                manager.stopTimer(request.id, now: request.now, confirmLong: true)
            }
            Button("Correggi nella nota") { note = IntervalNote(item: request.timer, edit: true) }
            Button("Annulla", role: .cancel) {}
        } message: { request in
            let timer = request.timer
            Text("Su «\(timer.projectName)» registrerai \(minutesString(timer.elapsed(at: request.now))) il \(NoteDay.string(timer.day, format: "dd/MM/yyyy")), dalle \(TimeSegment.clock(timer.segment.start)) alle \(TimeSegment.clock(timer.endMinute(at: request.now))).")
        }
    }

    private func timerRow(_ item: WorkInterval, now: Date) -> some View {
        let label = manager.labels.first { $0.id == item.labelID }
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                if manager.showTimerOnHome(item.id) { dismiss() }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        LabelDot(label: label)
                        Text(label?.title ?? "Senza etichetta").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(item.projectName).font(.headline)
                    Text("\(NoteDay.string(item.day, format: "dd/MM/yyyy")) · dalle \(TimeSegment.clock(item.segment.start))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Vai alla riga del cronometro nella Home")
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if item.isOvernight(at: now) {
                        Text("Da chiudere").font(.caption.bold()).foregroundStyle(.orange)
                    }
                    if let start = item.startedAt {
                        Text(start, style: .timer)
                            .font(.title2.monospacedDigit().bold()).lineLimit(1).minimumScaleFactor(0.55)
                    }
                }
                Spacer(minLength: 4)
                Button {
                    let when = Date()
                    if item.needsConfirmation(at: when) {
                        pending = TimerStopRequest(timer: item, now: when)
                    } else {
                        manager.stopTimer(item.id, now: when)
                    }
                } label: {
                    Label("Ferma", systemImage: "stop.fill").font(.subheadline.bold()).padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent).tint(.yellow).foregroundStyle(.black)
                .accessibilityLabel("Ferma \(item.projectName)")
            }
        }
        .padding(.vertical, 6)
    }
}

// MARK: - Giornata

private struct FillGapSheet: View {
    @ObservedObject var manager: ProjectManager
    let gap: DayGap
    @Environment(\.dismiss) private var dismiss
    @State private var past = false
    @State private var query = ""
    @State private var selectedID: UUID?
    @FocusState private var searching: Bool

    private func projectRow(_ project: Project, label: ProjectLabel?, duplicate: Bool) -> some View {
        let selected = selectedID == project.id
        return Button {
            selectedID = project.id
            searching = false
        } label: {
            HStack(spacing: 12) {
                LabelDot(label: label)
                VStack(alignment: .leading, spacing: 3) {
                    Text(past ? project.archiveTitle(manager.preferences.monthFormat) : project.displayName)
                        .font(.headline).accessibilityLabel(project.displayName)
                    Text(label?.title ?? "Senza etichetta").font(.subheadline).foregroundStyle(.secondary)
                    if duplicate {
                        Text("\(project.noteRows.last?.giorno ?? "Nessuna data") · \(project.totalProjectTimeString)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? .blue : Color.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let labels = Dictionary(uniqueKeysWithValues: manager.labels.map { ($0.id, $0) })
        let list = manager.grouped(backup: past, includeHidden: true).filter { project in
            term.isEmpty || project.displayName.localizedCaseInsensitiveContains(term)
                || (past && project.archiveTitle(manager.preferences.monthFormat).localizedCaseInsensitiveContains(term))
                || (project.labelID.flatMap { labels[$0]?.title } ?? "Senza etichetta").localizedCaseInsensitiveContains(term)
        }
        let names = Dictionary(grouping: list, by: \.displayName)
        let selected = list.first { $0.id == selectedID }
        NavigationStack {
            VStack(spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(NoteDay.string(gap.day, format: "EEEE d MMMM yyyy"))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text(gap.rangeText).font(.title2.bold().monospacedDigit())
                    }
                    Spacer()
                    Text(minutesString(gap.end - gap.start)).font(.headline.monospacedDigit())
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .foregroundStyle(.yellow).background(.black, in: Capsule())
                }
                .padding(.horizontal).padding(.top, 6)
                Picker("Mensilità", selection: $past) {
                    Text("Correnti").tag(false)
                    Text("Passate").tag(true)
                }
                .pickerStyle(.segmented).padding(.horizontal)
                .onChange(of: past) { selectedID = nil }
                TextField("Cerca progetto o etichetta", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled().focused($searching).submitLabel(.done)
                    .onChange(of: query) { selectedID = nil }
                    .onSubmit { searching = false }
                    .padding(.horizontal)
                List(list) { project in
                    projectRow(project, label: project.labelID.flatMap { labels[$0] },
                               duplicate: (names[project.displayName]?.count ?? 0) > 1)
                }
                .listStyle(.insetGrouped)
                .contentMargins(.top, 12, for: .scrollContent)
                .scrollDismissesKeyboard(.immediately)
                .overlay {
                    if list.isEmpty {
                        ContentUnavailableView("Nessun progetto", systemImage: "magnifyingglass",
                                               description: Text("Prova un altro nome o cambia mensilità."))
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if let selected {
                        Button {
                            if manager.fillGap(gap, in: selected.id) { dismiss() }
                        } label: {
                            Text("Assegna a \(past ? selected.archiveTitle(manager.preferences.monthFormat) : selected.displayName)")
                                .font(.headline).multilineTextAlignment(.center)
                                .lineLimit(2).padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .foregroundStyle(.black).background(.yellow, in: RoundedRectangle(cornerRadius: 16))
                        }
                        .padding(.horizontal).padding(.bottom, 12)
                    }
                }
            }
            .navigationTitle("Assegna intervallo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) {
                    if searching { Spacer(); Button("Fine") { searching = false } }
                }
            }
            .storageErrors(manager)
        }
    }
}

private struct DayView: View {
    let index: HoursIndex
    let labels: [ProjectLabel]
    let now: Date
    @Binding var selected: Date?
    @Binding var note: IntervalNote?
    @Binding var gapToFill: DayGap?

    private var day: Date { NoteDay.calendar.startOfDay(for: selected ?? now) }

    private func arrow(_ step: Int) -> some View {
        let next = NoteDay.calendar.date(byAdding: .day, value: step, to: day) ?? day
        return Button {
            selected = NoteDay.calendar.isDate(next, inSameDayAs: now) ? nil : next
        } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.headline).frame(width: 40, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(step < 0 ? "Giorno precedente" : "Giorno successivo")
        .disabled(!NoteDay.allowedDates.contains(next))
    }

    private func summary(_ name: String, _ minutes: Int) -> some View {
        VStack(spacing: 3) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(minutesString(minutes)).font(.title3.bold().monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        let report = index.report(for: day, now: now)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                arrow(-1)
                DatePicker("Giorno", selection: Binding(get: { day }, set: { selected = $0 }),
                           in: NoteDay.allowedDates, displayedComponents: .date)
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "it_IT"))
                    .environment(\.calendar, NoteDay.calendar)
                arrow(1)
                Spacer(minLength: 4)
                Button("Oggi") { selected = nil }.font(.subheadline.bold()).frame(minHeight: 44)
            }
            .padding(.horizontal, 12)
            .padding(.trailing, 6)
            Divider()
            HStack(spacing: 0) {
                summary("Ore registrate", report.registered)
                Divider().frame(height: 34)
                summary(report.hasRecalledTimes ? "≈ Tempo coperto" : "Tempo coperto", report.covered)
            }
            .padding(.vertical, 12)
            if report.hasOpenIntervals {
                Text("+ \(minutesString(report.provisional)) in corso · fuori dai totali")
                    .font(.caption).foregroundStyle(.secondary).padding(.bottom, 10)
            }
            Divider()
            if report.entries.isEmpty {
                ContentUnavailableView("Nessuna attività", systemImage: "calendar",
                                       description: Text("Nessun intervallo registrato in questa giornata."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(report.entries) { entry in
                            let item = entry.interval
                            if let gap = entry.gap {
                                let available = gap.hasElapsed(at: now)
                                Button { gapToFill = gap } label: {
                                    HStack(spacing: 6) {
                                        Text(gap.rangeText)
                                        Spacer(minLength: 0)
                                        Text("Non registrato")
                                        Spacer(minLength: 0)
                                        Text(minutesString(entry.gapBefore))
                                        if available {
                                            Image(systemName: "plus.circle.fill").font(.body)
                                        }
                                    }
                                    .font(.caption.monospacedDigit())
                                    .padding(.horizontal, 10).frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                    .background(.blue.opacity(available ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 12))
                                }
                                .disabled(!available)
                                .accessibilityLabel("Non registrato, \(gap.rangeText), \(minutesString(entry.gapBefore))")
                                .accessibilityHint(available ? "Assegna l'intervallo a un progetto" : "Intervallo futuro")
                            }
                            Button { note = IntervalNote(item: item) } label: {
                                DayRow(item: item, label: labels.first { $0.id == item.labelID },
                                       overlap: entry.overlaps, now: now)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Apre la nota alla riga dell'intervallo")
                        }
                    }
                    .padding(12)
                }
                .id(day)
                .background(Color(uiColor: .systemGroupedBackground))
            }
        }
    }
}

private struct DayRow: View {
    let item: WorkInterval
    let label: ProjectLabel?
    let overlap: Bool
    let now: Date

    var body: some View {
        let segment = item.segment
        let live = segment.end == nil
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text((item.recalled ? "≈ " : "") + TimeSegment.display(segment.start)).fontWeight(.semibold)
                Text(segment.end.map(TimeSegment.display) ?? "…").foregroundStyle(.secondary)
            }
            .font(.subheadline.monospacedDigit())
            .frame(minWidth: 48, alignment: .leading)
            Capsule().fill(label.map { Color(hex: $0.color) } ?? Color.secondary)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.projectName).font(.headline).lineLimit(2)
                Text(label?.title ?? "Senza etichetta").font(.caption).foregroundStyle(.secondary)
                if overlap {
                    Label("Sovrapposto", systemImage: "square.on.square")
                        .font(.caption.bold()).foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(minutesString(live ? item.elapsed(at: now) : segment.duration))
                    .font(.subheadline.monospacedDigit().bold()).lineLimit(1).minimumScaleFactor(0.65)
                if live {
                    Text(item.isOvernight(at: now) ? "Da chiudere" : "In corso")
                        .font(.caption2.bold()).foregroundStyle(.black)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.yellow, in: Capsule())
                }
            }
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13))
        .contentShape(Rectangle())
    }
}

// MARK: - Obiettivi orari

struct GoalInput {
    var hours = ""
    var minutes = ""

    init(_ total: Int? = nil) {
        if let total {
            hours = String(total / 60)
            minutes = String(total % 60)
        }
    }

    func value() throws -> Int? {
        let h = hours.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = minutes.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.isEmpty && m.isEmpty { return nil }
        guard let hh = Int(h.isEmpty ? "0" : h), let mm = Int(m.isEmpty ? "0" : m),
              hh >= 0, (0...59).contains(mm), hh <= (Int.max - mm) / 60, hh > 0 || mm > 0
        else { throw StoreError("Inserisci una durata positiva con minuti da 0 a 59, oppure lascia entrambi i campi vuoti.") }
        return hh * 60 + mm
    }
}

private struct EditGoalsSheet: View {
    @ObservedObject var manager: ProjectManager
    let label: ProjectLabel
    @Environment(\.dismiss) private var dismiss
    @State private var week: GoalInput
    @State private var month: GoalInput
    @State private var error: String?
    @FocusState private var field: String?

    init(manager: ProjectManager, label: ProjectLabel) {
        self.manager = manager
        self.label = label
        _week = State(initialValue: GoalInput(label.weeklyGoalMinutes))
        _month = State(initialValue: GoalInput(label.monthlyGoalMinutes))
    }

    private func fields(_ period: GoalPeriod, _ input: Binding<GoalInput>) -> some View {
        let title = period == .week ? "Settimanali" : "Mensili"
        return Section(title) {
            HStack(spacing: 10) {
                TextField("0", text: input.hours).focused($field, equals: title + "h")
                    .accessibilityLabel("Ore \(title.lowercased())")
                Text("ore")
                TextField("0", text: input.minutes).focused($field, equals: title + "m")
                    .accessibilityLabel("Minuti \(title.lowercased())")
                Text("min")
                Button {
                    input.wrappedValue = GoalInput()
                    error = nil
                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.borderless)
                .accessibilityLabel(period == .week ? "Rimuovi obiettivo settimanale" : "Rimuovi obiettivo mensile")
            }
            .keyboardType(.numberPad)
            .textFieldStyle(.roundedBorder)
        }
    }

    private func save() {
        do {
            if manager.setGoals(label, week: try week.value(), month: try month.value()) { dismiss() }
        } catch { self.error = error.localizedDescription }
    }

    var body: some View {
        NavigationStack {
            Form {
                HStack { LabelDot(label: label); Text(label.title).font(.headline) }
                fields(.week, $week)
                fields(.month, $month)
                if let error { Text(error).font(.subheadline).foregroundStyle(.red) }
                Text("Gli obiettivi sono facoltativi. Svuota i due campi di un periodo per rimuoverlo. Il traguardo attuale vale anche per i confronti con il passato.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("Modifica obiettivi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Salva", action: save) }
                ToolbarItemGroup(placement: .keyboard) {
                    if field != nil { Spacer(); Button("Fine") { field = nil } }
                }
            }
            .storageErrors(manager)
        }
    }
}

private struct GoalsView: View {
    @ObservedObject var manager: ProjectManager
    let index: HoursIndex
    let now: Date
    @Binding var period: GoalPeriod
    @Binding var selected: Date?
    @State private var editing: ProjectLabel?

    private var range: ClosedRange<Date> { period.dates(containing: selected ?? now) }

    private func arrow(_ step: Int) -> some View {
        let base = step < 0 ? range.lowerBound : range.upperBound
        let date = NoteDay.calendar.date(byAdding: .day, value: step, to: base) ?? base
        return Button {
            selected = period.dates(containing: now).contains(date) ? nil : date
        } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.headline).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(step < 0 ? "Periodo precedente" : "Periodo successivo")
        .disabled(!NoteDay.allowedDates.contains(date) || date > now)
    }

    private var periodTitle: String {
        if period == .month { return NoteDay.string(range.lowerBound, format: "LLLL yyyy") }
        let start = NoteDay.string(range.lowerBound, format: "d MMM")
        let end = NoteDay.string(range.upperBound, format: "d MMM yyyy")
        return "\(start) – \(end)"
    }

    var body: some View {
        let totals = index.totals(from: range.lowerBound, to: range.upperBound)
        let pending = index.pending(in: range, now: now)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ForEach(GoalPeriod.allCases, id: \.self) { value in
                    Button {
                        period = value
                        selected = nil
                    } label: {
                        Text(value.rawValue).font(.subheadline.bold()).padding(.vertical, 7)
                            .padding(.horizontal, 12)
                            .background(value == period ? Color.accentColor.opacity(0.13) : Color.clear,
                                        in: Capsule())
                    }
                    .foregroundStyle(period == value ? Color.accentColor : Color.secondary)
                    .accessibilityAddTraits(period == value ? .isSelected : [])
                }
                Spacer(minLength: 0)
                if selected != nil { Button("Oggi") { selected = nil }.font(.subheadline.bold()) }
            }
            .padding(.horizontal)
            HStack {
                arrow(-1)
                Text(periodTitle).font(.headline).frame(maxWidth: .infinity)
                    .lineLimit(1).minimumScaleFactor(0.75)
                arrow(1)
            }
            .padding(.horizontal, 8)
            Divider()
            if manager.labels.isEmpty {
                ContentUnavailableView("Nessuna etichetta", systemImage: "target",
                    description: Text("Crea un'etichetta in Gestione Progetti per assegnarle un obiettivo."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(manager.labels) { label in
                            Button { editing = label } label: {
                                GoalRow(label: label, goal: period.goal(label), confirmed: totals[label.id] ?? 0,
                                        pending: pending[label.id])
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Modifica gli obiettivi di \(label.title)")
                        }
                    }
                    .padding(12)
                }
                .background(Color(uiColor: .systemGroupedBackground))
            }
        }
        .sheet(item: $editing) { label in EditGoalsSheet(manager: manager, label: label) }
    }
}

private struct GoalRow: View {
    let label: ProjectLabel
    let goal: Int?
    let confirmed: Int
    let pending: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                LabelDot(label: label)
                Text(label.title).font(.headline)
                Spacer()
                Image(systemName: "pencil").foregroundStyle(.secondary)
            }
            if let goal {
                let progress = GoalProgress(confirmed: confirmed, goal: goal)
                let reached = confirmed >= goal
                HStack {
                    Text("\(minutesString(confirmed)) / \(minutesString(goal))")
                        .font(.subheadline.monospacedDigit())
                    Spacer()
                    Text(progress.percent).font(.subheadline.bold().monospacedDigit())
                        .foregroundStyle(reached ? Color.green : .primary)
                }
                ProgressView(value: min(1, progress.ratio))
                    .tint(reached ? .green : .blue)
                Text(progress.difference).font(.subheadline)
                    .foregroundStyle(reached ? Color.green : .secondary)
            } else {
                HStack {
                    Text(minutesString(confirmed)).font(.subheadline.monospacedDigit())
                    Spacer()
                    Text("Imposta obiettivo").font(.subheadline).foregroundStyle(.blue)
                }
            }
            if let pending {
                Label("+ \(minutesString(pending)) in corso", systemImage: "stopwatch")
                    .font(.caption.bold()).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }
}

// MARK: - Conteggio Ore
// MARK: - Andamento e calendario

private extension View {
    func hoursCard() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct StatsSelection {
    var calendar = false
    var graph: StatScale = .days
    var scale: StatScale { calendar ? .calendar : graph }
    var cursor: Date?
    var filter = StatFilter.all
    var activeOnly = true
}

private struct StatisticsView: View {
    let index: HoursIndex
    let labels: [ProjectLabel]
    let now: Date
    @Binding var selection: StatsSelection
    let openDay: (Date) -> Void

    private var scale: StatScale { selection.scale }
    private var cursor: Date { NoteDay.calendar.startOfDay(for: selection.cursor ?? now) }
    private var filterName: String {
        switch selection.filter {
        case .all: return "Tutte"
        case .label(let id): return labels.first { $0.id == id }?.title ?? "Senza etichetta"
        case .project(let id): return index.groups.first { $0.id == id }?.name ?? "Progetto"
        }
    }

    private func title(_ range: ClosedRange<Date>) -> String {
        switch scale {
        case .months: return NoteDay.string(range.lowerBound, format: "yyyy")
        case .weeks, .calendar: return NoteDay.string(range.lowerBound, format: "LLLL yyyy")
        case .days:
            let start = NoteDay.string(range.lowerBound, format: "d MMM")
            return start + " – " + NoteDay.string(range.upperBound, format: "d MMM yyyy")
        }
    }

    private func arrow(_ step: Int, _ range: ClosedRange<Date>) -> some View {
        let cal = NoteDay.calendar
        let date = cal.date(byAdding: .day, value: step, to: step < 0 ? range.lowerBound : range.upperBound)
        let next = date ?? cursor
        return Button {
            selection.cursor = scale.range(containing: now).contains(next) ? nil : next
        } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.headline).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(step < 0 ? "Periodo precedente" : "Periodo successivo")
        .disabled(!NoteDay.allowedDates.contains(next) || next > now)
    }

    private var labelFilter: some View {
        Menu {
            Picker("Etichetta", selection: $selection.filter) {
                Text("Tutte").tag(StatFilter.all)
                ForEach(labels) { label in
                    Text(label.title).tag(StatFilter.label(label.id))
                }
                Text("Senza etichetta").tag(StatFilter.label(nil))
            }
            Menu("Per progetto") {
                ForEach(labels) { label in
                    projectMenu(label.id, title: label.title)
                }
                projectMenu(nil, title: "Senza etichetta")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease")
                Text(filterName).lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 40)
        }
        .accessibilityLabel("Filtra per etichetta o progetto")
        .accessibilityValue(filterName)
    }

    @ViewBuilder private func projectMenu(_ id: UUID?, title: String) -> some View {
        let projects = index.groups.filter { $0.labelID == id }
        if !projects.isEmpty {
            Section(title) {
                ForEach(projects) { item in
                    Button { selection.filter = .project(item.id) } label: {
                        if selection.filter == .project(item.id) {
                            Label(item.name, systemImage: "checkmark")
                        } else { Text(item.name) }
                    }
                }
            }
        }
    }

    private func header(_ stats: HourStats) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Ore registrate").font(.subheadline).foregroundStyle(.secondary)
                Text(minutesString(stats.minutes))
                    .font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
            }.layoutPriority(1)
            Spacer(minLength: 4)
            labelFilter
        }
    }

    private func average(_ stats: HourStats) -> some View {
        let count = selection.activeOnly ? stats.activeDays : stats.days
        return VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Media giornaliera").font(.headline)
                Spacer(minLength: 4)
                Text(minutesString(stats.average(activeOnly: selection.activeOnly)))
                    .font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.66)
            }
            Picker("Giorni per la media", selection: $selection.activeOnly) {
                Text("Con attività (\(stats.activeDays))").tag(true)
                Text("Tutti (\(stats.days))").tag(false)
            }
            .pickerStyle(.segmented)
            if count == 0 {
                Text("Nessuna attività conclusa nel periodo.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .hoursCard()
    }

    private func bucketName(_ bucket: HourStats.Bucket, short: Bool) -> String {
        if scale == .weeks {
            let from = NoteDay.string(bucket.start, format: "d")
            let to = NoteDay.string(bucket.end, format: "d")
            let span = from == to ? from : "\(from)–\(to)"
            return short ? span : span + " " + NoteDay.string(bucket.start, format: "MMMM")
        }
        if scale == .months { return NoteDay.string(bucket.start, format: short ? "MMM" : "MMMM yyyy") }
        return NoteDay.string(bucket.start, format: short ? "EEE" : "EEEE d MMMM")
    }

    private func bars(_ stats: HourStats) -> some View {
        let (step, slices) = stats.axis
        let ceiling = Double(step) * Double(slices)
        let height: CGFloat = 148
        return HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .trailing, spacing: 0) {
                ForEach((0...slices).reversed(), id: \.self) { i in
                    let value = step >= 60 ? (step / 60) * i : step * i
                    Text("\(value)" + (step >= 60 ? "h" : "m")).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    if i != 0 { Spacer(minLength: 0) }
                }
            }
            .frame(maxWidth: 30, alignment: .trailing)
            .frame(height: height + 12).offset(y: -6)
            HStack(alignment: .bottom, spacing: scale == .months ? 3 : 6) {
                ForEach(stats.buckets) { bucket in
                    let selected = (bucket.start...bucket.end).contains(cursor)
                    let future = bucket.start > now || bucket.end < NoteDay.allowedDates.lowerBound
                    Button {
                        selection.cursor = bucket.start
                    } label: {
                        VStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(selected ? Color.yellow : Color.blue)
                                .frame(height: max(2, height * CGFloat(Double(bucket.minutes) / ceiling)))
                                .opacity(bucket.minutes == 0 && !selected ? 0.18 : 1)
                                .frame(maxHeight: height, alignment: .bottom)
                            Text(bucketName(bucket, short: true))
                                .font(.caption2).fontWeight(selected ? .heavy : .medium)
                                .foregroundStyle(Color.primary).lineLimit(1).minimumScaleFactor(0.5)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(future).opacity(future ? 0.35 : 1)
                    .accessibilityLabel(bucketName(bucket, short: false))
                    .accessibilityValue(minutesString(bucket.minutes))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .background(alignment: .top) {
                VStack(spacing: 0) {
                    ForEach(0...slices, id: \.self) { i in
                        Rectangle().fill(Color.gray.opacity(0.18)).frame(height: 1)
                        if i != slices { Spacer(minLength: 0) }
                    }
                }
                .frame(height: height)
            }
        }
        .padding(.top, 6)
    }

    private let shades = ["#EDF1F6", "#BFE5FE", "#7DC8FA", "#207FCB", "#0758AB"].map { Color(hex: $0) }

    private func cell(_ bucket: HourStats.Bucket) -> some View {
        let value = bucket.minutes
        let strength = value == 0 ? 0 : min(4, 1 + value / 120)
        let active = bucket.start == cursor
        let future = bucket.start > now
        return Button {
            selection.cursor = bucket.start
        } label: {
            Text(NoteDay.string(bucket.start, format: "d"))
                .font(.system(.subheadline, design: .rounded, weight: active ? .heavy : .semibold))
                .foregroundStyle(future ? Color.secondary : strength > 2 ? .white : Color(hex: "#142235"))
                .frame(maxWidth: .infinity, minHeight: 39)
                .background(future ? .clear : shades[strength], in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    if active { RoundedRectangle(cornerRadius: 9).strokeBorder(.yellow, lineWidth: 3) }
                }
        }
        .buttonStyle(.plain)
        .disabled(future).opacity(future ? 0.45 : 1)
        .accessibilityLabel(bucketName(bucket, short: false))
        .accessibilityValue(minutesString(value))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func calendar(_ stats: HourStats) -> some View {
        let blanks = (NoteDay.calendar.component(.weekday, from: stats.range.lowerBound) + 5) % 7
        return VStack(spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                ForEach(["Lun", "Mar", "Mer", "Gio", "Ven", "Sab", "Dom"], id: \.self) {
                    Text($0).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                ForEach(0..<blanks, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(stats.buckets) { item in cell(item) }
            }
            HStack(spacing: 6) {
                Text("0h")
                ForEach(shades.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 4).fill(shades[i]).frame(width: 21, height: 13)
                }
                Text("6h e oltre")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func detail(_ bucket: HourStats.Bucket) -> some View {
        let daily = scale == .days || scale == .calendar
        let ids = (labels.map { Optional($0.id) } + [nil]).filter { bucket.totals[$0] != nil }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(bucketName(bucket, short: false)).font(.headline)
                Spacer(minLength: 4)
                Text(minutesString(bucket.minutes)).bold().monospacedDigit()
            }
            if selection.filter == .all {
                ForEach(ids, id: \.self) { id in
                    let label = labels.first { $0.id == id }
                    HStack {
                        LabelDot(label: label)
                        Text(label?.title ?? "Senza etichetta")
                        Spacer(minLength: 4)
                        Text(minutesString(bucket.totals[id] ?? 0)).monospacedDigit()
                    }.font(.subheadline)
                }
            }
            Button {
                if daily {
                    openDay(bucket.start)
                } else {
                    selection.cursor = max(NoteDay.allowedDates.lowerBound, bucket.start)
                    selection.graph = scale == .weeks ? .days : .weeks
                }
            } label: {
                HStack {
                    Text(daily ? "Apri in Giornata" : scale == .weeks ? "Mostra i giorni" : "Mostra le settimane")
                    Spacer()
                    Image(systemName: "arrow.right")
                }.font(.subheadline.bold()).frame(minHeight: 34).contentShape(Rectangle())
            }
        }
        .hoursCard()
    }

    var body: some View {
        let stats = HourStats(index: index, scale: scale, date: cursor, now: now, filter: selection.filter)
        VStack(spacing: 0) {
            Picker("Vista statistiche", selection: $selection.calendar) {
                Text("Andamento").tag(false)
                Text("Calendario").tag(true)
            }
            .pickerStyle(.segmented).padding(.horizontal)
            HStack(spacing: 0) {
                arrow(-1, stats.range)
                Text(title(stats.range)).font(.headline).frame(maxWidth: .infinity)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if cursor != NoteDay.calendar.startOfDay(for: now) {
                    Button("Oggi") { selection.cursor = nil }.font(.subheadline.bold()).frame(minHeight: 44)
                }
                arrow(1, stats.range)
            }.padding(.horizontal, 8)
            Divider()
            ScrollView {
                VStack(spacing: 12) {
                    VStack(spacing: 14) {
                        header(stats)
                        if selection.calendar {
                            calendar(stats)
                        } else {
                            Picker("Raggruppa per", selection: $selection.graph) {
                                ForEach([StatScale.days, .weeks, .months], id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            bars(stats)
                        }
                    }
                    .hoursCard()
                    if !selection.calendar { average(stats) }
                    if let bucket = stats.buckets.first(where: { ($0.start...$0.end).contains(cursor) }) {
                        detail(bucket)
                    }
                    Text("Solo intervalli conclusi fino a oggi. Le sovrapposizioni si sommano.")
                        .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
            }
            .background(Color(uiColor: .systemGroupedBackground))
        }
    }
}

// MARK: - Righe riportate

private struct ReportProjectsSheet: View {
    @ObservedObject var manager: ProjectManager
    @Environment(\.dismiss) private var dismiss
    @State private var ids: Set<UUID>
    @State private var query = ""

    init(manager: ProjectManager) {
        self.manager = manager
        _ids = State(initialValue: manager.preferences.reportProjectIDs ??
                     Set((manager.projects + manager.backupProjects).map(\.id)))
    }

    var body: some View {
        let all = Set((manager.projects + manager.backupProjects).map(\.id))
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        NavigationStack {
            List {
                HStack {
                    Button("Tutti") { ids = all }.buttonStyle(.borderless)
                    Spacer()
                    Text("\(ids.count) di \(all.count)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Nessuno") { ids.removeAll() }.buttonStyle(.borderless)
                }
                ForEach([false, true], id: \.self) { past in
                    let options = manager.grouped(backup: past, includeHidden: true)
                    let matches = options.filter { project in
                        let label = manager.labels.first { $0.id == project.labelID }
                        return term.isEmpty || project.displayName.localizedCaseInsensitiveContains(term)
                            || (past && project.archiveTitle(manager.preferences.monthFormat).localizedCaseInsensitiveContains(term))
                            || (label?.title ?? "Senza etichetta").localizedCaseInsensitiveContains(term)
                    }
                    if !matches.isEmpty {
                        Section(past ? "Mensilità passate" : "Progetti correnti") {
                            ForEach(matches) { project in
                                let label = manager.labels.first { $0.id == project.labelID }
                                let selected = ids.contains(project.id)
                                Button {
                                    if selected { ids.remove(project.id) } else { ids.insert(project.id) }
                                } label: {
                                    HStack {
                                        LabelDot(label: label)
                                        VStack(alignment: .leading) {
                                            Text(past ? project.archiveTitle(manager.preferences.monthFormat) : project.displayName)
                                                .accessibilityLabel(project.displayName)
                                            Text(label?.title ?? "Senza etichetta")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selected ? .blue : Color.secondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Cerca progetto o etichetta")
            .navigationTitle("Progetti da seguire")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Applica") {
                        manager.setPreference(\.reportProjectIDs, ids == all ? nil : ids)
                        if manager.operationError == nil { dismiss() }
                    }
                    .disabled(ids.isEmpty)
                }
            }
            .storageErrors(manager)
        }
    }
}

private struct RendicontoSheet: View {
    @ObservedObject var manager: ProjectManager
    @Environment(\.dismiss) private var dismiss
    @State var from: Date
    @State var to: Date
    @State private var filter = ReportSummary.Filter.pending
    @State private var records: [ReportRow]?
    @State private var revision: UUID?
    @State private var picks = Set<ReportRow.ID>()
    @State private var showProjects = false
    @State private var note: IntervalNote?

    private var projectsTitle: String {
        guard let ids = manager.preferences.reportProjectIDs else { return "Tutti i progetti" }
        return ids.count == 1 ? "1 progetto" : "\(ids.count) progetti"
    }

    private func figure(_ name: String, _ minutes: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.subheadline).foregroundStyle(.secondary)
            Text(minutesString(minutes)).font(.system(.title2, design: .rounded, weight: .bold))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func totals(_ summary: ReportSummary) -> some View {
        let total = Double(summary.pending) + Double(summary.reported)
        return VStack(spacing: 12) {
            HStack(spacing: 16) {
                figure("Da riportare", summary.pending)
                Divider().frame(height: 37)
                figure("Riportate", summary.reported)
            }
            ProgressView(value: total == 0 ? 0 : Double(summary.reported) / total)
                .tint(.green)
                .accessibilityLabel("Ore riportate")
        }
        .hoursCard()
    }

    private func row(_ item: ReportRow, canSelect: Bool) -> some View {
        let picked = picks.contains(item.id)
        let label = manager.labels.first { $0.id == item.labelID }
        let status = item.status
        let date = NoteDay.string(item.day, format: "d MMM yy")
        return HStack(spacing: 3) {
            Button {
                if item.selectable {
                    if picked { picks.remove(item.id) } else { picks.insert(item.id) }
                } else {
                    note = IntervalNote(record: item)
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: picked ? "checkmark.circle.fill" : symbol(status))
                        .font(.title2)
                        .foregroundStyle(picked ? Color.blue : color(status))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(.headline)
                        HStack(spacing: 4) {
                            LabelDot(label: label)
                            Text((label?.title ?? "Senza etichetta") + " · " + date)
                            if item.archived { Image(systemName: "archivebox").accessibilityLabel("Archivio") }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        Text(item.row.displayedTimes).font(.subheadline.monospacedDigit())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(minutesString(item.minutes)).font(.subheadline.bold().monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.6)
                        if let text = statusText(status) {
                            Text(text).font(.caption2.bold()).foregroundStyle(color(status))
                        }
                    }
                }
                .contentShape(Rectangle())
                .padding(.vertical, 11)
                .padding(.leading, 12)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(picked ? .isSelected : [])
            .disabled(!canSelect)
            .opacity(canSelect ? 1 : 0.5)
            .accessibilityHint(item.selectable ? "Seleziona tutta la riga" : "Apri la nota per controllare la riga")
            Button { note = IntervalNote(record: item) } label: {
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    .frame(width: 32, height: 48).contentShape(Rectangle())
            }
            .accessibilityLabel("Apri nota \(item.name) del \(date)")
        }
        .frame(maxWidth: .infinity)
        .background(picked ? Color.blue.opacity(0.07) : .clear)
    }

    private func symbol(_ status: ReportRow.Status) -> String {
        switch status {
        case .reported: return "checkmark.circle.fill"
        case .review, .incomplete: return "exclamationmark.circle"
        case .open: return "stopwatch"
        case .pending: return "circle"
        }
    }

    private func color(_ status: ReportRow.Status) -> Color {
        switch status {
        case .reported: return .green
        case .review, .incomplete: return .orange
        case .open, .pending: return .secondary
        }
    }

    private func statusText(_ status: ReportRow.Status) -> String? {
        switch status {
        case .review: return "Da rivedere"
        case .open: return "In corso"
        case .incomplete: return "Verifica orari"
        case .reported: return "Riportata"
        case .pending: return nil
        }
    }

    private func selectionBar(_ selected: [ReportRow]) -> some View {
        let minutes = selected.reduce(0) { addingMinutes($0, $1.minutes) }
        let undo = selected.first?.reported == true
        let count = selected.count == 1 ? "1 riga" : "\(selected.count) righe"
        let action = undo ? "Togli la spunta a \(count)" : "Segna \(count) " + (selected.count == 1 ? "come riportata" : "come riportate")
        return Button {
            if manager.setReported(selected, reported: !undo) { picks.removeAll() }
        } label: {
            Text(action + " · " + minutesString(minutes))
                .font(.subheadline.bold()).multilineTextAlignment(.center)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(.black).background(.yellow, in: RoundedRectangle(cornerRadius: 16))
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.regularMaterial)
    }

    private func rows(_ summary: ReportSummary) -> some View {
        let selected = summary.rows.filter { picks.contains($0.id) }
        let undo = selected.first?.reported
        let removing = undo ?? (filter == .reported || (filter == .all && summary.pending == 0))
        let options = summary.rows.filter { $0.selectable && $0.reported == removing }
        return ScrollView {
            VStack(spacing: 14) {
                totals(summary)
                Picker("Stato", selection: $filter) {
                    ForEach(ReportSummary.Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text(summary.rows.count == 1 ? "1 riga" : "\(summary.rows.count) righe").font(.headline)
                    Spacer()
                    Button { showProjects = true } label: {
                        Label(projectsTitle, systemImage: "line.3.horizontal.decrease")
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .padding(.horizontal, 4)
                if summary.rows.isEmpty {
                    let title = filter == .pending ? "Nessuna riga da riportare" : "Nessuna riga"
                    Text(title).font(.subheadline).foregroundStyle(.secondary).hoursCard()
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(summary.rows) { item in
                            row(item, canSelect: !item.selectable || undo == nil || undo == item.reported)
                            if item.id != summary.rows.last?.id { Divider().padding(.leading, 44) }
                        }
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                }
                if !options.isEmpty {
                    let action = removing ? "Seleziona tutte le riportate" : "Seleziona tutte le righe da riportare"
                    Button(picks.isEmpty ? action : "Deseleziona tutto") {
                        picks = picks.isEmpty ? Set(options.map(\.id)) : []
                    }.font(.subheadline)
                }
                if let excluded = summary.excludedText {
                    Button { filter = .all } label: {
                        Label(excluded, systemImage: "info.circle")
                            .font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Text("La spunta vale per tutti gli intervalli della riga. Non invia nulla all'esterno. Se correggi data o orari, la riga torna da rivedere.")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .safeAreaInset(edge: .bottom) {
            if !selected.isEmpty { selectionBar(selected) }
        }
        .disabled(revision != manager.timeRevision)
    }

    @ViewBuilder private var datePickers: some View {
        DatePicker("Da", selection: $from, in: NoteDay.allowedDates, displayedComponents: .date)
        DatePicker("A", selection: $to, in: NoteDay.allowedDates, displayedComponents: .date)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack { datePickers.fixedSize() }
                    VStack { datePickers }
                }
                .environment(\.locale, Locale(identifier: "it_IT"))
                .environment(\.calendar, NoteDay.calendar)
                .padding(.horizontal).padding(.top, 5)
                if let records {
                    rows(ReportSummary(records, from: from, to: to, projects: manager.preferences.reportProjectIDs, filter: filter))
                } else {
                    ProgressView("Caricamento…").frame(maxHeight: .infinity)
                }
            }
            .navigationTitle("Rendiconto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Oggi") { from = Date(); to = from }
                        Button("Questa settimana") { from = GoalPeriod.week.dates(containing: Date()).lowerBound; to = Date() }
                        Button("Questo mese") { from = GoalPeriod.month.dates(containing: Date()).lowerBound; to = Date() }
                        Button("Tutto lo storico") { from = NoteDay.allowedDates.lowerBound; to = Date() }
                    } label: {
                        Image(systemName: "calendar")
                            .frame(width: 38, height: 40).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Periodo rendiconto")
                }
            }
            .storageErrors(manager)
        }
        .onChange(of: filter) { picks.removeAll() }
        .onChange(of: from) { picks.removeAll() }
        .onChange(of: to) { picks.removeAll() }
        .onChange(of: manager.preferences.reportProjectIDs) { picks.removeAll() }
        .task(id: manager.timeRevision) {
            let current = manager.projects
            let past = manager.backupProjects
            let token = manager.timeRevision
            let fetched = await Task.detached(priority: .userInitiated) { ReportRow.collect(current: current, past: past) }.value
            if !Task.isCancelled, token == manager.timeRevision {
                picks = ReportRow.retainedSelection(picks, before: records ?? [], after: fetched)
                records = fetched
                revision = token
            }
        }
        .sheet(isPresented: $showProjects) { ReportProjectsSheet(manager: manager) }
        .fullScreenCover(item: $note) { route in
            IntervalNoteSheet(manager: manager, route: route)
        }
    }
}

struct HoursCountSheetView: View {
    private enum Page: String, CaseIterable {
        case totals = "Conteggio", day = "Giornata", goals = "Obiettivi", stats = "Statistiche"
    }

    @ObservedObject var manager: ProjectManager
    @Environment(\.dismiss) private var dismiss
    @State private var page: Page = .totals
    @State private var fromDate = Date()
    @State private var toDate = Date()
    @State private var selectedDay: Date?
    @State private var goalPeriod: GoalPeriod = .week
    @State private var goalDate: Date?
    @State private var stats = StatsSelection()
    @State private var expanded: Set<UUID?> = []
    @State private var showReport = false
    @State private var memoryForDay = false
    @State private var showIssues = false
    @State private var index: HoursIndex?
    @State private var note: IntervalNote?
    @State private var gapToFill: DayGap?

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("Sezione", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.top, 6)

                if let index {
                    switch page {
                    case .totals:
                        counts(index)
                    case .day:
                        TimelineView(.everyMinute) { _ in
                            DayView(index: index, labels: manager.labels, now: Date(),
                                    selected: $selectedDay, note: $note, gapToFill: $gapToFill)
                        }
                    case .goals:
                        TimelineView(.everyMinute) { _ in
                            GoalsView(manager: manager, index: index, now: Date(),
                                      period: $goalPeriod, selected: $goalDate)
                        }
                    case .stats:
                        TimelineView(.everyMinute) { _ in
                            StatisticsView(index: index, labels: manager.labels, now: Date(), selection: $stats) { date in
                                selectedDay = date
                                page = .day
                            }
                        }
                    }
                } else {
                    ProgressView("Calcolo in corso…").frame(maxHeight: .infinity)
                }
            }
            .navigationTitle(page == .totals ? "Conteggio ore" : page.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if page == .day {
                        Button { memoryForDay = true } label: { Image(systemName: "clock.badge.plus") }
                            .accessibilityLabel("A memoria")
                            .disabled(NoteDay.calendar.startOfDay(for: selectedDay ?? Date()) > Date()
                                      || manager.library.allProjects.isEmpty)
                    }
                    if page == .totals {
                        Button { showReport = true } label: { Image(systemName: "checkmark.circle") }
                            .accessibilityLabel("Rendiconto")
                    }
                    if let index, !index.issues.isEmpty {
                        Button(action: { showIssues = true }) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundColor(.red).font(.title2)
                        }.accessibilityLabel("Date da correggere")
                    }
                }
            }
        }
        .task(id: manager.timeRevision) {
            let input = manager.projects + manager.backupProjects
            let result = await Task.detached(priority: .userInitiated) { HoursIndex(projects: input) }.value
            if !Task.isCancelled { index = result }
        }
        .fullScreenCover(item: $note) { route in
            IntervalNoteSheet(manager: manager, route: route)
        }
        .sheet(isPresented: $showReport) {
            RendicontoSheet(manager: manager, from: fromDate, to: toDate)
        }
        .sheet(isPresented: $memoryForDay) {
            MemoryProjectList(manager: manager, date: selectedDay ?? Date())
        }
        .sheet(item: $gapToFill) { gap in
            FillGapSheet(manager: manager, gap: gap)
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

    private func counts(_ index: HoursIndex) -> some View {
        let totals = index.totals(from: fromDate, to: toDate)
        let byProject = expanded.isEmpty ? [:] : index.projectTotals(from: fromDate, to: toDate)
        return VStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack { dateFilters.fixedSize() }
                VStack { dateFilters }
            }
            .environment(\.locale, Locale(identifier: "it_IT"))
            .environment(\.calendar, NoteDay.calendar)
            .padding(.horizontal)
            Divider()
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(manager.labels) { label in
                        countRow(label, total: totals[label.id] ?? 0, groups: index.groups, minutes: byProject)
                    }
                    Divider()
                    countRow(nil, total: totals[nil] ?? 0, groups: index.groups, minutes: byProject)
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder private func countRow(_ label: ProjectLabel?, total: Int, groups: [HoursIndex.Group],
                                       minutes: [UUID: Int]) -> some View {
        let id = label?.id
        let open = expanded.contains(id)
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                if open { expanded.remove(id) } else { expanded.insert(id) }
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: open ? "chevron.down" : "chevron.right")
                    .font(.caption.bold()).frame(width: 12)
                LabelDot(label: label)
                Text(label?.title ?? "Senza etichetta").multilineTextAlignment(.leading)
                Spacer()
                Text(minutesString(total)).monospacedDigit().fixedSize()
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? "Espansa" : "Chiusa")
        if open {
            let projects = groups.filter { $0.labelID == id }
            if projects.isEmpty {
                Text("Nessun progetto").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(projects) { item in
                Button {
                    stats.filter = .project(item.id)
                    stats.cursor = min(Date(), max(fromDate, toDate))
                    page = .stats
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chart.bar").font(.caption)
                        Text(item.name).multilineTextAlignment(.leading)
                        Spacer()
                        Text(minutesString(minutes[item.id] ?? 0)).monospacedDigit().fixedSize()
                    }
                    .font(.subheadline).padding(.leading, 22)
                    .frame(minHeight: 40).contentShape(Rectangle())
                }
                .accessibilityHint("Mostra le statistiche del progetto")
            }
        }
    }

    @ViewBuilder private var dateFilters: some View {
        DatePicker("Da", selection: $fromDate, in: NoteDay.allowedDates, displayedComponents: .date)
        DatePicker("A", selection: $toDate, in: NoteDay.allowedDates, displayedComponents: .date)
    }
}

// MARK: - Operazioni in anteprima

// La sheet resta di SwiftUI: intercettiamo soltanto i tentativi di trascinarla
// via quando ci sono scelte non salvate, senza sostituire i normali dismiss.
private struct DiscardGuard: UIViewControllerRepresentable {
    let protects: Bool
    let ask: () -> Void

    final class GuardController: UIViewController, UIAdaptivePresentationControllerDelegate {
        weak var owner: UIPresentationController?
        weak var previous: UIAdaptivePresentationControllerDelegate?
        var protects = false
        var ask: (() -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        func install() {
            guard protects, viewIfLoaded?.window != nil else { uninstall(); return }
            var root: UIViewController = self
            while let parent = root.parent { root = parent }
            guard let presentation = root.presentationController, root.presentingViewController != nil,
                  presentation.delegate !== self else { return }
            uninstall()
            owner = presentation
            previous = presentation.delegate
            presentation.delegate = self
        }

        func uninstall() {
            if let owner, owner.delegate === self { owner.delegate = previous }
            owner = nil
        }

        func presentationControllerShouldDismiss(_ controller: UIPresentationController) -> Bool {
            !protects && (previous?.presentationControllerShouldDismiss?(controller) ?? true)
        }

        func presentationControllerDidAttemptToDismiss(_ controller: UIPresentationController) {
            if protects { ask?() }
        }
    }

    func makeUIViewController(context: Context) -> GuardController {
        let controller = GuardController()
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: GuardController, context: Context) {
        controller.protects = protects
        controller.ask = ask
        DispatchQueue.main.async { [weak controller] in controller?.install() }
    }

    static func dismantleUIViewController(_ controller: GuardController, coordinator: ()) {
        controller.uninstall()
    }
}

private struct SavedBatchView: View {
    @ObservedObject var manager: ProjectManager
    let receipt: LibraryUndo
    let summary: String
    let close: () -> Void
    let undone: () -> Void
    @State private var confirmUndo = false

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 50)).foregroundStyle(.green)
            Text(summary).font(.title3.bold()).multilineTextAlignment(.center)
            Button("Fine", action: close).buttonStyle(.borderedProminent).controlSize(.large)
            Button("Annulla l’intera operazione", role: .destructive) { confirmUndo = true }
                .alert("Annullare l’intera operazione?", isPresented: $confirmUndo) {
                    Button("No", role: .cancel) {}
                    Button("Annulla operazione", role: .destructive) {
                        if manager.undoBatch(receipt) { undone() }
                    }
                } message: { Text("Verranno ripristinate le righe e le mensilità precedenti.") }
        }
        .padding()
    }
}

private struct MergeDateSheet: View {
    let line: MergeReview.Line
    let format: MonthTitleFormat
    let apply: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    Text(line.source.archiveTitle(format)).font(.headline)
                    Text([line.original.giorno, line.row.orari, line.row.note].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline)
                    if case .failure(.missingYear) = NoteDay.parse(line.original.giorno) {
                        Menu {
                            let thisYear = NoteMonth(Date()).year
                            ForEach((2000...max(thisYear, 2000)).reversed(), id: \.self) { year in
                                if let full = NoteDay.completingYear(line.original.giorno, with: year) {
                                    Button(String(year)) { apply(full); dismiss() }
                                }
                            }
                        } label: { Label("Completa solo l’anno", systemImage: "calendar.badge.plus") }
                            .buttonStyle(.bordered)
                    }
                    DatePicker("Data", selection: $date, in: NoteDay.allowedDates, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .environment(\.locale, Locale(identifier: "it_IT"))
                        .environment(\.calendar, NoteDay.calendar)
                }.padding()
            }
            .navigationTitle("Correggi data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Usa data") { apply(NoteDay.calendar.startOfDay(for: date)); dismiss() }
                }
            }
        }
        .onAppear { date = line.row.date ?? Date() }
    }
}

private extension ArchiveFamily.Link {
    var icon: String {
        switch self {
        case .independent: return "doc.text"
        case .home: return "house.fill"
        case .archive: return "link"
        }
    }

    var tint: Color {
        switch self {
        case .independent: return .secondary
        case .home: return Color(uiColor: UIColor { style in
            style.userInterfaceStyle == .dark ? .systemMint : UIColor(red: 0.02, green: 0.42, blue: 0.33, alpha: 1)
        })
        case .archive: return .blue
        }
    }
}

private struct MergeProjectsSheet: View {
    @ObservedObject var manager: ProjectManager
    @Environment(\.dismiss) private var dismiss
    @State private var original: ProjectLibrary
    @State private var choice = MergeChoice()
    @FocusState private var editingName: Bool
    @State private var expanded: Set<UUID> = []
    @State private var creating = false
    @State private var step = 0
    @State private var now = Date()
    @State private var editingDate: MergeReview.Line?
    @State private var confirmSave = false
    @State private var discard = false
    @State private var saved: LibraryUndo?

    init(manager: ProjectManager, suggestion: MergeChoice? = nil) {
        self.manager = manager
        _original = State(initialValue: manager.library)
        if let suggestion {
            _choice = State(initialValue: suggestion)
            _step = State(initialValue: 2)
        }
    }

    private var sources: [Project] { original.backupProjects.filter { choice.sources.contains($0.id) } }
    private var options: [Project] {
        MergeReview.targets(original, label: sources.first?.labelID, excluding: choice.sources)
    }
    private var dirty: Bool { saved == nil && !choice.sources.isEmpty }

    var body: some View {
        NavigationStack {
            Group {
                if let saved {
                    SavedBatchView(manager: manager, receipt: saved, summary: "Progetti riuniti",
                                   close: { dismiss() }, undone: { dismiss() })
                } else if step == 0 { sourceList }
                else if step == 1 { destinationList }
                else { preview(MergeReview(choice, in: original, now: now)) }
            }
            .navigationTitle("Riunisci progetti")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if saved == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(step == 0 ? "Annulla" : "Indietro") {
                            if step != 0 { step -= 1 }
                            else if dirty { discard = true }
                            else { dismiss() }
                        }
                    }
                    if step == 0 {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Avanti") { step = 1 }.disabled(choice.sources.isEmpty)
                        }
                    }
                }
            }
            .alert("Uscire senza riunire i progetti?", isPresented: $discard) {
                Button("Rimani", role: .cancel) {}
                Button("Esci", role: .destructive) { dismiss() }
            }
            .sheet(item: $editingDate) { line in
                MergeDateSheet(line: line, format: original.preferences.monthFormat) { date in
                    choice.corrections[line.id] = date
                    choice.excluded.remove(line.id)
                    choice.confirmed.removeAll()
                }
            }
        }
        .background(DiscardGuard(protects: dirty) { discard = true })
        .storageErrors(manager)
    }

    private func badge(_ link: ArchiveFamily.Link, icon: Bool) -> some View {
        HStack(spacing: 4) {
            if icon { Image(systemName: link.icon).accessibilityHidden(true) }
            Text(link.rawValue)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(link.tint)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func sourceRow(_ source: Project, link: ArchiveFamily.Link?, name: String?) -> some View {
        let checked = choice.sources.contains(source.id)
        let format = original.preferences.monthFormat
        let date = source.titleMonth?.formatted(format)
        return Button {
            var ids = choice.sources
            if checked { ids.remove(source.id) } else { ids.insert(source.id) }
            choice = MergeChoice(sources: ids)
            creating = false
        } label: {
            HStack(spacing: 10) {
                check(checked)
                if let link {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name ?? source.archiveSortName).multilineTextAlignment(.leading)
                        Text((date.map { $0 + " · " } ?? "") + source.totalProjectTimeString)
                            .foregroundStyle(.secondary).font(.caption.monospacedDigit())
                    }
                    Spacer(minLength: 0)
                    badge(link, icon: true)
                } else {
                    Text(date ?? source.legacyPeriod?.formatted(format) ?? source.projectName)
                        .accessibilityLabel(source.displayName)
                    Spacer(minLength: 0)
                    Text(source.totalProjectTimeString).font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.leading, link == nil ? 22 : 0)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func sourceFamily(_ group: ArchiveFamily, link: ArchiveFamily.Link, name: String?) -> some View {
        if group.notes.count == 1, let first = group.notes.first {
            sourceRow(first, link: link, name: name)
        } else {
            let open = expanded.contains(group.id)
            let count = group.notes.filter { choice.sources.contains($0.id) }.count
            let minutes = group.notes.reduce(0) { addingMinutes($0, $1.totalProjectMinutes) }
            Button {
                if !expanded.insert(group.id).inserted { expanded.remove(group.id) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: link.icon).foregroundStyle(link.tint).frame(width: 22)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(name ?? group.name).multilineTextAlignment(.leading)
                            Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.bold())
                                .accessibilityHidden(true)
                        }
                        Text(count == 0 ? "\(group.notes.count) mesi · \(minutesString(minutes))" :
                                "\(count) su \(group.notes.count) selezionati")
                            .font(.caption).foregroundStyle(count > 0 ? Color.blue : Color.secondary)
                    }
                    Spacer(minLength: 0)
                    badge(link, icon: false)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Comprimi mensilità" : "Espandi mensilità")
            if open {
                ForEach(group.notes) { source in sourceRow(source, link: nil, name: nil) }
            }
        }
    }

    private var sourceList: some View {
        let home = Set(original.projects.map(\.id))
        let ordered = original.orderedArchives
        let all = ArchiveFamily.grouped(ordered)
        let linked = all.filter { $0.link(home: home) != .independent }
        let groups = Dictionary(grouping: all.filter { $0.link(home: home) == .independent } + linked,
                                by: { $0.notes.first?.labelID })
        let names = Project.choiceNames(in: ordered)
        let picked = sources.first
        let linkedSelection = linked.contains { group in group.notes.contains { choice.sources.contains($0.id) } }
        return List {
            Text("Scegli una o più note passate della stessa etichetta. Verificherai le righe prima di salvarle.")
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach([nil] + original.labels.map { Optional($0.id) }, id: \.self) { id in
                if let group = groups[id] {
                    let item = original.labels.first { $0.id == id }
                    // Non rimuovere le sezioni sopra la riga appena toccata.
                    // Anche «Senza etichetta» è una selezione, distinta da nessuna spunta.
                    let allowed = picked == nil || picked?.labelID == id
                    Section {
                        ForEach(group) { family in
                            sourceFamily(family, link: family.link(home: home), name: names[family.id])
                                .disabled(!allowed)
                                .opacity(allowed ? 1 : 0.65)
                        }
                    } header: {
                        HStack { LabelDot(label: item); Text(item?.title ?? "Senza etichetta") }
                            .opacity(allowed ? 1 : 0.4)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if linkedSelection {
                Label("Hai selezionato mensilità già collegate. Le righe scelte passeranno a un’altra Storia.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.medium)).symbolRenderingMode(.multicolor)
                    .padding().frame(maxWidth: .infinity, alignment: .leading).background(.bar)
            }
        }
    }

    @ViewBuilder private func destinationSection(_ title: String, projects: [Project], list: MergeDestinations) -> some View {
        if !projects.isEmpty {
            Section(title) {
                ForEach(projects) { target in
                    let suggested = list.matchingIDs.contains(target.id)
                    Button {
                        creating = false
                        choice.target = target.id
                        choice.confirmed.removeAll()
                    } label: {
                        HStack(spacing: 10) {
                            check(choice.target == target.id)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(list.displayNames[target.familyID] ?? target.projectName)
                                    .fontWeight(suggested ? .semibold : .regular)
                                    .multilineTextAlignment(.leading)
                                if list.displayNames[target.familyID] != nil {
                                    Text("\(target.noteRows.last?.giorno ?? "Nessuna data") · \(target.totalProjectTimeString)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if suggested {
                                    HStack(spacing: 4) {
                                        Image(systemName: "equal.circle").accessibilityHidden(true)
                                        Text("Stesso nome")
                                    }
                                    .font(.caption.weight(.medium)).foregroundStyle(.blue)
                                }
                            }
                            Spacer(minLength: 0)
                        }.frame(minHeight: 38).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .id(target.id)
                }
            }
        }
    }

    private func startCreating(_ proxy: ScrollViewProxy, name: String? = nil) {
        creating = true
        choice.target = nil
        choice.confirmed.removeAll()
        if let name { choice.name = name }
        DispatchQueue.main.async { proxy.scrollTo("newProjectName", anchor: .center) }
    }

    private func showExisting(_ id: UUID, proxy: ScrollViewProxy) {
        editingName = false
        creating = false
        choice.target = nil
        choice.confirmed.removeAll()
        withAnimation { proxy.scrollTo(id, anchor: .center) }
    }

    private func newProjectSection(_ list: MergeDestinations, proxy: ScrollViewProxy) -> some View {
        Section {
            Button { startCreating(proxy) } label: {
                HStack {
                    check(creating)
                    Text("Nuovo progetto")
                    Spacer()
                    Image(systemName: creating ? "chevron.down" : "chevron.right").font(.caption.bold())
                }.frame(minHeight: 38).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if creating {
                TextField("Nome del progetto", text: $choice.name)
                    .focused($editingName)
                    .submitLabel(.done)
                    .onSubmit { editingName = false }
                    .onChange(of: choice.name) { _, _ in choice.confirmed.removeAll() }
                    .id("newProjectName")
            }
            ForEach(list.suggestions, id: \.self) { name in
                let existing = list.existing(name)
                Button {
                    if let existing { showExisting(existing.id, proxy: proxy) }
                    else { startCreating(proxy, name: name) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: existing == nil ? "arrow.up.left" : "arrow.up")
                            .font(.footnote.bold()).frame(width: 20).foregroundStyle(.blue).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(name).multilineTextAlignment(.leading).foregroundStyle(.blue)
                            if let existing {
                                Text(existing.caption).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 36).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityHint(existing != nil ? "Vai ai progetti omonimi" : "Usa come nome del nuovo progetto")
            }
        }
    }

    private var destinationList: some View {
        let options = self.options
        let list = MergeDestinations(sources: sources, options: options, homeIDs: Set(original.projects.map(\.id)))
        let name = choice.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = creating ? list.existing(name) : nil
        let blocked = choice.target == nil && (!creating || name.isEmpty)
        return ScrollViewReader { proxy in
            VStack(spacing: 0) {
                List {
                    destinationSection("Progetti in Home", projects: list.home, list: list)
                    destinationSection("Solo in archivio", projects: list.archived, list: list)
                    newProjectSection(list, proxy: proxy)
                }
                .scrollDismissesKeyboard(.immediately)
                .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
                    if editingName { proxy.scrollTo("newProjectName", anchor: .center) }
                }
                // Una sola azione ad altezza costante: la tastiera non deve
                // coprire il campo quando l'ultima lettera completa un omonimo.
                Group {
                    if let duplicate {
                        Button { showExisting(duplicate.id, proxy: proxy) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                Text("Nome già in uso. Vedi progetto").font(.subheadline.weight(.semibold))
                                Image(systemName: "arrow.up").font(.caption.bold())
                            }
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                        }
                    } else {
                        Button { now = Date(); step = 2 } label: {
                            Text("Anteprima").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                                .foregroundStyle(.black).background(.yellow, in: RoundedRectangle(cornerRadius: 16))
                        }.disabled(blocked).opacity(blocked ? 0.45 : 1)
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
            }
            .background(Color(uiColor: .systemGroupedBackground))
        }
    }
    private func preview(_ review: MergeReview) -> some View {
        let target = review.destination.flatMap { Project.choiceNames(in: options)[$0.familyID] }
        return List {
            Section {
                if let destination = review.destination, original.projects.contains(where: { $0.id == destination.id }) {
                    Label(target ?? review.title, systemImage: "house")
                        .font(.title2.bold()).accessibilityHint("Progetto di destinazione in Home")
                } else { Text(target ?? review.title).font(.title2.bold()) }
                Text("Le date delle righe determinano il mese. Le righe deselezionate rimangono nelle note di origine.")
                    .font(.subheadline).foregroundStyle(.secondary)
                let split = Set(review.months.flatMap(\.lines).map(\.source.id)).filter { id in
                    review.months.filter { group in group.lines.contains { $0.source.id == id } }.count > 1
                }
                ForEach(review.sources.filter { split.contains($0.id) }) { source in
                    Label("\(source.archiveTitle(original.preferences.monthFormat)): righe di più mesi, separate nell’anteprima.", systemImage: "calendar")
                        .font(.footnote)
                }
                HStack {
                    Button("Seleziona tutto") { choice.excluded.removeAll(); choice.confirmed.removeAll() }
                    Spacer()
                    Button("Deseleziona tutto") {
                        choice.excluded = Set((review.invalid + review.months.flatMap(\.lines)).map(\.id))
                        choice.confirmed.removeAll()
                    }
                }.buttonStyle(.borderless).font(.subheadline)
            }
            if !review.invalid.isEmpty {
                Section("Date da correggere o lasciare dove sono") {
                    ForEach(review.invalid) { line in lineView(line, warning: true) }
                }
            }
            ForEach(review.months) { section in monthView(section) }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if let explanation = review.problem {
                    Text(explanation).font(.footnote).multilineTextAlignment(.center)
                }
                Button { confirmSave = true } label: {
                    Text("Riunisci progetti").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(.black).background(.yellow, in: RoundedRectangle(cornerRadius: 16))
                }
                .accessibilityIdentifier("confirmMerge")
                .disabled(!review.ready).opacity(review.ready ? 1 : 0.45)
                .padding(.horizontal, 8)
            }.padding(10).frame(maxWidth: .infinity).background(.bar)
        }
        .alert("Riunire in \(target ?? review.title)?", isPresented: $confirmSave) {
            Button("Annulla", role: .cancel) {}
            Button("Conferma") {
                if manager.unite(choice, comparedTo: original) { saved = manager.lastBatch }
            }
        } message: {
            Text("Righe da spostare: \(review.selectedCount). Le note rimaste vuote verranno rimosse. Eventuali orari coincidenti saranno conservati e conteggiati entrambi.")
        }
    }

    private func check(_ selected: Bool) -> some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.title3).foregroundStyle(selected ? Color.blue : Color.secondary)
            .accessibilityLabel(selected ? "Selezionata" : "Non selezionata")
    }

    private func lineView(_ line: MergeReview.Line, warning: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                if line.selected { choice.excluded.insert(line.id) }
                else { choice.excluded.remove(line.id) }
                choice.confirmed.removeAll()
            } label: {
                HStack {
                    check(line.selected)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(line.source.archiveTitle(original.preferences.monthFormat)).font(.caption).foregroundStyle(.secondary)
                        Text(line.row.giorno.isEmpty ? "Data mancante" : line.row.giorno).font(.subheadline.bold())
                        if !line.row.orari.isEmpty { Text(line.row.displayedTimes).font(.subheadline.monospacedDigit()) }
                        if !line.row.note.isEmpty { Text(line.row.note).font(.footnote) }
                        if warning && line.selected {
                            let issue: String = {
                                if case .failure(let reason) = NoteDay.parse(line.row.giorno) { return reason.rawValue }
                                return "Orari sovrapposti"
                            }()
                            Text(issue).font(.caption.bold()).foregroundStyle(.red)
                        }
                    }.opacity(line.selected ? 1 : 0.6)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { editingDate = line } label: {
                Image(systemName: "calendar").frame(width: 38, height: 44)
            }.buttonStyle(.borderless).accessibilityLabel("Correggi data")
        }
    }

    private func monthView(_ section: MergeReview.Section) -> some View {
        Section {
            if !section.existing.isEmpty {
                DisclosureGroup("Righe già presenti: \(section.existing.count)") {
                    ForEach(Array(section.existing.enumerated()), id: \.offset) { _, row in
                        Text("\(row.giorno) · \(row.displayedTimes)").font(.footnote)
                    }
                }
            }
            ForEach(section.lines) { line in lineView(line, warning: section.conflictIDs.contains(line.id)) }
            if section.needsReview {
                let overlap = !section.conflictIDs.isEmpty
                Label(overlap ? "Possibile doppio conteggio. Le righe coincidenti non saranno eliminate."
                      : "Più note nello stesso mese. Riunirne le righe selezionate?",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(overlap ? Color.red : Color.orange).font(.footnote.bold())
                Button {
                    if !choice.confirmed.insert(section.id).inserted { choice.confirmed.remove(section.id) }
                } label: {
                    HStack { check(choice.confirmed.contains(section.id)); Text("Confermo \(section.id.title)") }
                }
            }
        } header: {
            HStack {
                Text(section.id.title).font(.headline)
                Spacer()
                Text(minutesString(section.minutes)).monospacedDigit()
            }.textCase(nil)
        }
    }
}

// MARK: - Impostazioni
private struct ClosedMonthsSheet: View {
    @ObservedObject var manager: ProjectManager
    let plan: ClosedMonthsPlan
    @Environment(\.dismiss) private var dismiss
    @State private var reviewed: Set<UUID> = []
    @State private var saved: LibraryUndo?
    @State private var confirm = false

    private var count: Int { plan.selected(reviewed: reviewed).reduce(0) { $0 + $1.months.count } }

    private func projectRow(_ entry: ClosedMonthsPlan.Entry, names: [UUID: String]) -> some View {
        let project = entry.project
        let label = plan.original.labels.first { $0.id == project.labelID }
        let format = plan.original.preferences.monthFormat
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                LabelDot(label: label).accessibilityLabel(label?.title ?? "Senza etichetta")
                Text(names[entry.id] ?? project.projectName).font(.body.weight(.medium))
                Spacer(minLength: 4)
                if entry.reason == nil {
                    Text(project.totalProjectTimeString).font(.subheadline.monospacedDigit())
                }
            }
            if let reason = entry.reason {
                Text(reason).foregroundStyle(.secondary).font(.subheadline)
            } else {
                Text(entry.months.map { $0.formatted(format) }.joined(separator: " · "))
                    .foregroundStyle(.secondary).font(.subheadline)
                if !entry.existing.isEmpty {
                    Text("Aggiunta alle note esistenti: " + entry.existing.map { $0.formatted(format) }.joined(separator: ", "))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if entry.needsReview {
                    Label("Possibili ore doppie", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.bold()).foregroundStyle(.orange)
                    ForEach(Array(entry.overlaps.enumerated()), id: \.offset) { _, notice in
                        Text(notice).font(.footnote.monospacedDigit())
                    }
                    Button {
                        if !reviewed.insert(entry.id).inserted { reviewed.remove(entry.id) }
                    } label: {
                        Label("Includi e conserva tutte le righe",
                              systemImage: reviewed.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                            .font(.subheadline.weight(.medium)).frame(minHeight: 40)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityValue(reviewed.contains(entry.id) ? "Incluso" : "Escluso")
                }
            }
        }.padding(.vertical, 3)
    }

    private var overview: some View {
        let names = Project.choiceNames(in: plan.original.projects)
        let selected = plan.selected(reviewed: reviewed).count
        let button = count == 1 ? "Archivia 1 mensilità" : "Archivia \(count) mensilità"
        let summary = selected == 1 ? "1 progetto" : "\(selected) progetti"
        return List {
            if plan.eligible.isEmpty {
                Label("Nessun mese da archiviare", systemImage: "archivebox").font(.headline)
            } else {
                Section {
                    ForEach(plan.eligible) { entry in projectRow(entry, names: names) }
                } header: {
                    Text("\(summary) · \(count) mensilità").font(.headline).foregroundStyle(.primary)
                } footer: {
                    Text("I progetti archiviati rimangono in Home con la nota vuota. Quelli con possibili doppioni sono esclusi salvo tua conferma.")
                }
            }
            if !plan.unchanged.isEmpty {
                Section("Restano invariati") {
                    ForEach(plan.unchanged) { entry in projectRow(entry, names: names) }
                }
            }
        }
        .textCase(nil)
        .safeAreaInset(edge: .bottom) {
            if !plan.eligible.isEmpty {
                Button { confirm = true } label: {
                    Text(button).font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(.black).background(.yellow, in: RoundedRectangle(cornerRadius: 16))
                }
                .disabled(count == 0).opacity(count == 0 ? 0.45 : 1)
                .padding(.horizontal, 18).padding(.vertical, 10).background(.bar)
            }
        }
        .alert("Archiviare \(count) mensilità?", isPresented: $confirm) {
            Button("Annulla", role: .cancel) {}
            Button("Archivia") {
                if manager.archiveClosedMonths(plan, reviewed: reviewed) { saved = manager.lastBatch }
            }
        } message: {
            Text("Le righe verranno trasferite in Mensilità passate. I progetti resteranno disponibili in Home.")
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let saved {
                    SavedBatchView(manager: manager, receipt: saved,
                                   summary: count == 1 ? "1 mensilità archiviata" : "\(count) mensilità archiviate",
                                   close: { dismiss() }, undone: { dismiss() })
                } else { overview }
            }
            .navigationTitle("Archivia mesi conclusi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if saved == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
                }
            }
        }
        .storageErrors(manager)
    }
}

struct SettingsSheetView: View {
    @ObservedObject var projectManager: ProjectManager
    @ObservedObject private var runtime = TimerRuntime.shared
    @Environment(\.dismiss) private var dismiss
    @State private var plan: ClosedMonthsPlan?

    private func setting(_ name: String, accessibility: String, enabled: Bool,
                         action: @escaping () -> Void) -> some View {
        HStack(spacing: 16) {
            Text(name)
                .font(.headline)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: action) {
                Text(enabled ? "ON" : "OFF")
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(minWidth: 42)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(enabled ? Color.green : Color.red))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(accessibility)
            .accessibilityValue(enabled ? "Attivo" : "Disattivo")
        }
        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
    }

    var body: some View {
        NavigationStack {
            List {
                let prefs = projectManager.preferences
                setting("Apri Gestione Progetti sul progetto selezionato", accessibility: "Apri sul progetto selezionato",
                        enabled: prefs.opensAtSelection) {
                    projectManager.setPreference(\.openAtSelection, !prefs.opensAtSelection)
                }
                setting("Mostra lucchetti", accessibility: "Mostra lucchetti", enabled: prefs.locksVisible) {
                    projectManager.setPreference(\.showLocks, !prefs.locksVisible)
                }
                setting("Mostra mensilità passate", accessibility: "Mostra mensilità passate",
                        enabled: prefs.pastMonthsVisible) {
                    projectManager.setPreference(\.pastMonthsVisible, !prefs.pastMonthsVisible)
                }
                setting("Raggruppa per progetto", accessibility: "Raggruppa per progetto",
                        enabled: prefs.groupsPast) {
                    projectManager.setPreference(\.groupPastByProject, !prefs.groupsPast)
                }
                setting("Riordina automaticamente le note passate", accessibility: "Ordine automatico",
                        enabled: prefs.sortsPast) {
                    projectManager.setPreference(\.automaticPastOrder, !prefs.sortsPast)
                }
                Text(prefs.groupsPast
                     ? "Trascina un progetto per spostare il gruppo o un mese per riordinarlo al suo interno. Il primo spostamento attiva l’ordine manuale."
                     : "Trascina una mensilità per attivare l’ordine manuale libero. L’ordine dei gruppi resta salvato a parte.")
                    .font(.footnote).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Formato delle mensilità").font(.headline)
                    Picker("Formato delle mensilità", selection: Binding(
                        get: { projectManager.preferences.monthFormat },
                        set: { projectManager.setPreference(\.monthFormat, $0) }
                    )) {
                        ForEach(MonthTitleFormat.allCases, id: \.self) { format in
                            Text(format.rawValue).tag(format)
                        }
                    }.pickerStyle(.segmented)
                }.padding(.vertical, 8)
                Button { plan = ClosedMonthsPlan(projectManager.library) } label: {
                    HStack {
                        Label("Archivia mesi conclusi", systemImage: "archivebox")
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
                    }.frame(minHeight: 40)
                }
                setting("Consenti di aprire e chiudere le etichette", accessibility: "Etichette richiudibili",
                        enabled: prefs.groupsCanCollapse) {
                    projectManager.setPreference(\.allowCollapsing, !prefs.groupsCanCollapse)
                }
                if prefs.groupsCanCollapse {
                    setting("Pulsante giallo scorre attraverso le etichette collassate con '>'",
                            accessibility: "Includi etichette collassate", enabled: prefs.cycleIncludesCollapsedLabels) {
                        projectManager.setPreference(\.cycleIncludesCollapsedLabels, !prefs.cycleIncludesCollapsedLabels)
                    }
                }
                setting("Mostra cronometri sulla schermata di blocco",
                        accessibility: "Mostra cronometri sulla schermata di blocco", enabled: prefs.showsLiveTimers) {
                    projectManager.setPreference(\.lockScreenTimers, !prefs.showsLiveTimers)
                }
                if prefs.showsLiveTimers {
                    Text(runtime.activityNotice ?? "Mostra il nome e la durata dell'ultimo cronometro, anche per progetti nascosti. Se iOS termina la visualizzazione, il tempo continua a scorrere nell'app.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Impostazioni")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } }
            }
            .sheet(item: $plan) { ClosedMonthsSheet(manager: projectManager, plan: $0) }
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
    @State private var nameInUse = false

    private func create() {
        if projectManager.addProject(name: projectName, labelID: label.id) {
            presentationMode.wrappedValue.dismiss()
        }
    }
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
                    
                    if projectManager.library.hasNamesake(trimmed, label: label.id) { nameInUse = true }
                    else { create() }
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
        .duplicateProjectAlert($nameInUse, create: create)
        .storageErrors(projectManager)
    }
}

private extension View {
    func duplicateProjectAlert(_ presented: Binding<Bool>, create: @escaping () -> Void) -> some View {
        alert("Nome già in uso", isPresented: presented) {
            Button("Crea progetto separato", action: create)
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Il nuovo progetto avrà una Storia separata. Il nome non collega automaticamente le mensilità passate.")
        }
    }
}

struct ProjectManagerView: View {
    @ObservedObject var projectManager: ProjectManager
    @State private var opening: ProjectListOpening?
    @State private var didPosition = false

    init(projectManager: ProjectManager) {
        self.projectManager = projectManager
        _opening = State(initialValue: ProjectListOpening(projectManager.library, selection: projectManager.currentID))
    }

    @State private var newProjectName = ""
    @State private var nameInUse = false

    private func addProject() {
        if projectManager.addProject(name: newProjectName) { newProjectName = "" }
    }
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
    @State private var showMerge = false

    @State private var editingProjects = false
    @State private var archiveRefresh: [UUID?: UUID] = [:]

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

    private var expandedFamilies: Set<UUID> {
        var ids = projectManager.preferences.expandedPastFamilies ?? []
        if let id = opening?.revealFamily { ids.insert(id) }
        return ids
    }

    @ViewBuilder
    private func projectRows(_ group: [Project], backup: Bool) -> some View {
        if backup && projectManager.preferences.groupsPast {
            let outline = ArchiveOutline(group, expanded: expandedFamilies, searching: isSearching)
            ForEach(outline.rows) { row in
                Group {
                    if let note = row.note {
                        ProjectRowView(project: note, isBackupRow: true, projectManager: projectManager,
                                       editingProjects: editingProjects, nested: row.nested)
                    } else {
                        ArchiveHeader(family: row.family, expanded: row.expanded, searching: isSearching,
                                      manager: projectManager) {
                            if opening?.revealFamily == row.family.id { opening?.revealFamily = nil }
                            else { projectManager.togglePastFamily(row.family.id) }
                        }
                    }
                }
                .id(row.id)
                .moveDisabled(!row.nested && outline.families.count < 2)
            }
            .onMove { indices, offset in
                // List anticipa lo spostamento di una singola cella. In caso
                // di rifiuto o di blocco con figli deve rileggere il gruppo,
                // altrimenti mostra un ordine diverso da quello salvato.
                let old = projectManager.library
                projectManager.moveArchive(outline, indices: indices, offset: offset)
                if projectManager.library == old || indices.contains(where: {
                    outline.rows.indices.contains($0) && outline.rows[$0].note == nil
                }) {
                    archiveRefresh[group.first?.labelID] = UUID()
                }
            }
            .id(archiveRefresh[group.first?.labelID])
        } else {
            ForEach(group) { item in
                ProjectRowView(project: item, isBackupRow: backup,
                               projectManager: projectManager, editingProjects: editingProjects)
                    .id(ArchiveOutline.Row.ID.note(item.id))
            }
            .onMove { indices, offset in
                projectManager.moveProjects(group, backup: backup, indices: indices, offset: offset)
            }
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
            if !backup || prefs.pastMonthsVisible {
                if let unlabelled = groups[nil] {
                    projectRows(unlabelled, backup: backup)
                }
                ForEach(projectManager.labels) { label in
                    let group = groups[label.id] ?? []
                    let visibleEmptyLabel = !backup && !isSearching && !hidden.contains(label.id)
                    if !group.isEmpty || visibleEmptyLabel {
                        let revealed = opening?.backup == backup && opening?.revealLabel == label.id
                        let collapsed = prefs.groupsCanCollapse && !isSearching && !revealed && prefs[keyPath: collapseKey].contains(label.id)
                        LabelHeaderView(
                            label: label, projectManager: projectManager, isBackup: backup,
                            onCreateWithLabel: backup ? nil : { createProjectWithLabel = label },
                            isCollapsed: collapsed,
                            onToggleCollapse: isSearching ? nil : {
                                if revealed { opening?.revealLabel = nil; return }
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
                            Button("Anni mostrati") { showAnniMostratiBackup = true }
                        }
                        Button("Etichette mostrate") {
                            if backup { showEtichetteMostrateBackup = true }
                            else { showEtichetteMostrateCurrent = true }
                        }
                    }
                    .font(.subheadline)
                    .foregroundColor(.blue)
                    if backup && !projectManager.backupProjects.isEmpty {
                        Button { showMerge = true } label: {
                            Label("Riunisci progetti", systemImage: "arrow.triangle.merge")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(.blue)
                        .textCase(nil)
                    }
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
            Text(projectManager.preferences.pastMonthsVisible
                 ? "Cerca in tutti gli anni e in tutte le etichette, anche nascoste o chiuse."
                 : "Cerca nei progetti correnti, anche nelle etichette nascoste o chiuse.")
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
                ScrollViewReader { proxy in
                    List {
                        section(backup: false)
                        if projectManager.preferences.pastMonthsVisible { section(backup: true) }
                    }
                    .listStyle(.plain)
                    .environment(\.editMode, .constant(editingProjects ? .active : .inactive))
                    .onAppear {
                        guard !didPosition, let id = opening?.projectID else { return }
                        didPosition = true
                        DispatchQueue.main.async {
                            proxy.scrollTo(ArchiveOutline.Row.ID.note(id), anchor: .center)
                        }
                    }
                }

                if !isSearchFocused {
                    // ───────────── CREAZIONE PROGETTO & ETICHETTE ─────────────
                    HStack {
                        TextField("Nuovo progetto", text: $newProjectName)
                            .font(.title3)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                        Button(action: {
                            guard !newProjectName.isEmpty else { return }
                            if projectManager.library.hasNamesake(newProjectName, label: nil) { nameInUse = true }
                            else { addProject() }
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
                        .duplicateProjectAlert($nameInUse, create: addProject)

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
                    .padding(.bottom, 10)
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
            .sheet(isPresented: $showMerge) {
                MergeProjectsSheet(manager: projectManager)
            }
            .sheet(isPresented: $showHoursCount) {
                HoursCountSheetView(manager: projectManager)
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

// MARK: - A memoria

private struct MemoryProjectList: View {
    @ObservedObject var manager: ProjectManager
    let date: Date
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Project?
    @State private var registered = false
    @State private var term = ""

    var body: some View {
        var seen = Set<UUID>()
        let projects = manager.library.allProjects.filter {
            $0.matches(term) && seen.insert($0.familyID).inserted
        }
        let names = Project.choiceNames(in: manager.library.allProjects)
        let groups = Dictionary(grouping: projects, by: \.labelID)
        NavigationStack {
            List {
                ForEach([nil] + manager.labels.map { Optional($0.id) }, id: \.self) { id in
                    if let items = groups[id] {
                        let label = manager.labels.first { $0.id == id }
                        Section {
                            ForEach(items) { project in
                                Button { selected = project } label: {
                                    HStack {
                                        if let name = names[project.familyID] {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(name)
                                                Text("\(project.noteRows.last?.giorno ?? "Nessuna data") · \(project.totalProjectTimeString)")
                                                    .font(.caption).foregroundStyle(.secondary)
                                            }
                                        } else { Text(project.projectName) }
                                        Spacer()
                                        Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.caption)
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        } header: {
                            HStack { LabelDot(label: label); Text(label?.title ?? "Senza etichetta") }
                        }
                    }
                }
            }
            .navigationTitle("Scegli progetto")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } } }
            .searchable(text: $term, prompt: "Cerca progetto")
            .sheet(item: $selected, onDismiss: { if registered { dismiss() } }) { project in
                MemorySheet(manager: manager, project: project, date: date,
                            destination: .direct { registered = true })
            }
        }
    }
}

private struct MemoryCalendar: View {
    let range: ClosedRange<Date>
    let choose: (ClosedRange<Date>) -> Void
    let cancel: () -> Void
    @State private var month: Date
    @State private var anchor: Date?
    @State private var drag: ClosedRange<Date>?
    private let cal = NoteDay.calendar
    private let height: CGFloat = 45

    init(range: ClosedRange<Date>, cancel: @escaping () -> Void, choose: @escaping (ClosedRange<Date>) -> Void) {
        self.range = range
        self.cancel = cancel
        self.choose = choose
        _month = State(initialValue: GoalPeriod.month.dates(containing: range.lowerBound).lowerBound)
    }

    private var allowed: ClosedRange<Date> {
        NoteDay.allowedDates.lowerBound...min(Date(), NoteDay.allowedDates.upperBound)
    }

    private func changeMonth(_ step: Int) -> some View {
        let next = cal.date(byAdding: .month, value: step, to: month) ?? month
        return Button { month = next } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(!allowed.contains(next))
        .accessibilityLabel(step < 0 ? "Mese precedente" : "Mese successivo")
    }

    private func select(_ day: Date) {
        guard let first = anchor else { anchor = day; return }
        choose(min(first, day)...max(first, day))
    }

    private func calendar(_ geo: GeometryProxy) -> some View {
        let offset = (cal.component(.weekday, from: month) + 5) % 7
        let count = cal.range(of: .day, in: .month, for: month)?.count ?? 0
        let width = max(1, geo.size.width / 7)
        let selection = drag ?? anchor.map { $0...$0 } ?? range
        func day(at point: CGPoint) -> Date? {
            guard point.x >= 0, point.x < geo.size.width, point.y >= 0 else { return nil }
            let index = 7 * Int(point.y / height) + Int(point.x / width) - offset
            guard (0..<count).contains(index), let date = cal.date(byAdding: .day, value: index, to: month),
                  allowed.contains(date) else { return nil }
            return date
        }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(0..<(offset + count), id: \.self) { index in
                if index >= offset, let date = cal.date(byAdding: .day, value: index - offset, to: month) {
                    let end = selection.lowerBound == date || selection.upperBound == date
                    let selecting = anchor != nil || drag != nil
                    Button { select(date) } label: {
                        Text(String(index - offset + 1)).font(.body.weight(end ? .bold : .regular))
                            .frame(maxWidth: .infinity, minHeight: height)
                            .foregroundStyle(end && selecting ? Color.black : Color.primary)
                            .background {
                                if end && selecting { Circle().fill(.yellow).padding(2) }
                                else if end { Circle().stroke(Color.yellow, lineWidth: 2).padding(3) }
                            }
                            .background(selection.contains(date) && selection.lowerBound != selection.upperBound
                                        ? Color.yellow.opacity(0.23) : .clear)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    // Un doppio tocco rapido può produrre una sola attivazione del
                    // pulsante. Due tocchi distinti continuano a usare select(_:).
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        guard allowed.contains(date), anchor == nil || anchor == date else { return }
                        choose(date...date)
                    })
                    .disabled(!allowed.contains(date)).opacity(allowed.contains(date) ? 1 : 0.3)
                    .accessibilityLabel(NoteDay.string(date, format: "d MMMM yyyy"))
                    .accessibilityAddTraits(selecting && selection.contains(date) ? .isSelected : [])
                } else { Color.clear.frame(height: height) }
            }
        }
        .highPriorityGesture(DragGesture(minimumDistance: 12)
            .onChanged { event in
                guard let start = day(at: event.startLocation),
                      let end = day(at: event.location) else { return }
                drag = min(start, end)...max(start, end)
            }.onEnded { event in
                defer { drag = nil }
                guard let start = day(at: event.startLocation), let end = day(at: event.location) else { return }
                if start == end { select(end) }
                else { choose(min(start, end)...max(start, end)) }
            })
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack {
                    changeMonth(-1)
                    Spacer()
                    Text(NoteMonth(month).title).font(.title3.bold())
                    Spacer()
                    changeMonth(1)
                }
                HStack(spacing: 0) {
                    ForEach(["Lun", "Mar", "Mer", "Gio", "Ven", "Sab", "Dom"], id: \.self) { day in
                        Text(day).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                }
                GeometryReader { geo in calendar(geo) }.frame(height: 6 * height)
                Text(anchor.map { "Tocca di nuovo il \(NoteDay.string($0, format: "d MMMM")) per un solo giorno, oppure scegli l’altra data." }
                    ?? "Tocca due volte lo stesso giorno o due date diverse per un periodo.")
                    .font(.subheadline).multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                Spacer(minLength: 0)
            }.padding(.horizontal)
        }
        .navigationTitle("A memoria")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Annulla", action: cancel) }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Oggi") {
                    let today = cal.startOfDay(for: Date())
                    month = GoalPeriod.month.dates(containing: today).lowerBound
                    select(today)
                }
            }
        }
    }
}

private struct MemoryAmount: Equatable {
    var hours: String
    var remainder: String

    init(_ minutes: Int) {
        hours = String(minutes / 60)
        remainder = String(format: "%02d", minutes % 60)
    }

    var minutes: Int? {
        guard let h = Int(hours.isEmpty ? "0" : hours), let m = Int(remainder.isEmpty ? "0" : remainder),
              (0...8784).contains(h), (0...59).contains(m) else { return nil }
        return h * 60 + m
    }
}

// UIKit gestisce selezione e sostituzione nello stesso campo. Su iOS 18
// TextSelection può conservare indici UTF-16 di una durata ormai più lunga.
private struct DurationField: UIViewRepresentable {
    @Binding var text: String
    let hours: Bool

    final class Coordinator: NSObject, UITextFieldDelegate {
        var binding: Binding<String>
        let hours: Bool
        weak var field: UITextField?
        init(_ text: Binding<String>, hours: Bool) { binding = text; self.hours = hours }

        func textFieldDidBeginEditing(_ input: UITextField) {
            DispatchQueue.main.async { [weak input] in
                if input?.isFirstResponder == true { input?.selectAll(nil) }
            }
        }

        func textFieldDidEndEditing(_ input: UITextField) {
            let raw = input.text ?? ""
            if raw.isEmpty { binding.wrappedValue = hours ? "0" : "00" }
            else if !hours, let minutes = Int(raw), (0...59).contains(minutes) {
                binding.wrappedValue = String(format: "%02d", minutes)
            }
        }

        @objc func edit(_ sender: UITextField) { binding.wrappedValue = sender.text ?? "" }
        @objc func done() { field?.resignFirstResponder() }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text, hours: hours) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = "0"
        field.textAlignment = .right
        field.font = .monospacedDigitSystemFont(ofSize: 48, weight: .bold)
        field.keyboardType = .numberPad
        field.accessibilityLabel = hours ? "Ore" : "Minuti"
        field.adjustsFontSizeToFitWidth = true
        field.minimumFontSize = 24
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.edit), for: .editingChanged)
        context.coordinator.field = field
        let toolbar = UIToolbar()
        toolbar.items = [UIBarButtonItem(systemItem: .flexibleSpace),
                         UIBarButtonItem(title: "Fine", style: .done, target: context.coordinator,
                                         action: #selector(Coordinator.done))]
        toolbar.sizeToFit()
        field.inputAccessoryView = toolbar
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.binding = $text
        if field.text != text { field.text = text }
    }
}

private struct MemoryDuration: View {
    @Binding var amount: MemoryAmount

    private func field(hours: Bool) -> some View {
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            DurationField(text: hours ? $amount.hours : $amount.remainder, hours: hours)
                .frame(width: hours ? CGFloat(max(1, min(4, amount.hours.count))) * 32 + 8 : 72, height: 60)
                .alignmentGuide(.firstTextBaseline) { d in d.height * 0.79 }
            Text(hours ? "h" : "m").font(.title2.bold()).foregroundStyle(.secondary)
        }
    }

    private func shortcut(_ text: String, _ minutes: Int, enabled: Bool = true) -> some View {
        Button {
            amount = MemoryAmount(minutes)
        } label: {
            Text(text).font(.subheadline.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
        }
        .disabled(!enabled).opacity(enabled ? 1 : 0.4).buttonStyle(.plain)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                field(hours: true)
                field(hours: false)
            }
            HStack(spacing: 8) {
                let minutes = amount.minutes ?? 0
                shortcut("2h", 120)
                shortcut("6h", 360)
                Divider().frame(height: 20)
                shortcut("−5 min", minutes - 5, enabled: minutes > 5)
                shortcut("+5 min", minutes + 5, enabled: amount.minutes != nil && minutes <= 8784 * 60 - 5)
            }
        }
    }
}

private struct FixedDaySheet: View {
    let day: MemoryPlan.Day
    let change: (Int?) -> Void
    @State private var amount: MemoryAmount
    @Environment(\.dismiss) private var dismiss

    init(day: MemoryPlan.Day, change: @escaping (Int?) -> Void) {
        self.day = day
        self.change = change
        _amount = State(initialValue: MemoryAmount(day.fixed ?? day.total))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Text("Totale della giornata").font(.headline)
                    MemoryDuration(amount: $amount)
                    if day.existing > 0 {
                        Text("Incluse \(minutesString(day.existing)) già segnate.").font(.subheadline)
                    }
                    Text("Il resto verrà distribuito sugli altri giorni.").font(.subheadline).foregroundStyle(.secondary)
                    if let n = amount.minutes, n >= day.existing, n <= 1440 {
                        Button("Fissa") { change(n); dismiss() }.buttonStyle(.borderedProminent).controlSize(.large)
                    } else {
                        Text("Il totale non può togliere ore già segnate né superare 24 ore.")
                            .foregroundStyle(.red).font(.footnote)
                    }
                    if day.fixed != nil {
                        Button("Sblocca giornata") { change(nil); dismiss() }
                    }
                }.padding()
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(NoteDay.string(day.date, format: "EEEE d MMMM"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } } }
        }
        .presentationDetents([.height(455), .large])
    }
}

private struct MemorySheet: View {
    enum Destination {
        case direct(() -> Void)
        case editor(rows: [NoteRow], insert: ([NoteRow]) -> Void)

        var draftRows: [NoteRow]? {
            if case let .editor(rows, _) = self { return rows }
            return nil
        }
    }

    @ObservedObject var manager: ProjectManager
    let project: Project
    let destination: Destination
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MemoryRequest
    @State private var amount = MemoryAmount(120)
    @State private var showDates = true
    @State private var didChooseDates = false
    @State private var didStage = false
    private var multiple: Bool { draft.from != draft.to }
    @State private var pinning: MemoryPlan.Day?
    @State private var dirty = false
    @State private var discard = false
    @State private var confirm: MemoryPlan?
    @State private var saved: LibraryUndo?
    @State private var registered = ""
    @State private var index: MemoryIndex?
    @State private var keyboardUp = false

    init(manager: ProjectManager, project: Project, date: Date, destination: Destination) {
        self.manager = manager
        self.project = project
        self.destination = destination
        let day = NoteDay.calendar.startOfDay(for: min(date, Date()))
        _draft = State(initialValue: MemoryRequest(from: day, to: day, minutes: 120, band: .morning))
    }

    private var request: MemoryRequest {
        var request = draft
        request.minutes = amount.minutes ?? 0
        if !multiple {
            request.excluded.removeAll()
            request.pinned.removeAll()
            request.weekdaysOnly = false
        }
        return request
    }

    private var heading: some View {
        let start = NoteDay.string(draft.from, format: "d MMM yy")
        let end = NoteDay.string(draft.to, format: "d MMM yy")
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("A memoria").font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.7)
                Text(project.projectName).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { keyboardUp = false; showDates = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                    Text(multiple ? "\(start)\n\(end)" : start)
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 40).padding(.horizontal, 12)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
            .accessibilityLabel(multiple ? "Scegli periodo: \(start) – \(end)" : "Scegli giorno: \(start)")
            Button {
                if dirty { discard = true } else { dismiss() }
            } label: {
                Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                    .frame(width: 38, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Chiudi")
        }
    }

    private var bands: some View {
        HStack(spacing: 6) {
            ForEach(MemoryBand.allCases, id: \.self) { band in
                let selected = draft.band == band
                Button { draft.band = band } label: {
                    VStack(spacing: 6) {
                        Image(systemName: band.symbol).font(.title3).frame(height: 25)
                            .foregroundStyle(selected ? .yellow : Color.primary)
                        Text(band.rawValue).font(.caption.weight(.semibold))
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 66)
                    .foregroundStyle(selected ? .white : Color.primary)
                    .background(selected ? .black : Color(uiColor: .tertiarySystemFill),
                                in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func preview(_ day: MemoryPlan.Day) -> some View {
        HStack(spacing: 4) {
            Button {
                if day.enabled { draft.excluded.insert(day.date) }
                else { draft.excluded.remove(day.date) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: day.enabled ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(day.enabled ? Color.blue : Color.secondary)
                    Text(NoteDay.string(day.date, format: "EEE d/M"))
                        .font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(width: 90, height: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("\(day.enabled ? "Escludi" : "Includi") \(NoteDay.string(day.date))")
            VStack(spacing: 3) {
                if !day.enabled { Text("Escluso").foregroundStyle(.secondary) }
                else if day.slots.isEmpty { Text("–").foregroundStyle(.secondary) }
                else {
                    ForEach(day.slots, id: \.self) { slot in
                        Text(slot.display).foregroundStyle(day.overlap > 0 ? Color.red : Color.primary)
                    }
                }
            }
            .font(.caption.monospacedDigit()).frame(maxWidth: .infinity).padding(.vertical, 4)
            Button { pinning = day } label: {
                HStack(spacing: 4) {
                    if day.fixed != nil { Image(systemName: "lock.fill").font(.caption2) }
                    Text(minutesString(day.fixed ?? day.total)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .font(.subheadline.monospacedDigit().weight(.medium))
                .frame(width: 92, height: 44, alignment: .trailing).contentShape(Rectangle())
            }.disabled(!day.enabled)
            .accessibilityHint("Fissa o modifica il totale della giornata")
        }
        .opacity(day.enabled ? 1 : 0.6)
    }

    private func period(_ plan: MemoryPlan) -> some View {
        LazyVStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { draft.weekdaysOnly.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: draft.weekdaysOnly ? "checkmark.square.fill" : "square")
                        Text("Lun–ven")
                    }.frame(width: 90, height: 38, alignment: .leading)
                }.accessibilityValue(draft.weekdaysOnly ? "Attivo" : "Disattivo")
                Text("Nuovi orari").frame(maxWidth: .infinity)
                Text("Tot. giorno").frame(width: 92, alignment: .trailing)
            }.font(.caption.bold())
            ForEach(plan.days) { day in
                Divider()
                preview(day)
            }
            if plan.error == nil {
                Divider()
                ForEach(plan.byMonth, id: \.0) { month, n in
                    HStack {
                        Text(month.title)
                        Spacer()
                        Text("+ \(minutesString(n))").monospacedDigit()
                    }.font(.subheadline.bold()).padding(.top, 8)
                }
                Text("Tocca il totale di un giorno per fissarlo.")
                    .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
            }
        }
    }

    private func save(_ plan: MemoryPlan, overlap: Bool) {
        guard saved == nil, !didStage else { return }
        switch destination {
        case .editor(let rows, let insert):
            do {
                try manager.checkMemory(plan, for: project, draftRows: rows, allowOverlap: overlap, now: Date())
                didStage = true
                dirty = false
                insert(plan.inserted.map(\.newRow))
                dismiss()
            } catch { manager.operationError = error.localizedDescription }
        case .direct(let changed):
            guard manager.recordMemory(plan, for: project, allowOverlap: overlap) else { return }
            registered = "\(minutesString(plan.added)) in \(project.projectName)"
            saved = manager.lastBatch
            dirty = false
            changed()
        }
    }

    private func saveBar(_ plan: MemoryPlan) -> some View {
        let error = amount.minutes == nil ? "Inserisci ore intere e minuti da 0 a 59." : plan.error
        let count = plan.inserted.count
        let action = destination.draftRows == nil ? "Registra" : "Aggiungi alla nota"
        let title = multiple && destination.draftRows == nil ? "Registra \(count) \(count == 1 ? "giorno" : "giorni")" : action
        return VStack(spacing: 8) {
            if let error {
                Text(error).font(.footnote.weight(.medium)).multilineTextAlignment(.center).foregroundStyle(.red)
            } else if plan.overlap > 0 {
                Label("\(minutesString(plan.overlap)) in comune con altre attività.", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.bold()).foregroundStyle(.red)
            }
            Button {
                if plan.overlap > 0 { confirm = plan }
                else { save(plan, overlap: false) }
            } label: {
                Text(error != nil ? action : (plan.overlap > 0 ? "Controlla sovrapposizione" : title))
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(.black).background(.yellow, in: RoundedRectangle(cornerRadius: 16))
            }
            .disabled(error != nil || count == 0).opacity(error == nil ? 1 : 0.5)
        }.padding(.horizontal, 18).padding(.vertical, 10).background(.bar)
    }

    private func form(_ plan: MemoryPlan) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                heading
                MemoryDuration(amount: $amount)
                if plan.existing > 0 {
                    Button { draft.includeExisting.toggle() } label: {
                        HStack(spacing: 6) {
                            Text((draft.includeExisting ? "Include " : "In aggiunta alle ")
                                 + minutesString(plan.existing) + " già segnate")
                            Image(systemName: "arrow.left.arrow.right")
                        }.font(.subheadline.weight(.medium)).frame(minHeight: 34)
                    }
                }
                bands
                if multiple { period(plan) }
                else if plan.error == nil, let day = plan.inserted.first {
                    Text(day.slots.map(\.display).joined(separator: "  ·  "))
                        .font(.headline.monospacedDigit()).multilineTextAlignment(.center)
                        .padding(.vertical, 6)
                }
                if plan.error == nil && plan.overlap > 0 {
                    ForEach(plan.inserted.filter { $0.overlap > 0 }) { day in
                        VStack(alignment: .leading, spacing: 3) {
                            if multiple { Text(NoteDay.string(day.date)).bold() }
                            Text(day.conflicts.joined(separator: "\n"))
                        }.font(.footnote).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
        }
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .bottom) {
            if !keyboardUp { saveBar(plan) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
        .onChange(of: draft) { dirty = true }
        .onChange(of: amount) { dirty = true }
    }

    var body: some View {
        NavigationStack {
            Group {
                if showDates {
                    MemoryCalendar(range: draft.from...draft.to, cancel: {
                        if didChooseDates { showDates = false } else { dismiss() }
                    }) { range in
                        guard showDates else { return }
                        if range != (draft.from...draft.to) { dirty = true }
                        draft.from = range.lowerBound
                        draft.to = range.upperBound
                        draft.excluded = draft.excluded.filter { range.contains($0) }
                        draft.pinned = draft.pinned.filter { range.contains($0.key) }
                        if !multiple {
                            draft.excluded.removeAll()
                            draft.pinned.removeAll()
                            draft.weekdaysOnly = false
                        }
                        didChooseDates = true
                        showDates = false
                    }
                } else if let saved {
                    SavedBatchView(manager: manager, receipt: saved, summary: registered,
                                   close: { dismiss() }, undone: { dismiss() })
                } else if let index, index.revision == manager.timeRevision {
                    TimelineView(.everyMinute) { _ in
                        form(MemoryPlan(request, index: index, now: Date()))
                    }
                } else { ProgressView("Calcolo in corso…") }
            }
            .toolbar(showDates ? .visible : .hidden, for: .navigationBar)
            .alert("Uscire senza registrare?", isPresented: $discard) {
                Button("Rimani", role: .cancel) {}
                Button("Esci", role: .destructive) { dismiss() }
            }
            .alert(item: $confirm) { plan in
                let examples = plan.inserted.flatMap { day in
                    day.conflicts.map { NoteDay.string(day.date, format: "d/M") + " · " + $0 }
                }
                let more = examples.count > 4 ? "\nAltri conflitti: \(examples.count - 4)" : ""
                let details = examples.prefix(4).joined(separator: "\n") + more
                let action = destination.draftRows == nil ? "Registrare" : "Aggiungere alla nota"
                return Alert(title: Text("\(action) anche le ore sovrapposte?"),
                             message: Text("\(details)\n\nSaranno aggiunte tutte le \(minutesString(plan.added)), senza modificare le altre attività."),
                             primaryButton: .default(Text("Conferma")) { save(plan, overlap: true) },
                             secondaryButton: .cancel(Text("Indietro")))
            }
            .sheet(item: $pinning) { day in
                FixedDaySheet(day: day) { draft.pinned[day.date] = $0 }
            }
        }
        .background(DiscardGuard(protects: dirty && saved == nil) { discard = true })
        .presentationDetents(showDates ? [.height(490), .large] : [.large])
        .presentationDragIndicator(.visible)
        .storageErrors(manager)
        .task(id: manager.timeRevision) {
            guard saved == nil else { return }
            let projects = manager.memoryProjects(for: project, draftRows: destination.draftRows)
            let revision = manager.timeRevision
            let family = project.familyID
            let result = await Task.detached(priority: .userInitiated) {
                MemoryIndex(projects: projects, family: family, revision: revision)
            }.value
            if !Task.isCancelled { index = result }
        }
    }
}

extension MemoryPlan: Identifiable {
    var id: UUID { revision }
}

// MARK: - Orario di oggi

// Un solo riconoscitore decide fra tocco, pressione e scorrimento. Una
// volta lasciato il margine del tocco non si registra più per sbaglio,
// nemmeno tornando al centro o rilasciando in diagonale.
struct PunchGesture: Equatable {
    enum Action { case now, quick, memory }
    static let threshold: CGFloat = 32
    private(set) var moved = false
    private(set) var vertical: CGFloat = 0

    mutating func update(x: CGFloat, y: CGFloat) {
        if hypot(x, y) > 8 { moved = true }
        vertical = abs(y) > 8 && abs(y) > 1.25 * abs(x) ? y : 0
    }

    var direction: Action? { vertical == 0 ? nil : (vertical < 0 ? .quick : .memory) }
    var ready: Bool { abs(vertical) >= Self.threshold }
    var follow: CGFloat { min(1, max(-1, vertical / Self.threshold)) * 14 }

    func finish(held: Bool = false, cancelled: Bool = false) -> Action? {
        guard !cancelled else { return nil }
        if moved { return ready ? direction : nil }
        return held ? .quick : .now
    }
}

// Il tracciamento resta nel sistema di coordinate della finestra anche
// quando il cerchio sotto il dito si muove o si apre la tastiera.
private struct PunchTouchArea: UIViewRepresentable {
    let changed: (PunchGesture?) -> Void
    let perform: (PunchGesture.Action) -> Void

    final class Surface: UIView {
        var changed: ((PunchGesture?) -> Void)?
        var perform: ((PunchGesture.Action) -> Void)?
        private var origin: CGPoint?
        private var gesture = PunchGesture()
        private var hold: Timer?

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            hypot(point.x - bounds.midX, point.y - bounds.midY) <= min(bounds.width, bounds.height) / 2
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard origin == nil, let touch = touches.first else { return }
            origin = touch.location(in: window)
            gesture = PunchGesture()
            changed?(gesture)
            let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
                guard let self, self.origin != nil, !self.gesture.moved else { return }
                self.end(held: true)
            }
            RunLoop.main.add(timer, forMode: .common)
            hold = timer
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let origin, let point = touches.first?.location(in: window) else { return }
            gesture.update(x: point.x - origin.x, y: point.y - origin.y)
            if gesture.moved { hold?.invalidate() }
            changed?(gesture)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            touchesMoved(touches, with: event)
            end()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
            end(cancelled: true)
        }

        func end(held: Bool = false, cancelled: Bool = false) {
            guard origin != nil else { return }
            origin = nil
            hold?.invalidate()
            hold = nil
            changed?(nil)
            if let action = gesture.finish(held: held, cancelled: cancelled) { perform?(action) }
        }
    }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.isExclusiveTouch = true
        return surface
    }

    func updateUIView(_ uiView: Surface, context: Context) {
        uiView.changed = changed
        uiView.perform = perform
        uiView.isUserInteractionEnabled = context.environment.isEnabled
    }

    static func dismantleUIView(_ uiView: Surface, coordinator: ()) {
        uiView.changed = nil
        uiView.end(cancelled: true)
    }
}

private struct PunchButton: View {
    let size: CGFloat
    let namespace: Namespace.ID
    let perform: (PunchGesture.Action) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var gesture: PunchGesture?

    var body: some View {
        let ready = gesture?.ready == true
        let moving = gesture?.direction != nil
        let pressed = gesture != nil
        ZStack {
            RoundedRectangle(cornerRadius: size / 2, style: .continuous).fill(.black)
                .matchedGeometryEffect(id: "punch", in: namespace)
            if let direction = gesture?.direction {
                VStack(spacing: 5) {
                    Image(systemName: direction == .quick ? "clock.arrow.circlepath" : "calendar")
                        .font(size < 100 ? .title3 : .title)
                    Text(direction == .quick ? "Orari rapidi" : "A memoria")
                        .font(size < 100 ? .caption.bold() : .headline)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(ready ? .yellow : .white)
                .transition(.opacity)
            } else {
                Text("Pigia il tempo")
                    .font(size < 100 ? .headline : .title2)
                    .multilineTextAlignment(.center).foregroundStyle(.white)
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(x: reduceMotion || !pressed ? 1 : (ready || !moving ? 0.965 : 0.985),
                     y: reduceMotion || !pressed ? 1 : (ready ? 1.06 : (moving ? 1.015 : 0.965)))
        .offset(y: reduceMotion ? 0 : (gesture?.follow ?? 0))
        .overlay {
            PunchTouchArea(changed: { value in
                if value == nil && !reduceMotion {
                    withAnimation(.spring(duration: 0.3, bounce: 0.24)) { gesture = nil }
                } else { gesture = value }
            }, perform: perform)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: ready) { _, isReady in isReady }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pigia il tempo")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Tocca per registrare adesso. Scorri in alto per gli orari rapidi, in basso per A memoria.")
        .accessibilityAction { perform(.now) }
        .accessibilityAction(named: "Orari rapidi") { perform(.quick) }
        .accessibilityAction(named: "A memoria") { perform(.memory) }
    }
}

private struct QuickPunchPanel: View {
    @ObservedObject var manager: ProjectManager
    let request: DelayedPunch
    let namespace: Namespace.ID
    let close: () -> Void
    let record: (Date) -> Void
    @State private var manual = false
    @GestureState private var pull: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func option(_ minutes: Int, now: Date) -> some View {
        let time = now.addingTimeInterval(-Double(minutes * 60))
        let clock = NoteDay.string(time, format: "HH:mm")
        let enabled = manager.delayedProblem(request, at: time, now: now) == nil
        return Button { record(time) } label: {
            VStack(spacing: 7) {
                Text("\(minutes) min fa")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.white)
                HStack(spacing: 5) {
                    Image(systemName: request.timer == nil ? "play.fill" : "stop.fill")
                        .font(.footnote.weight(.heavy))
                    Text(clock).font(.title3.bold().monospacedDigit())
                }.foregroundStyle(.yellow)
            }
            .lineLimit(1).minimumScaleFactor(0.72)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 82)
            .background(Color(white: 0.15), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(request.action) alle \(clock), \(minutes) minuti fa")
        .accessibilityIdentifier("quick\(minutes)")
        .disabled(!enabled).opacity(enabled ? 1 : 0.38)
    }

    private func panel(at now: Date) -> some View {
        let message = manager.delayedProblem(request, at: now.addingTimeInterval(-300), now: now)
        return VStack(spacing: 0) {
            Button(action: close) {
                Capsule().fill(.white.opacity(0.42)).frame(width: 38, height: 5)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Chiudi pannello")
            .highPriorityGesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .updating($pull) { event, state, _ in state = max(0, event.translation.height) }
                .onEnded { event in if event.translation.height > 38 { close() } })
            HStack(spacing: 9) {
                ForEach([5, 15, 30], id: \.self) { option($0, now: now) }
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(.white.opacity(0.83))
                    .multilineTextAlignment(.center).padding(.top, 12)
            }
            Button { manual = true } label: {
                Label("Altra ora", systemImage: "clock")
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 54).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.top, 5)
        }
        .padding(.horizontal, 15).padding(.bottom, 8)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.28).ignoresSafeArea().onTapGesture(perform: close)
                .accessibilityHidden(true)
            TimelineView(.everyMinute) { _ in
                let now = Date()
                ViewThatFits(in: .vertical) {
                    panel(at: now).fixedSize(horizontal: false, vertical: true)
                    ScrollView { panel(at: now) }
                }
            }
            .frame(maxWidth: 560)
            .background {
                UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
                    .fill(.black)
                    .ignoresSafeArea(edges: .bottom)
                    .matchedGeometryEffect(id: "punch", in: namespace)
            }
            .offset(y: reduceMotion ? 0 : pull)
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .sheet(isPresented: $manual) {
            ManualPunchSheet(manager: manager, request: request, record: record)
        }
    }
}

private struct ManualPunchSheet: View {
    @ObservedObject var manager: ProjectManager
    let request: DelayedPunch
    let record: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Date?

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let now = Date()
            let chosen = request.wheelSelection(picked ?? now, now: now)
            let warning = manager.delayedProblem(request, at: chosen, now: now)
            VStack(spacing: 6) {
                DatePicker("Scegli orario", selection: Binding(
                    get: { chosen }, set: { picked = request.wheelSelection($0, now: Date()) }
                ), in: request.wheelRange(now: now), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.wheel)
                .environment(\.locale, Locale(identifier: "it_IT"))
                .environment(\.calendar, NoteDay.calendar)
                if let warning {
                    Text(warning).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                }
                Button {
                    dismiss()
                    record(chosen)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: request.timer == nil ? "play.fill" : "stop.fill")
                        Text("\(request.action) alle \(NoteDay.string(chosen, format: "HH:mm"))")
                    }
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(.black).background(.yellow, in: RoundedRectangle(cornerRadius: 16))
                }
                .disabled(warning != nil).opacity(warning == nil ? 1 : 0.5)
            }
            .padding(.horizontal, 16).padding(.bottom, 10)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .presentationDetents([.height(338)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
    }
}

// MARK: - Storia del progetto

private struct YellowControl: View {
    let side: CGFloat
    let months: Bool
    let enabled: (Int) -> Bool
    let step: (Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach([-1, 1], id: \.self) { direction in
                Button(action: { step(direction) }) {
                    Image(systemName: direction < 0 ? "chevron.up" : "chevron.down")
                        .font(.title2)
                        .frame(width: side, height: side / 2)
                        .contentShape(Rectangle())
                }
                .disabled(!enabled(direction))
                .opacity(enabled(direction) ? 1 : 0.4)
                .accessibilityLabel(months
                    ? (direction < 0 ? "Mensilità precedente" : "Mensilità successiva")
                    : (direction < 0 ? "Progetto precedente" : "Progetto successivo"))
            }
        }
        .background(.yellow, in: Circle())
        .overlay(Rectangle().frame(height: 1).allowsHitTesting(false))
        .overlay(Circle().stroke(.black, lineWidth: 2).allowsHitTesting(false))
    }
}

private struct HistoryList: View {
    @ObservedObject var manager: ProjectManager
    let project: Project
    let select: (NoteMonth) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showMerge = false

    var body: some View {
        let history = ProjectHistory(project, in: manager.library)
        let suggestion = manager.library.suggestedMerge(for: project)
        NavigationStack {
            List {
                ForEach(history.totals.keys.sorted(by: >), id: \.self) { year in
                    Section {
                        ForEach(history.pages.reversed().filter { $0.id.year == year }) { page in
                            Button { select(page.id) } label: {
                                HStack {
                                    Text(page.id.label)
                                    Spacer()
                                    Text(minutesString(page.minutes)).monospacedDigit()
                                }.frame(minHeight: 32).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    } header: {
                        HStack {
                            Text(String(year))
                            Spacer()
                            Text(minutesString(history.totals[year] ?? 0)).monospacedDigit()
                        }.font(.headline).foregroundStyle(.primary).textCase(nil)
                    }
                }
                if history.invalidCount > 0 {
                    Label("Righe senza data valida escluse: \(history.invalidCount)", systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.red)
                }
                if let suggestion {
                    Section {
                        Button("Riunisci progetti") { showMerge = true }
                    } header: {
                        Text("Mensilità omonime non collegate: \(suggestion.sources.count)").textCase(nil)
                    }
                }
            }
            .navigationTitle(project.projectName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
        }
        .sheet(isPresented: $showMerge) {
            MergeProjectsSheet(manager: manager, suggestion: suggestion)
        }
    }
}

// MARK: - ContentView

struct ContentView: View {
    @ObservedObject var projectManager: ProjectManager
    @State private var story: ProjectHistory?
    @State private var storyMonth: NoteMonth?
    @State private var showAllMonths = false
    @State private var emptyHistory = false
    @State private var showMerge = false
    @State private var suggestion: MergeChoice?
    @State private var delayed: DelayedPunch?
    @State private var directMemory: Project?
    @State private var punchReceipt: LibraryUndo?
    @Namespace private var punchNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        guard story == nil, !isEditingNote, !showManager, !query.isEmpty,
              projectManager.timerFocus == nil else { return }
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
            .opacity(delayed == nil ? 1 : 0)

            if backup {
                Button(action: projectManager.returnToCurrent) {
                    Text("Torna ai progetti correnti")
                        .multilineTextAlignment(.center)
                        .frame(width: size, height: size)
                }
            } else if delayed == nil {
                PunchButton(size: size, namespace: punchNamespace, perform: punch)
                    .disabled(projectManager.currentProject == nil)
            } else {
                Color.clear.frame(width: size, height: size)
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
            .opacity(delayed == nil ? 1 : 0)
        }
        .foregroundColor(.black)
        .frame(height: size)
    }

    private var punchAnimation: Animation? {
        reduceMotion ? nil : .spring(duration: 0.31, bounce: 0.12)
    }

    private func punch(_ action: PunchGesture.Action) {
        guard delayed == nil, !projectManager.isBackup, let project = projectManager.currentProject,
              directMemory == nil, !isEditingNote, story == nil else { return }
        punchReceipt = nil
        switch action {
        case .now:
            projectManager.tapTimer()
        case .quick:
            isHomeSearchFocused = false
            let request = projectManager.delayedPunch()
            withAnimation(punchAnimation) { delayed = request }
        case .memory:
            isHomeSearchFocused = false
            directMemory = project
        }
    }

    private func closeQuick() {
        withAnimation(punchAnimation) { delayed = nil }
    }

    private func recordQuick(_ request: DelayedPunch, time: Date) {
        guard delayed != nil else { return }
        closeQuick()
        if projectManager.applyDelayed(request, at: time), let receipt = projectManager.lastBatch {
            punchReceipt = receipt
            UIAccessibility.post(notification: .announcement, argument: receipt.title)
        }
    }

    @ViewBuilder private var lastPunch: some View {
        if let receipt = punchReceipt,
           projectManager.lastBatch?.id == receipt.id, projectManager.library == receipt.after,
           projectManager.currentID == receipt.previousSelection, !isEditingNote, story == nil {
            HStack(spacing: 8) {
                Text(receipt.title).font(.subheadline.monospacedDigit()).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                Button("Annulla") {
                    if projectManager.undoBatch(receipt) { punchReceipt = nil }
                }.font(.subheadline.bold()).foregroundStyle(.yellow).frame(minHeight: 44)
                Button { punchReceipt = nil } label: {
                    Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(.white)
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Nascondi")
            }
            .padding(.leading, 14)
            .background(.black, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 12).padding(.bottom, 6)
            .task(id: receipt.id) {
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                if receipt.id == punchReceipt?.id { punchReceipt = nil }
            }
        }
    }

    private func openStory() {
        guard let project = projectManager.currentProject else { return }
        isHomeSearchFocused = false
        let history = ProjectHistory(project, in: projectManager.library)
        guard !history.pages.isEmpty else {
            suggestion = projectManager.library.suggestedMerge(for: project)
            emptyHistory = true
            return
        }
        storyMonth = projectManager.isBackup ? project.legacyPeriod : nil
        story = history
    }

    private func leaveStory() {
        story = nil
        storyMonth = nil
    }

    private func refreshStory() {
        guard story != nil else { return }
        guard let project = projectManager.currentProject else { leaveStory(); return }
        let refreshed = ProjectHistory(project, in: projectManager.library)
        if refreshed.pages.isEmpty { leaveStory() }
        else { story = refreshed }
    }

    private func storyContent(_ history: ProjectHistory, page: ProjectHistory.Page, compact: Bool,
                              size: CGFloat) -> some View {
        let year = page.id.year
        let minutes = history.totals[year] ?? 0
        return Group {
            NoteView(project: page.presentation, projectManager: projectManager, compact: compact,
                     editingProject: .constant(nil), onHistory: leaveStory, storyMonth: page.id)
                .id(page.id)
                .environment(\.colorScheme, .light)
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .clipped().padding(.horizontal, compact ? 6 : 20)
            HStack(spacing: 10) {
                Button { showAllMonths = true } label: {
                    HStack(spacing: 6) {
                        Text("Tot \(String(year)): \(minutesString(minutes))")
                            .font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                        Image(systemName: "chevron.right").font(.subheadline.bold())
                    }.frame(minHeight: 48).contentShape(Rectangle())
                }
                .accessibilityHint("Storico completo")
                Spacer(minLength: 0)
                YellowControl(side: size, months: true,
                              enabled: { history.adjacent($0, to: page.id) != nil },
                              step: { storyMonth = history.adjacent($0, to: page.id)?.id })
            }
            .padding(.horizontal, compact ? 16 : 24)
            .foregroundStyle(.black)
        }
    }

    private func lowerRow(size: CGFloat, list: [Project], width: CGFloat) -> some View {
        let count = projectManager.activeTimers().count
        let inset = size < 120 ? 16.0 : 30.0
        let margin = count == 0 ? inset : min(inset, max(8, (width - 2 * size - 60) / 2))
        let side = count == 0 ? size : min(size, max(76, (width - 2 * margin - 60) / 2))
        return HStack(spacing: 0) {
            Button(action: { showManager = true }) {
                Text("Gestione\nProgetti")
                    .font(side < 94 ? .subheadline.bold() : .headline)
                    .multilineTextAlignment(.center)
                    .frame(width: side, height: side)
                    .background(.white, in: Circle())
                    .overlay(Circle().stroke(.black, lineWidth: 2))
            }
            Spacer(minLength: 0)
            if count > 0 {
                Button {
                    isHomeSearchFocused = false
                    TimerRuntime.shared.presentTimers()
                } label: {
                    VStack(spacing: 0) {
                        Image(systemName: "stopwatch.fill").font(.system(size: 18))
                        Text(String(count)).font(.caption.bold().monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(width: 46, height: 46)
                    .background(.white, in: Circle())
                    .overlay(Circle().stroke(.black, lineWidth: 2))
                }
                .accessibilityLabel("Cronometri attivi")
                .accessibilityValue(String(count))
                Spacer(minLength: 0)
            }
            YellowControl(side: side, months: false, enabled: { _ in !list.isEmpty },
                          step: { projectManager.step($0, in: list) })
                .opacity(list.isEmpty ? 0.55 : 1)
        }
        .foregroundColor(.black)
        .padding(.horizontal, margin)
    }

    var body: some View {
        let backup = projectManager.isBackup
        let list = projectManager.navigationProjects(backup: backup, query: query)
        GeometryReader { geo in
            let compact = geo.size.height < 550
            let size: CGFloat = compact ? min(94, max(80, geo.size.height * 0.235)) : min(140, max(80, (geo.size.width - 56) / 2))
            let spacing: CGFloat = compact ? 6 : 16
            let typingInLandscape = isHomeSearchFocused && geo.size.height < 270
            VStack(spacing: spacing) {
                if let story, let page = story.page(at: storyMonth) {
                    storyContent(story, page: page, compact: compact, size: size)
                } else if let project = editingProject ?? projectManager.currentProject {
                    let focus = projectManager.timerFocus
                    NoteView(project: project, projectManager: projectManager, compact: compact,
                             editingProject: $editingProject,
                             focusRowID: focus?.projectID == project.id ? focus?.rowID : nil,
                             focusToken: focus?.token, onHistory: openStory)
                        .environment(\.colorScheme, .light)
                        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .clipped()
                        .padding(.horizontal, compact || isEditingNote ? 6 : 20)
                        .overlay(alignment: .bottom) { lastPunch }
                } else {
                    NoNotesPromptView(onOk: { showManager = true }, onNonCHoSbatti: { showNoSbatti = true })
                        .frame(maxHeight: .infinity)
                }
                if story == nil && showHomeSearch && projectManager.currentID != nil && !isEditingNote {
                    searchBar
                    if !query.isEmpty && list.isEmpty {
                        Text("Nessun risultato").font(.caption).foregroundStyle(.black)
                    }
                }
                if story == nil && !isEditingNote && !typingInLandscape {
                    timerRow(size: size, backup: backup)
                    lowerRow(size: size, list: list, width: geo.size.width)
                        .opacity(delayed == nil ? 1 : 0)
                }
            }
            .padding(.vertical, compact ? 4 : 12)
            .frame(width: max(0, geo.size.width), height: max(0, geo.size.height))
            .background(Color(hex: "#54c0ff").ignoresSafeArea())
            .allowsHitTesting(delayed == nil)
            .accessibilityHidden(delayed != nil)
            .overlay {
                if let delayed {
                    QuickPunchPanel(manager: projectManager, request: delayed, namespace: punchNamespace,
                                    close: closeQuick, record: { recordQuick(delayed, time: $0) })
                        .transition(.opacity)
                }
            }
            .overlay {
                if showMedal {
                    PopupView(message: "Congratulazioni! Hai guadagnato la medaglia “Sbattimenti zero eh”")
                        .transition(.scale)
                }
            }
        }
        .storageErrors(projectManager)
        .alert(suggestion == nil ? "Nessuna mensilità con date valide" : "Mensilità non collegate",
               isPresented: $emptyHistory) {
            if suggestion != nil {
                Button("Riunisci progetti") { showMerge = true }
                Button("Annulla", role: .cancel) {}
            } else { Button("OK", role: .cancel) {} }
        } message: {
            if let suggestion {
                Text("Mensilità passate con lo stesso nome e la stessa etichetta: \(suggestion.sources.count). Rinominare non le collega. Controlla l’anteprima prima di riunirle a questo progetto.")
            } else {
                Text("Storia usa le date complete delle righe, non il nome del progetto. Per collegare vecchie note usa «Riunisci progetti» in Mensilità passate.")
            }
        }
        .sheet(isPresented: $showMerge, onDismiss: {
            if let project = projectManager.currentProject, project.id == suggestion?.target,
               !ProjectHistory(project, in: projectManager.library).pages.isEmpty { openStory() }
            suggestion = nil
        }) {
            MergeProjectsSheet(manager: projectManager, suggestion: suggestion)
        }
        .sheet(isPresented: $showAllMonths) {
            if let project = projectManager.currentProject {
                HistoryList(manager: projectManager, project: project) { month in
                    storyMonth = month
                    showAllMonths = false
                }
            }
        }
        .onChange(of: projectManager.timeRevision) { refreshStory() }
        .sheet(item: $directMemory) { project in
            MemorySheet(manager: projectManager, project: project, date: Date(), destination: .direct {})
        }
        .onChange(of: projectManager.currentID) { punchReceipt = nil; delayed = nil }
        .onChange(of: projectManager.timeRevision) {
            if let receipt = punchReceipt, projectManager.library != receipt.after { punchReceipt = nil }
        }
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
        .onChange(of: projectManager.timerFocus) {
            if projectManager.timerFocus != nil { leaveStory(); showAllMonths = false }
        }
        .onChange(of: homeSearchCurrent) { projectManager.clearTimerFocus(); reconcileSearch(in: list) }
        .onChange(of: homeSearchBackup) { projectManager.clearTimerFocus(); reconcileSearch(in: list) }
        .onChange(of: showHomeSearch) { reconcileSearch(in: list) }
        .onChange(of: projectManager.currentID) { reconcileSearch(in: list) }
        .onChange(of: list.map(\.id)) { reconcileSearch(in: list) }
        .onChange(of: showManager) { reconcileSearch(in: list) }
        .onChange(of: isEditingNote) { reconcileSearch(in: list) }
    }
}

// MARK: - Schermata di blocco

// Un solo proprietario del registro, anche quando iOS avvia l'intent a freddo.
@MainActor
final class TimerRuntime: ObservableObject {
    static let shared = TimerRuntime()
    let manager = ProjectManager()
    private var queuedPanel: TimerPanel?
    @Published private(set) var activityNotice: String?

    private var updates: Task<Void, Never>?
    private var nextStart: Task<Void, Never>?

    private init() {
        manager.onLibraryChange = { [weak self] in self?.synchronize() }
    }

    func presentTimers(confirming id: String? = nil) {
        queuedPanel = TimerPanel(confirming: id)
        showQueuedPanel()
    }

    // Un tocco sull'isola può arrivare con una o più schede già aperte.
    // Presentiamo sopra l'ultima, senza chiuderla né perdere eventuali bozze.
    func showQueuedPanel() {
        guard let panel = queuedPanel, manager.loadError == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
              var presenter = scene.keyWindow?.rootViewController else { return }
        while let next = presenter.presentedViewController { presenter = next }
        if let transition = presenter.transitionCoordinator,
           transition.animate(alongsideTransition: nil, completion: { [weak self] _ in
               Task { @MainActor in self?.showQueuedPanel() }
           }) { return }
        queuedPanel = nil
        if let list = presenter as? UIHostingController<TimersSheet> {
            list.rootView.panel.requestedConfirmation = panel.requestedConfirmation
        } else {
            let list = UIHostingController(rootView: TimersSheet(manager: manager, panel: panel))
            list.modalPresentationStyle = .pageSheet
            presenter.present(list, animated: true)
        }
    }

    // Un link può solo navigare. Non può fermare un cronometro né
    // autorizzare il salvataggio, neppure se proviene da un'altra app.
    func openTimersURL(_ url: URL) {
        guard let route = URLComponents(url: url, resolvingAgainstBaseURL: false),
              route.scheme == MonteOreAttributes.timersURL.scheme,
              route.host == MonteOreAttributes.timersURL.host, route.path.isEmpty else { return }
        let now = Date()
        let id = route.queryItems?.first(where: { $0.name == "conferma" })?.value
        let item = manager.activeTimers(now: now).first { $0.id == id && $0.needsConfirmation(at: now) }
        presentTimers(confirming: item?.id)
    }

    // Le scritture del registro sono sincrone; ActivityKit è asincrono.
    // Serializzare gli aggiornamenti evita due Live Activity premendo rapidamente.
    @discardableResult
    func synchronize() -> Task<Void, Never> {
        let prior = updates
        let update = Task { [weak self] in
            await prior?.value
            guard let self else { return }
            await self.reconcile()
        }
        updates = update
        return update
    }

    private func reconcile() async {
        typealias Live = Activity<MonteOreAttributes>
        let now = Date()
        nextStart?.cancel()
        if let date = manager.timerCandidates.compactMap(\.startedAt).last(where: { $0 > now }) {
            nextStart = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(min(86400, date.timeIntervalSince(now)))) }
                catch { return }
                self?.manager.objectWillChange.send()
                self?.synchronize()
            }
        }
        let activities = Live.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        let enabled = manager.preferences.showsLiveTimers
        let authorized = ActivityAuthorizationInfo().areActivitiesEnabled
        let installed = Bundle.main.builtInPlugInsURL.map {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("MonteOreLive.appex").path)
        } ?? false
        activityNotice = nil
        if enabled && !installed {
            activityNotice = "Estensione assente. Durante l'installazione conserva l'estensione MonteOreLive."
        } else if enabled && !authorized {
            activityNotice = "Le attività in tempo reale sono disattivate in iOS."
        }
        let timers = manager.activeTimers(now: now)
        guard manager.loadError == nil, enabled, authorized, installed,
              let state = Self.state(for: timers, labels: manager.labels) else {
            for activity in activities { await activity.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let content = ActivityContent(state: state, staleDate: state.confirmAfter > now ? state.confirmAfter : nil)
        if let activity = activities.first {
            for duplicate in activities.dropFirst() { await duplicate.end(nil, dismissalPolicy: .immediate) }
            if activity.content.state != state || activity.content.staleDate != content.staleDate {
                await activity.update(content)
            }
        } else if UIApplication.shared.applicationState == .active {
            do {
                _ = try Live.request(attributes: MonteOreAttributes(), content: content, pushType: nil)
            } catch {
                activityNotice = "Impossibile mostrare il cronometro sulla schermata di blocco. I tempi sono salvati nell'app."
            }
        }
    }

    nonisolated static func state(for timers: [WorkInterval], labels: [ProjectLabel] = []) -> MonteOreAttributes.ContentState? {
        guard let item = timers.first, let start = item.startedAt, let threshold = item.confirmationDate else { return nil }
        // Limite di 4 KB: niente immagini, nomi delle etichette o note nel contenuto.
        let rgb = labels.first(where: { $0.id == item.labelID })?.liveRGB
        let name = String(item.projectName.unicodeScalars.prefix(128))
        return .init(intervalID: item.id, projectName: name, startedAt: start,
                     confirmAfter: threshold, otherCount: timers.count - 1, labelRGB: rgb)
    }
}

// MARK: - App Entry
@main
struct MyTimeTrackerApp: App {
    @Environment(\.scenePhase) private var phase
    @StateObject private var projectManager = TimerRuntime.shared.manager

    var body: some Scene {
        WindowGroup {
            Group {
                if projectManager.loadError != nil {
                    RecoveryView(manager: projectManager)
                } else {
                    ContentView(projectManager: projectManager)
                }
            }
            .onOpenURL { url in
                TimerRuntime.shared.openTimersURL(url)
            }
            .onContinueUserActivity(NSUserActivityTypeLiveActivity) { _ in
                TimerRuntime.shared.presentTimers()
            }
            .onChange(of: phase, initial: true) {
                if phase == .active {
                    projectManager.refreshTimerCandidates()
                    projectManager.objectWillChange.send()
                    TimerRuntime.shared.synchronize()
                    TimerRuntime.shared.showQueuedPanel()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                projectManager.refreshTimerCandidates()
                projectManager.objectWillChange.send()
                TimerRuntime.shared.synchronize()
            }
        }
    }
}
