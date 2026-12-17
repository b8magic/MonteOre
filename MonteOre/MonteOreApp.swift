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
    var giorno: String { didSet { if giorno != oldValue { timerStartedAt = nil } } }
    var orari: String { didSet { if orari != oldValue { timerStartedAt = nil } } }
    var note: String = ""
    // I secondi distinguono due partenze nello stesso minuto. Il registro resta in HH:mm.
    var timerStartedAt: Date?
    var reported: ReportStamp?

    enum CodingKeys: String, CodingKey { case id, giorno, orari, note, timerStartedAt, reported }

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

// MARK: - Intervalli del registro

struct WorkInterval: Identifiable, Equatable {
    let projectID: UUID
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
        projectName = project.name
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

// La pressione prolungata conserva l'azione mostrata: una conferma tardiva
// non deve mai riavviare un cronometro già fermato dalla Live Activity.
struct DelayedPunch: Identifiable {
    let project: Project
    let day: Date
    let timer: WorkInterval?
    let closed: [TimeSegment]
    var id: UUID { project.id }
    var action: String { timer == nil ? "Avvia" : "Ferma" }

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

    init(projects: [Project], onlyDay: Date? = nil) {
        for project in projects {
            for (index, row) in project.noteRows.enumerated() where !row.isEmpty {
                switch NoteDay.parse(row.giorno) {
                case .failure(let reason):
                    if onlyDay != nil { continue }
                    issues.append(Issue(projectID: project.id, rowID: row.id, projectName: project.name,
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
    }

    func report(for date: Date, now: Date) -> DayReport {
        DayReport(intervals[NoteDay.calendar.startOfDay(for: date)] ?? [], now: now)
    }

    func totals(on day: Date) -> [UUID?: Int] {
        days[day] ?? [:]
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

    func includes(_ id: UUID?) -> Bool {
        self == .all || self == .label(id)
    }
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
                for (id, value) in index.totals(on: day) where filter.includes(id) && value > 0 {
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
        self.name = project.name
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
        case lockScreenTimers, reportProjectIDs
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
        preferences.lockScreenTimers = try c.decodeIfPresent(Bool.self, forKey: .lockScreenTimers)
        preferences.reportProjectIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .reportProjectIDs)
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
        for label in labels {
            if [label.weeklyGoalMinutes, label.monthlyGoalMinutes].compactMap({ $0 }).contains(where: { $0 <= 0 }) {
                throw StoreError("Obiettivo non valido per «\(label.title)».")
            }
        }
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
                        guard project.name == item.name, project.labelID == item.labelID,
                              item.selectable, item.reported != reported,
                              let i = indices[item.id.rowID], project.noteRows[i] == item.row else { throw stale }
                        project.noteRows[i].reported = reported ? ReportStamp(day: item.day, segments: item.row.segments) : nil
                    }
                }
            }
        }
    }

    func saveRows(_ rows: [NoteRow], for original: Project) -> Bool {
        commit { data in
            try data.update(original.id) { item in
                guard item.noteRows == original.noteRows else {
                    throw StoreError("La nota è cambiata durante la modifica. Per non sovrascrivere i nuovi dati, riapri la nota e controlla le righe.")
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

    func refreshTimerCandidates() {
        timerCandidates = WorkInterval.open(in: projects + backupProjects)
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
        if timer == nil, !today.isEmpty || rows.last?.orari.hasSuffix("-") == true {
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
        if let timer = request.timer {
            return stopTimer(timer.id, now: time)
        }
        return tapTimer(now: time)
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
            try data.update(projectID) { $0.record(gap) }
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
                if data.preferences.reportProjectIDs?.contains(current.id) == true {
                    data.preferences.reportProjectIDs?.insert(archive.id)
                }
            }
            if let i = current.noteRows.lastIndex(where: { $0.date == today }) {
                if current.noteRows[i].orari.hasSuffix("-") {
                    current.noteRows[i].orari += time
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
    var focusRowID: UUID? = nil
    var startEditing = false
    @State private var didPresentEditor = false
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
                                    .background {
                                        if row.id == focusRowID {
                                            RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.55))
                                        }
                                    }
                                    .id(row.id)
                                }
                            }
                            .padding(.horizontal, 8)
                        }
                        .onChange(of: project.noteRows.last?.id, initial: true) { _, last in
                            if let focusRowID, project.noteRows.contains(where: { $0.id == focusRowID }) {
                                readProxy.scrollTo(focusRowID, anchor: .center)
                            } else if let last { readProxy.scrollTo(last, anchor: .bottom) }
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
                        • Hai dimenticato di pigiare? Tieni premuto «Pigia il tempo», scegli 5, 15 o 30 minuti fa oppure un orario preciso di oggi. Controlla se stai avviando o fermando e conferma con il pulsante giallo. Con un tocco breve registri subito l'ora attuale.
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

                    Group {
                        Text("Il tempo sul sentiero")
                            .font(.headline)
                        Text("""
                        • Il cronometro numerato tra Gestione Progetti e il pulsante giallo elenca tutte le attività aperte, anche nascoste o archiviate. Tocca una voce per leggere o modificare la nota. «Ferma» chiude solo quell'intervallo. Dopo 24 ore devi confermare la durata oppure correggere la nota.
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
                note = IntervalNote(item: item)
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
            .accessibilityHint("Apre la nota alla riga del cronometro")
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
                    Text(project.name).font(.headline)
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
            term.isEmpty || project.name.localizedCaseInsensitiveContains(term)
                || (project.labelID.flatMap { labels[$0]?.title } ?? "Senza etichetta").localizedCaseInsensitiveContains(term)
        }
        let names = Dictionary(grouping: list, by: \.name)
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
                               duplicate: (names[project.name]?.count ?? 0) > 1)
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
                            Text("Assegna a \(selected.name)").font(.headline).multilineTextAlignment(.center)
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
                summary("Tempo coperto", report.covered)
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
                Text(TimeSegment.display(segment.start)).fontWeight(.semibold)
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
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "line.3.horizontal.decrease")
                Text(filterName).lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 40)
        }
        .accessibilityLabel("Filtra etichetta")
        .accessibilityValue(filterName)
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
                        return term.isEmpty || project.name.localizedCaseInsensitiveContains(term)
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
                                            Text(project.name)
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
                        Text(item.row.orari).font(.subheadline.monospacedDigit())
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
    @State private var showReport = false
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
                LazyVStack(spacing: 14) {
                    ForEach(manager.labels) { label in
                        HStack(spacing: 10) {
                            LabelDot(label: label)
                            Text(label.title)
                            Spacer()
                            Text(minutesString(totals[label.id] ?? 0)).monospacedDigit()
                        }
                    }
                    Divider()
                    HStack {
                        Text("Senza etichetta").foregroundColor(.secondary)
                        Spacer()
                        Text(minutesString(totals[nil] ?? 0)).monospacedDigit()
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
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
    @ObservedObject private var runtime = TimerRuntime.shared
    @Environment(\.dismiss) private var dismiss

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
                setting("Pulsante giallo scorre attraverso le etichette collassate con '>'",
                        accessibility: "Includi etichette collassate", enabled: prefs.cycleIncludesCollapsedLabels) {
                    projectManager.setPreference(\.cycleIncludesCollapsedLabels, !prefs.cycleIncludesCollapsedLabels)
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

// MARK: - Orario di oggi

private struct DelayedPunchSheet: View {
    @ObservedObject var manager: ProjectManager
    let request: DelayedPunch
    @Environment(\.dismiss) private var dismiss
    // Solo «Adesso» segue l'orologio. I tasti rapidi fissano l'istante
    // mostrato, anche se la conferma arriva dopo il cambio del minuto.
    @State private var picked: Date?
    private let offsets = [0, 5, 15, 30]

    private func selectedOffset(at now: Date) -> Int? {
        guard let picked else { return 0 }
        return offsets.first { minutes in
            minutes > 0 && NoteDay.calendar.isDate(picked, equalTo: now.addingTimeInterval(-Double(minutes * 60)),
                                                    toGranularity: .minute)
        }
    }

    private func choice(_ minutes: Int, now: Date) -> some View {
        let time = now.addingTimeInterval(-Double(minutes * 60))
        let title = minutes == 0 ? "Adesso" : "\(minutes) min fa"
        let selected = selectedOffset(at: now) == minutes
        let enabled = request.problem(at: time, now: now) == nil
        return Button {
            picked = minutes == 0 ? nil : time
        } label: {
            VStack(spacing: 4) {
                Text(title).font(.subheadline)
                Text(NoteDay.string(time, format: "HH:mm")).font(.title3.bold().monospacedDigit())
            }
            .frame(maxWidth: .infinity, minHeight: 65)
            .foregroundStyle(selected ? .white : Color.primary)
            .background(selected ? .black : Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 15).strokeBorder(.yellow, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .disabled(!enabled).opacity(enabled ? 1 : 0.4)
    }

    private func picker(at now: Date) -> some View {
        let start = request.timer?.startedAt ?? request.day
        let bounds = start...max(start, now)
        let binding = Binding(get: { min(max(start, picked ?? now), bounds.upperBound) }, set: { value in
            let minute = NoteDay.calendar.dateInterval(of: .minute, for: value)?.start ?? value
            picked = max(start, minute)
        })
        return DatePicker("Scegli orario", selection: binding, in: bounds, displayedComponents: .hourAndMinute)
            .datePickerStyle(.compact)
            .environment(\.locale, Locale(identifier: "it_IT"))
            .environment(\.calendar, NoteDay.calendar)
            .padding(.horizontal, 15).padding(.vertical, 11)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                if selectedOffset(at: now) == nil {
                    RoundedRectangle(cornerRadius: 15).strokeBorder(.yellow, lineWidth: 2)
                }
            }
    }

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { _ in
                let now = Date()
                let time = picked ?? now
                let warning = manager.delayedProblem(request, at: time, now: now)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 12) {
                            Image(systemName: request.timer == nil ? "play.fill" : "stop.fill")
                                .font(.headline).foregroundStyle(.yellow)
                                .frame(width: 44, height: 44).background(.black, in: Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(request.project.name).font(.title3.bold()).lineLimit(2)
                                if let timer = request.timer {
                                    Text("Oggi · In corso dalle \(TimeSegment.clock(timer.segment.start))")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                } else {
                                    Text("Oggi · Nuovo intervallo").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(offsets, id: \.self) { choice($0, now: now) }
                        }
                        picker(at: now)
                        if let warning {
                            Text(warning).font(.footnote).foregroundStyle(.red)
                        } else {
                            let duration = request.duration(at: time, now: now)
                            Text(request.timer == nil ? "Tempo recuperato: \(minutesString(duration))"
                                : "Durata da registrare: \(minutesString(duration))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(18)
                }
                .safeAreaInset(edge: .bottom) {
                    Button {
                        let stamp = Date()
                        if manager.applyDelayed(request, at: picked ?? stamp, now: stamp) { dismiss() }
                    } label: {
                        Text("\(request.action) alle \(NoteDay.string(time, format: "HH:mm"))")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                            .foregroundStyle(.black).background(.yellow, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .disabled(warning != nil).opacity(warning == nil ? 1 : 0.5)
                    .padding(.horizontal, 18).padding(.bottom, 12)
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Pigia il tempo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
            }
            .storageErrors(manager)
        }
        .presentationDetents([.height(500), .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - ContentView

struct ContentView: View {
    @ObservedObject var projectManager: ProjectManager
    @State private var delayed: DelayedPunch?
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
                Button(action: { if delayed == nil { projectManager.tapTimer() } }) {
                    Text("Pigia il tempo")
                        .font(size < 100 ? .headline : .title2)
                        .multilineTextAlignment(.center)
                        .foregroundColor(.white)
                        .frame(width: size, height: size)
                        .background(.black, in: Circle())
                }
                .contentShape(Circle())
                .highPriorityGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                    choosePunchTime()
                })
                .accessibilityAction(named: "Scegli orario", choosePunchTime)
                .accessibilityHint("Tieni premuto per scegliere un orario di oggi.")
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

    private func choosePunchTime() {
        isHomeSearchFocused = false
        delayed = projectManager.delayedPunch()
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
            VStack(spacing: 0) {
                ForEach([-1, 1], id: \.self) { direction in
                    Button(action: { projectManager.step(direction, in: list) }) {
                        Image(systemName: direction < 0 ? "chevron.up" : "chevron.down")
                            .font(.title2)
                            .frame(width: side, height: side / 2)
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
        .padding(.horizontal, margin)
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
                    lowerRow(size: size, list: list, width: geo.size.width)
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
        .sheet(item: $delayed) { request in
            DelayedPunchSheet(manager: projectManager, request: request)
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
        .onChange(of: query) { reconcileSearch(in: list) }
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
