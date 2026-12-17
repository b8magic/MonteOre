import XCTest
@testable import Monte_Ore

final class MonteOreTests: XCTestCase {
    private let files = FileManager.default
    private let suite = "MonteOreTests." + UUID().uuidString
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private lazy var root = files.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
    private var directory: URL { root.appendingPathComponent("MonteOre-v2") }
    private var indexURL: URL { directory.appendingPathComponent("indice.json") }

    override func setUpWithError() throws {
        try files.createDirectory(at: root, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try files.removeItem(at: root)
    }

    private func open() -> ProjectManager {
        ProjectManager(documents: root, defaults: defaults)
    }

    private func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        NoteDay.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func row(_ date: String, _ interval: String = "09:00-10:00") -> NoteRow {
        NoteRow(giorno: date, orari: interval)
    }

    private func write<T: Encodable>(_ value: T, _ name: String) throws {
        try JSONEncoder().encode(value).write(to: root.appendingPathComponent(name))
    }

    private func blockCommit() throws {
        let previous = directory.appendingPathComponent("precedente.json")
        if files.fileExists(atPath: previous.path) { try files.removeItem(at: previous) }
        try files.createDirectory(at: previous, withIntermediateDirectories: false)
        try Data([1]).write(to: previous.appendingPathComponent("occupied"))
    }

    func testMigrationWithLabelsOrderAndLegacyPreferences() throws {
        let label = ProjectLabel(title: "Etichetta", color: "#123456")
        let p = Project(name: "Nuovo", labelID: label.id)
        let a = Project(name: "Marzo 2026 copia 2", noteRows: [row("24/03/26")])
        let b = Project(name: "Demo Maggio 25", labelID: label.id)
        try write([p], "projects.json")
        try write([label], "labels.json")
        try write([b.id.uuidString, a.id.uuidString], "backupOrder.json")
        try write(a, "a.json")
        try write(b, "b.json")
        defaults.set(b.id.uuidString, forKey: "lastProjectId")
        defaults.set([label.id.uuidString], forKey: "collapsedBackupLabelIDs")
        defaults.set(false, forKey: "cycleIncludesCollapsedLabels")
        defaults.set(["2025"], forKey: "selectedBackupYears")
        let pm = open()
        XCTAssertNil(pm.loadError)
        XCTAssertEqual(pm.currentID, b.id)
        XCTAssertEqual(pm.projects, [p])
        XCTAssertEqual(pm.labels, [label])
        XCTAssertEqual(pm.backupProjects.map(\.id), [b.id, a.id])
        XCTAssertEqual(pm.availableBackupYears(), [2025, 2026])
        XCTAssertEqual(pm.displayedBackupProjects().map(\.id), [b.id])
        XCTAssertTrue(pm.navigationProjects(backup: true).isEmpty)
        XCTAssertTrue(pm.deleteProject(project: a))
        XCTAssertEqual(open().backupProjects.map(\.id), [b.id])
        XCTAssertTrue(files.fileExists(atPath: root.appendingPathComponent("a.json").path))
    }

    func testUnreadableLegacyFileStopsMigrationAndWrites() throws {
        let url = root.appendingPathComponent("projects.json")
        let corrupt = Data("[{\"name\":\"incompleto\"}]".utf8)
        try corrupt.write(to: url)
        let pm = open()
        XCTAssertNotNil(pm.loadError)
        XCTAssertFalse(pm.addProject(name: "Altro"))
        XCTAssertFalse(pm.importLibrary(ProjectLibrary()))
        XCTAssertThrowsError(try pm.getExportURL(directory: root))
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
        XCTAssertFalse(files.fileExists(atPath: indexURL.path))
    }

    func testCorruptedIndexHasExplicitRecovery() throws {
        let pm = open()
        XCTAssertTrue(pm.addProject(name: "Primo"))
        XCTAssertTrue(pm.addProject(name: "Secondo"))
        let broken = Data("{".utf8)
        try broken.write(to: indexURL)
        let repair = open()
        XCTAssertNotNil(repair.loadError)
        XCTAssertEqual(try Data(contentsOf: indexURL), broken)
        repair.recover()
        XCTAssertNil(repair.loadError)
        XCTAssertEqual(open().projects.map(\.name), ["Primo"])
    }

    func testDuplicateNamesSlashesAndMonthlyRollover() throws {
        let p = Project(name: "Foto/Video", noteRows: [row("02/03/26")])
        let q = Project(name: p.name, noteRows: [row("Lunedì 02/03/26", "10:00-13:00")])
        try write([p, q], "projects.json")
        let pm = open()
        for item in [p, q] {
            pm.select(item)
            XCTAssertTrue(pm.tapTimer(now: day(2027, 3, 1, 10)))
        }
        let loaded = open()
        XCTAssertEqual(loaded.backupProjects.map(\.name), ["Foto/Video Marzo 26", "Foto/Video Marzo 26"])
        XCTAssertEqual(Set(loaded.backupProjects.map(\.id)).count, 2)
        XCTAssertEqual(loaded.backupProjects.map(\.totalProjectMinutes).reduce(0, +), 240)
        XCTAssertEqual(loaded.projects.map { $0.noteRows.count }, [1, 1])
        XCTAssertTrue(loaded.update(loaded.backupProjects[0]) { $0.name = "projects" })
        XCTAssertEqual(open().availableBackupYears(), [2026])
        XCTAssertEqual(open().projects.count, 2)
    }

    func testMultipleMonthsAndInvalidDates() throws {
        try write([Project(name: "Foto", noteRows: [row("31/2/26"), row("2/2/26"), row("03/03/2026"), row("4/4")])], "projects.json")
        let pm = open()
        XCTAssertTrue(pm.tapTimer(now: day(2026, 4, 1, 10)))
        XCTAssertEqual(pm.backupProjects.map(\.name), ["Foto Febbraio 26", "Foto Marzo 26"])
        XCTAssertEqual(pm.projects[0].noteRows.map(\.giorno).prefix(2), ["31/2/26", "4/4"])
        XCTAssertTrue(pm.tapTimer(now: day(2026, 4, 1, 11)))
        XCTAssertEqual(pm.currentProject?.noteRows.last?.orari, "10:00-11:00")
        XCTAssertEqual(open().library, pm.library)
    }

    func testFailedRolloverPreservesEveryRow() throws {
        let original = Project(name: "Lavoro", noteRows: [row("15/03/26")])
        try write([original], "projects.json")
        let pm = open()
        try blockCommit()
        XCTAssertFalse(pm.tapTimer(now: day(2026, 4, 1)))
        XCTAssertNotNil(pm.operationError)
        XCTAssertEqual(pm.projects, [original])
        XCTAssertTrue(pm.backupProjects.isEmpty)
        XCTAssertEqual(open().library, pm.library)
    }

    func testMoveFailureAndSuccessAreAtomic() throws {
        let r = row("15/03/26")
        let a = Project(name: "A", noteRows: [r])
        let b = Project(name: "B Marzo 26", noteRows: [row("27/3/2026")])
        try write([a], "projects.json")
        try write(b, "b.json")
        let pm = open()
        XCTAssertTrue(pm.moveRow(r, from: a, to: b))
        XCTAssertEqual(open().backupProjects.first?.noteRows.first, r)
        XCTAssertTrue(open().projects[0].noteRows.isEmpty)
        XCTAssertFalse(pm.moveRow(r, from: a, to: b))
        let before = pm.library
        try blockCommit()
        XCTAssertFalse(pm.moveRow(r, from: before.backupProjects[0], to: a))
        XCTAssertEqual(pm.library, before)
        XCTAssertEqual(open().library, before)
    }

    func testDeleteSelectedArchiveCannotCreatePhantomTime() throws {
        let b = Project(name: "Archivio Maggio 25")
        try write(b, "b.json")
        let pm = open()
        pm.select(b)
        XCTAssertTrue(pm.deleteProject(project: b))
        pm.select(b)
        XCTAssertNil(pm.currentID)
        XCTAssertFalse(pm.tapTimer())
        XCTAssertNil(open().currentProject)
    }

    func testDatesCountWarningsSortingAndUnchangedTimePolicy() {
        let label = UUID()
        let a = Project(name: "A", noteRows: [row("31/02/26"), row("27/3"), row(""),
            row("27/03/202"), row("29/2/24"), row("Giovedì 27/03/26"), row("28/3/2026")], labelID: label)
        let b = Project(name: "B", noteRows: [row("27/3/26", "09:00-10:75"), row("28/3/26", "23:00-25:29")])
        let count = HoursIndex(projects: [a, b])
        XCTAssertEqual(count.issues.map(\.reason), [.invalid, .missingYear, .empty, .invalid])
        XCTAssertEqual(count.issues.map(\.rowNumber), [1, 2, 3, 4])
        XCTAssertTrue(count.totals(from: day(2026, 3, 3), to: day(2026, 3, 3)).isEmpty)
        XCTAssertEqual(count.totals(from: day(2026, 3, 27, 21), to: day(2026, 3, 27))[nil], 135)
        let totals = count.totals(from: day(2026, 3, 28), to: day(2026, 3, 27))
        XCTAssertEqual(totals[nil], 284)
        XCTAssertEqual(totals[label], 120)
        XCTAssertEqual(NoteDay.sorted(a.noteRows.reversed()).suffix(3).map(\.giorno),
                       ["29/2/24", "Giovedì 27/03/26", "28/3/2026"])
    }

    func testYellowButtonRespectsYearsLocksAndFallback() throws {
        let label = ProjectLabel(title: "Impegno", color: "#234567")
        let a = Project(name: "Task Marzo 25", labelID: label.id)
        let b = Project(name: "Task Marzo 2026 copia 2", labelID: label.id)
        let c = Project(name: "Altro Giugno 26")
        try write([label], "labels.json")
        try write(a, "a.json")
        try write(b, "b.json")
        try write(c, "c.json")
        let pm = open()
        pm.setPreference(\.selectedBackupYears, [2026])
        pm.toggleLock(label, backup: true)
        XCTAssertEqual(pm.currentID, b.id)
        XCTAssertEqual(pm.navigationProjects(backup: true).map(\.id), [b.id])
        pm.toggleLock(label, backup: true)
        pm.setPreference(\.collapsedBackupLabelIDs, [label.id])
        pm.setPreference(\.cycleIncludesCollapsedLabels, false)
        pm.step(1, in: pm.navigationProjects(backup: true))
        XCTAssertEqual(pm.currentID, c.id)
        pm.select(b)
        pm.step(-1, in: pm.navigationProjects(backup: true))
        XCTAssertEqual(pm.currentID, c.id)
        pm.step(1, in: pm.navigationProjects(backup: true, query: "Task"))
        XCTAssertEqual(pm.currentID, c.id)
        XCTAssertEqual(pm.grouped(backup: true, includeHidden: true, query: "task").count, 2)
    }

    func testReorderOnlyVisibleSlotsAndStableOnReopen() throws {
        let pm = open()
        var data = ProjectLibrary()
        data.backupProjects = ["A 25", "B 26", "C 25", "D 26"].map { Project(name: $0) }
        data.preferences.selectedBackupYears = [2026]
        XCTAssertTrue(pm.importLibrary(data))
        pm.moveProjects(pm.displayedBackupProjects(), backup: true, indices: [1], offset: 0)
        XCTAssertEqual(open().backupProjects.map(\.name), ["A 25", "D 26", "C 25", "B 26"])
    }

    func testLabelCreationKeepsAllVisible() throws {
        let pm = open()
        XCTAssertTrue(pm.addLabel(title: "Uno", color: "#123456"))
        let first = try XCTUnwrap(pm.labels.first)
        pm.addProject(name: "Primo", labelID: first.id)
        pm.addLabel(title: "Due", color: "#123456")
        XCTAssertEqual(pm.grouped(backup: false).map(\.name), ["Primo"])
        XCTAssertTrue(pm.preferences.hiddenBackupLabelIDs.isEmpty)
        pm.setPreference(\.collapsedCurrentLabelIDs, [first.id])
        XCTAssertTrue(pm.deleteLabel(label: first))
        XCTAssertNil(open().projects[0].labelID)
        XCTAssertTrue(open().preferences.collapsedCurrentLabelIDs.isEmpty)
    }

    func testJSONRoundTripImportUndoAndCSV() throws {
        let label = ProjectLabel(title: "Nascosta", color: "#123456")
        let a = Project(name: "Foto, Video", noteRows: [NoteRow(giorno: "27/3/26", orari: "10:00-12:00", note: "A, B\n\"C\"")])
        let b = Project(name: "Storico Marzo 26", labelID: label.id)
        try write([label], "labels.json")
        try write([a], "projects.json")
        try write(b, "b.json")
        let pm = open()
        pm.setPreference(\.collapsedBackupLabelIDs, [label.id])
        pm.setPreference(\.collapsedCurrentLabelIDs, [label.id])
        pm.setPreference(\.pastMonthsVisible, false)
        pm.setPreference(\.cycleIncludesCollapsedLabels, false)
        let previous = pm.library
        let url = try pm.getExportURL(directory: root)
        let decoded = try ProjectLibrary.importFile(url)
        XCTAssertEqual(decoded, previous)
        let csv = try String(contentsOf: pm.getCSVExportURL(directory: root), encoding: .utf8)
        XCTAssertTrue(csv.contains(b.name))
        XCTAssertTrue(csv.contains("\"Foto, Video\""))
        XCTAssertTrue(csv.contains("\"A, B\n\"\"C\"\"\""))
        let one = try String(contentsOf: pm.getCSVExportURL(labelFilter: label.id, directory: root), encoding: .utf8)
        XCTAssertTrue(one.contains(b.name))
        XCTAssertFalse(one.contains("Foto"))
        let legacy = try JSONDecoder().decode(ProjectLibrary.self, from: Data(#"{"projects":[],"labels":[],"backupProjects":[]}"#.utf8))
        XCTAssertTrue(pm.importLibrary(legacy))
        XCTAssertEqual(open().library, legacy)
        XCTAssertTrue(pm.importLibrary(try pm.readImportCopy()))
        XCTAssertEqual(open().library, previous)
        XCTAssertThrowsError(try pm.getExportURL(directory: url))
    }

    func testBadImportLeavesSourceIntact() throws {
        let pm = open()
        pm.addProject(name: "Valido")
        let original = pm.library
        var invalid = original
        invalid.projects.append(original.projects[0])
        XCTAssertFalse(pm.importLibrary(invalid))
        try blockCommit()
        XCTAssertFalse(pm.importLibrary(ProjectLibrary()))
        XCTAssertEqual(open().library, original)
        XCTAssertEqual(pm.library, original)
    }

    func testFailedSecondImportKeepsLastSuccessfulUndoCopy() throws {
        let pm = open()
        pm.addProject(name: "Origine")
        let original = pm.library
        var first = ProjectLibrary()
        first.projects = [Project(name: "Primo import")]
        XCTAssertTrue(pm.importLibrary(first))
        pm.addProject(name: "Aggiunto dopo")
        let committed = pm.library
        try blockCommit()
        XCTAssertFalse(pm.importLibrary(ProjectLibrary()))
        let reopened = open()
        XCTAssertEqual(reopened.library, committed)
        XCTAssertEqual(try reopened.readImportCopy(), original)
    }

    func testUnchangedArchivesKeepSameFiles() throws {
        let pm = open()
        var data = ProjectLibrary()
        data.backupProjects = (1...40).map { Project(name: "Lavoro \($0) Marzo 26") }
        data.projects = [Project(name: "Corrente")]
        XCTAssertTrue(pm.importLibrary(data))
        func index() throws -> LibraryStore.Index {
            try JSONDecoder().decode(LibraryStore.Index.self, from: Data(contentsOf: indexURL))
        }
        let before = try index()
        XCTAssertTrue(pm.tapTimer())
        let after = try index()
        XCTAssertEqual(before.archived, after.archived)
        XCTAssertNotEqual(before.current, after.current)
        pm.setPreference(\.cycleIncludesCollapsedLabels, false)
        let latest = try index()
        XCTAssertEqual(after.current, latest.current)
        XCTAssertEqual(after.archived, latest.archived)
        XCTAssertEqual(open().library, pm.library)
    }

    func testLockSurvivesOnlyWhileGroupIsNavigable() throws {
        let label = ProjectLabel(title: "Compiti", color: "#222222")
        let a = Project(name: "A 26", labelID: label.id)
        let b = Project(name: "B 25")
        let pm = open()
        var data = ProjectLibrary()
        data.backupProjects = [a, b]
        data.labels = [label]
        data.projects = [Project(name: "Attivo", labelID: label.id)]
        XCTAssertTrue(pm.importLibrary(data))
        pm.toggleLock(label, backup: false)
        pm.toggleLock(label, backup: true)
        pm.setPreference(\.selectedBackupYears, [2025])
        XCTAssertNil(pm.lock(backup: true))
        XCTAssertEqual(pm.lock(backup: false), label.id)
        XCTAssertEqual(pm.navigationProjects(backup: true).map(\.id), [b.id])
        pm.setPreference(\.collapsedCurrentLabelIDs, [label.id])
        XCTAssertEqual(pm.lock(backup: false), label.id)
        pm.setPreference(\.cycleIncludesCollapsedLabels, false)
        XCTAssertNil(open().lock(backup: false))
    }

    func testLegacyFormatsAndYearInference() {
        let d = day(2026, 3, 27)
        for raw in ["27/03/26", "Giovedì 27/03/2026", "27 / 3 / 26", " 27/3/2026 "] {
            XCTAssertEqual(NoteDay.parse(raw), .success(d), raw)
        }
        for raw in ["31/04/26", "00/12/26", "29/02/2025", "27/3/260", "27/3/20266", "27/3/26 15/04/26"] {
            XCTAssertEqual(NoteDay.parse(raw), .failure(.invalid), raw)
        }
        XCTAssertEqual(Project.legacyYear("Marzo 2026 copia 2"), 2026)
        XCTAssertEqual(Project.legacyYear("Commessa 2024 Giugno 26"), 2026)
        XCTAssertNil(Project.legacyYear("Edizione 2"))
    }

    func testSecondManagerCannotOverwriteNewerChanges() {
        let first = open()
        let second = open()
        XCTAssertTrue(first.addProject(name: "Primo"))
        XCTAssertFalse(second.addProject(name: "Secondo"))
        XCTAssertEqual(open().library, first.library)
    }

    func testSearchUsesSameFieldsAndKeepsScopesSeparate() {
        let pm = open()
        var data = ProjectLibrary()
        let a = Project(name: "Studio", noteRows: [NoteRow(giorno: "27/03/26", orari: "10:00-11:00", note: "Consegna")])
        let b = Project(name: "Studio Marzo 25", noteRows: [row("27/03/25")])
        data.projects = [a]
        data.backupProjects = [b]
        XCTAssertTrue(pm.importLibrary(data))
        for query in ["STUDIO", "27/03", "consegnA"] {
            XCTAssertEqual(pm.navigationProjects(backup: false, query: query).map(\.id), [a.id])
        }
        XCTAssertEqual(pm.navigationProjects(backup: true, query: "27/03").map(\.id), [b.id])
        pm.setPreference(\.pastMonthsVisible, false)
        XCTAssertTrue(pm.navigationProjects(backup: true, query: "27/03").isEmpty)
        XCTAssertEqual(pm.grouped(backup: true, includeHidden: true, query: "27/03").map(\.id), [b.id])
    }

    func testHidingLastLabelPersistsWithoutAffectingHoursOrGlobalSearch() throws {
        let label = ProjectLabel(title: "Unica", color: "#123456")
        let a = Project(name: "Nuovo", noteRows: [row("04/11/26")], labelID: label.id)
        let b = Project(name: "Storico Novembre 26", noteRows: [row("04/11/26")], labelID: label.id)
        var data = ProjectLibrary()
        data.labels = [label]
        data.projects = [a]
        data.backupProjects = [b]
        let pm = open()
        XCTAssertTrue(pm.importLibrary(data))
        pm.setPreference(\.hiddenCurrentLabelIDs, [label.id])
        XCTAssertTrue(pm.navigationProjects(backup: false).isEmpty)
        XCTAssertEqual(pm.navigationProjects(backup: true).map(\.id), [b.id])
        pm.setPreference(\.hiddenBackupLabelIDs, [label.id])
        let reopened = open()
        XCTAssertEqual(try ProjectLibrary.importFile(reopened.getExportURL(directory: root)), pm.library)
        XCTAssertTrue(reopened.navigationProjects(backup: true).isEmpty)
        XCTAssertEqual(reopened.grouped(backup: true, includeHidden: true, query: "Storico").map(\.id), [b.id])
        let hours = HoursIndex(projects: reopened.projects + reopened.backupProjects)
        XCTAssertEqual(hours.totals(from: day(2026, 11, 4), to: day(2026, 11, 4))[label.id], 120)
        XCTAssertTrue(reopened.addLabel(title: "Nuova", color: "#000000"))
        XCTAssertEqual(open().preferences.hiddenCurrentLabelIDs, [label.id])
    }

    func testLegacyJSONAndDefaultsKeepVisibleSubsetAndYears() throws {
        let a = ProjectLabel(title: "Mostrata", color: "#000000")
        let b = ProjectLabel(title: "Nascosta", color: "#000000")
        let older = Project(name: "Task Gennaio 25", labelID: a.id)
        let other = Project(name: "Task Gennaio 2026", labelID: b.id)
        try write([a, b], "labels.json")
        try write(older, "a.json")
        try write(other, "b.json")
        defaults.set([a.id.uuidString], forKey: "visibleBackupLabelIDs")
        defaults.set(["25"], forKey: "selectedBackupYears")
        let pm = open()
        XCTAssertEqual(pm.preferences.selectedBackupYears, [2025])
        XCTAssertEqual(pm.preferences.hiddenBackupLabelIDs, [b.id])
        XCTAssertTrue(pm.preferences.hiddenCurrentLabelIDs.isEmpty)
        let encoded = try JSONEncoder().encode(pm.library)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        json.removeValue(forKey: "hiddenCurrentLabelIDs")
        json.removeValue(forKey: "hiddenBackupLabelIDs")
        json["visibleCurrentLabelIDs"] = []
        let legacy = try JSONDecoder().decode(ProjectLibrary.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(legacy, pm.library)
    }

    func testUnknownYearBecomesFilterableAfterRepairAndBackupIsReadable() throws {
        let a = Project(name: "Archivio copia 12", noteRows: [row("27/3")])
        let b = Project(name: "Storico")
        try write(a, "a.json")
        try write(b, "b.json")
        let pm = open()
        XCTAssertEqual(pm.availableBackupYears(), [])
        XCTAssertTrue(pm.update(a) { $0.noteRows[0].giorno = "27/03/2026" })
        XCTAssertTrue(pm.update(b) { $0.name = "Cliente Aprile 25" })
        XCTAssertEqual(pm.availableBackupYears(), [2025, 2026])
        XCTAssertEqual(try ProjectLibrary.importFile(pm.getExportURL(directory: root)), open().library)
        XCTAssertEqual(Project.legacyYear("Marzo 0"), 2000)
        XCTAssertEqual(Project.legacyYear("Marzo 2000"), 2000)
        XCTAssertNil(Project.legacyYear("Progetto 00"))
    }

    func testInvalidEditsCannotMakeNextLaunchFail() throws {
        let pm = open()
        XCTAssertFalse(pm.addProject(name: "Orfano", labelID: UUID()))
        XCTAssertTrue(pm.addProject(name: "Progetto"))
        let a = try XCTUnwrap(pm.currentProject)
        let r = row("04/03/26")
        XCTAssertFalse(pm.update(a) { $0.noteRows = [r, r] })
        XCTAssertFalse(pm.update(a) { $0.labelID = UUID() })
        XCTAssertEqual(open().projects, [a])
    }

    func testTimerUsesTodaysRowEvenBeforeFutureRows() throws {
        let p = Project(name: "Lavoro", noteRows: [row("15/4/26"), row("16/04/26")])
        try write([p], "projects.json")
        let pm = open()
        let now = day(2026, 4, 15, 11)
        XCTAssertTrue(pm.tapTimer(now: now))
        XCTAssertTrue(pm.isProjectRunning(try XCTUnwrap(pm.currentProject), now: now))
        XCTAssertTrue(pm.tapTimer(now: day(2026, 4, 15, 12)))
        XCTAssertFalse(pm.isProjectRunning(try XCTUnwrap(pm.currentProject), now: now))
        XCTAssertEqual(pm.projects[0].noteRows.map(\.orari), ["09:00-10:00 11:00-12:00", "09:00-10:00"])
        XCTAssertEqual(open().projects, pm.projects)
    }

    func testVeryLargeManualTimesCannotOverflowTotals() {
        let invalid = row("1/1/26", "00:00-\(Int.max):00")
        XCTAssertEqual(invalid.totalMinutes, 0)
        let large = row("1/1/26", "00:00-00:\(Int.max) 09:00-10:75")
        XCTAssertEqual(large.totalMinutes, Int.max)
        let item = Project(name: "A", noteRows: [large, row("02/01/26")])
        XCTAssertEqual(item.totalProjectMinutes, Int.max)
        let hours = HoursIndex(projects: [item])
        XCTAssertEqual(hours.totals(from: day(2026, 1, 1), to: day(2026, 1, 2))[nil], Int.max)
    }

    func testMissingProjectCanRecoverFromPreImportSnapshot() throws {
        let pm = open()
        XCTAssertTrue(pm.addProject(name: "Origine"))
        let initial = pm.library
        var imported = ProjectLibrary()
        imported.projects = [Project(name: "Importato")]
        XCTAssertTrue(pm.importLibrary(imported))
        pm.setPreference(\.cycleIncludesCollapsedLabels, false)
        let current = try JSONDecoder().decode(LibraryStore.Index.self, from: Data(contentsOf: indexURL))
        let entry = try XCTUnwrap(current.current.first)
        let path = directory.appendingPathComponent("\(entry.id)-\(entry.version).json")
        try Data([0]).write(to: path)
        let repair = open()
        XCTAssertNotNil(repair.loadError)
        XCTAssertTrue(repair.hasImportCopy)
        repair.recover()
        XCTAssertNotNil(repair.loadError)
        repair.recover(using: try repair.readImportCopy())
        XCTAssertNil(repair.loadError)
        XCTAssertEqual(open().library, initial)
        XCTAssertTrue(repair.addProject(name: "Ancora"))
        XCTAssertEqual(try Data(contentsOf: path), Data([0]))
        XCTAssertEqual(try open().readImportCopy(), initial)
    }

    func testMissingIndexNeverReimportsObsoleteLegacyData() throws {
        let original = Project(name: "Inizio")
        try write([original], "projects.json")
        let pm = open()
        XCTAssertTrue(pm.update(original) { $0.name = "Dopo" })
        XCTAssertTrue(pm.addProject(name: "Altro"))
        try files.removeItem(at: indexURL)
        let repair = open()
        XCTAssertNotNil(repair.loadError)
        XCTAssertFalse(repair.addProject(name: "Terzo"))
        repair.recover()
        XCTAssertNil(repair.loadError)
        XCTAssertEqual(open().projects.map(\.name), ["Dopo"])
    }

    func testBlankNamesCannotHideProjectsOrLabels() throws {
        let pm = open()
        XCTAssertFalse(pm.addLabel(title: " ", color: "#123456"))
        XCTAssertFalse(pm.addProject(name: "\n"))
        XCTAssertTrue(pm.addProject(name: " A / B "))
        XCTAssertTrue(pm.addLabel(title: " Una ", color: "#123456"))
        XCTAssertFalse(pm.update(try XCTUnwrap(pm.currentProject)) { $0.name = "" })
        XCTAssertFalse(pm.updateLabel(try XCTUnwrap(pm.labels.first)) { $0.title = "\t" })
        XCTAssertEqual(open().projects.map(\.name), ["A / B"])
        XCTAssertEqual(open().labels.map(\.title), ["Una"])
    }

    func testMovingDraftOrPreviouslyMovedRowCannotDuplicateIt() throws {
        let a = Project(name: "Origine")
        let b = Project(name: "Destinazione")
        let c = Project(name: "Altro")
        try write([a, b, c], "projects.json")
        let pm = open()
        let draft = row("04/11/26")
        XCTAssertFalse(pm.moveRow(draft, from: a, to: b))
        XCTAssertTrue(pm.moveRow(draft, from: a, to: b, isDraft: true))
        XCTAssertFalse(pm.moveRow(draft, from: a, to: c))
        XCTAssertFalse(pm.moveRow(draft, from: a, to: c, isDraft: true))
        XCTAssertEqual(open().projects.flatMap(\.noteRows), [draft])
        XCTAssertTrue(pm.moveRow(draft, from: pm.projects[1], to: c))
        XCTAssertEqual(open().projects.last?.noteRows, [draft])
    }

    func testInvalidArchivesAndBadImportDoNotBecomeEmptyData() throws {
        let active = Project(name: "Origine")
        try write([active], "projects.json")
        let file = root.appendingPathComponent("Progetto Marzo 26.json")
        let bad = Data("{".utf8)
        try bad.write(to: file)
        let pm = open()
        XCTAssertNotNil(pm.loadError)
        XCTAssertThrowsError(try ProjectLibrary.importFile(file))
        XCTAssertFalse(pm.addProject(name: "Sovrascrivi"))
        XCTAssertEqual(try Data(contentsOf: file), bad)
        let archive = Project(name: "Progetto Marzo 26")
        try write(archive, file.lastPathComponent)
        pm.reload()
        XCTAssertNil(pm.loadError)
        XCTAssertEqual(pm.projects, [active])
        XCTAssertEqual(pm.backupProjects.map(\.id), [archive.id])
    }

    func testMidnightStillRequiresManualCorrection() throws {
        let p = Project(name: "Giornata", noteRows: [row("04/03/26", "23:00-")])
        try write([p], "projects.json")
        let pm = open()
        XCTAssertTrue(pm.tapTimer(now: day(2026, 3, 5, 1)))
        XCTAssertEqual(pm.projects[0].noteRows.map(\.orari), ["23:00-", "01:00-"])
        XCTAssertEqual(row("04/03/26", "23:00-01:29").totalMinutes, 0)
        XCTAssertEqual(row("04/03/26", "23:00-25:29").totalMinutes, 149)
        XCTAssertEqual(row("04/03/26", "09:00-10:75").totalMinutes, 135)
    }

    func testStaleEditorCannotOverwriteAnotherWindow() throws {
        let r = row("04/03/26")
        let a = Project(name: "Origine", noteRows: [r])
        let b = Project(name: "Altro")
        try write([a, b], "projects.json")
        let pm = open()
        pm.select(b)
        var changed = r
        changed.note = "Correzione"
        XCTAssertTrue(pm.saveRows([changed], for: a))
        XCTAssertEqual(pm.currentID, b.id)
        XCTAssertFalse(pm.saveRows([r], for: a))
        XCTAssertFalse(pm.moveRow(r, from: a, to: b))
        XCTAssertEqual(open().projects[0].noteRows, [changed])
        XCTAssertEqual(open().projects[1], b)
    }

    func testSavingManuallyEditedRowsSortsAndKeepsIncompleteDates() throws {
        let pm = open()
        XCTAssertTrue(pm.addProject(name: "Modifica"))
        let baseline = try XCTUnwrap(pm.currentProject)
        let entered = [row("04/03/26"), row(""), row("25/2/2026"), row("  ", "   "), row("4/3")]
        XCTAssertTrue(pm.saveRows(entered, for: baseline))
        XCTAssertEqual(open().projects[0].noteRows.map(\.giorno), ["", "4/3", "25/2/2026", "04/03/26"])
        XCTAssertEqual(HoursIndex(projects: pm.projects).issues.map(\.reason), [.empty, .missingYear])
    }

    func testDayReportUsesSeparateClosedAndOpenFrontiers() throws {
        let a = Project(name: "Alfa", noteRows: [row("17/12/26", "08:30-09:45  13:30-")])
        let b = Project(name: "Beta", noteRows: [row("17/12/26", "10:00-12:30")])
        let c = Project(name: "Gamma", noteRows: [row("17/12/26", "11:30-12:00"), row("17/12", "11:00-")])
        let index = HoursIndex(projects: [b, c, a])
        let now = day(2026, 12, 17, 15)
        let report = index.report(for: now, now: now)
        XCTAssertEqual(report.entries.map(\.interval.projectName), ["Alfa", "Beta", "Gamma", "Alfa"])
        XCTAssertEqual(report.entries.map(\.gapBefore), [0, 15, 0, 60])
        XCTAssertEqual(report.entries.map(\.overlaps), [false, true, true, false])
        XCTAssertEqual(report.registered, 255)
        XCTAssertEqual(report.covered, 225)
        XCTAssertEqual(report.provisional, 90)
        XCTAssertEqual(report.registered, index.totals(from: now, to: now)[nil])
        XCTAssertEqual(index.issues.map(\.reason), [.missingYear])
        XCTAssertEqual(index.pending(in: GoalPeriod.week.dates(containing: now), now: now)[nil], 90)
        XCTAssertTrue(index.report(for: day(2026, 12, 18), now: now).entries.isEmpty)
    }

    func testChainedNestedAdjacentAndLiveIntervals() {
        let p = Project(name: "Turni", noteRows: [
            row("1/1/26", "08:00-10:00 09:00-09:30 09:45-11:00 11:00-12:00 12:00- 13:00-14:00")
        ])
        let now = day(2026, 1, 1, 14)
        let report = HoursIndex(projects: [p]).report(for: now, now: now)
        XCTAssertEqual(report.entries.map(\.overlaps), [true, true, true, false, true, true])
        XCTAssertTrue(report.entries.allSatisfy { $0.gapBefore == 0 })
        XCTAssertEqual(report.covered, 300)
        XCTAssertEqual(report.registered, 345)
        XCTAssertEqual(report.provisional, 120)
    }

    func testOpenSegmentsAcrossFiltersAndArchiveAreClosedIndividually() throws {
        let pm = open()
        let label = ProjectLabel(title: "Nascosta", color: "#222222")
        var data = ProjectLibrary()
        data.labels = [label]
        data.projects = [Project(name: "Alfa", noteRows: [row("17/12/26", "09:00-  10:00-10:75 11:00-")])]
        data.backupProjects = [Project(name: "Beta Novembre 26",
                                      noteRows: [row("1/11/26", "14:00-")], labelID: label.id)]
        data.preferences.pastMonthsVisible = false
        data.preferences.hiddenBackupLabelIDs = [label.id]
        data.preferences.collapsedBackupLabelIDs = [label.id]
        data.preferences.cycleIncludesCollapsedLabels = false
        XCTAssertTrue(pm.importLibrary(data))
        let home = pm.currentID
        let now = day(2026, 12, 17, 12)
        let timers = pm.activeTimers(now: now)
        XCTAssertEqual(timers.map(\.segment.start), [660, 540, 840])
        XCTAssertEqual(timers.map(\.segment.position), [2, 0, 0])
        XCTAssertTrue(pm.stopTimer(timers[1].id, now: now))
        XCTAssertFalse(pm.stopTimer(timers[1].id, now: now))
        XCTAssertEqual(pm.projects[0].noteRows[0].orari, "09:00-12:00  10:00-10:75 11:00-")
        XCTAssertTrue(pm.stopTimer(timers[0].id, now: now))
        XCTAssertEqual(pm.projects[0].totalProjectMinutes, 180 + 75 + 60)
        XCTAssertFalse(pm.stopTimer(timers[2].id, now: now))
        XCTAssertTrue(pm.stopTimer(timers[2].id, now: now, confirmLong: true))
        XCTAssertEqual(pm.backupProjects[0].noteRows[0].orari, "14:00-1116:00")
        XCTAssertEqual(pm.currentID, home)
        XCTAssertEqual(open().library, pm.library)
        XCTAssertTrue(open().activeTimers(now: now).isEmpty)
    }

    func testMidnightStopAfterMonthChangeNeverCreatesNewProjectTime() throws {
        let initial = day(2026, 12, 31, 23)
        let midnight = day(2027, 1, 1)
        let end = midnight.addingTimeInterval(89 * 60)
        let pm = open()
        XCTAssertTrue(pm.addProject(name: "Ultimo"))
        XCTAssertTrue(pm.tapTimer(now: initial))
        let original = try XCTUnwrap(pm.activeTimers(now: initial).first)
        XCTAssertTrue(original.isOvernight(at: end))
        XCTAssertTrue(pm.tapTimer(now: midnight))
        XCTAssertEqual(pm.projects[0].noteRows.map(\.orari), ["00:00-"])
        XCTAssertFalse(pm.stopTimer(original.id, now: end))
        let archived = try XCTUnwrap(pm.activeTimers(now: end).last)
        XCTAssertTrue(pm.stopTimer(archived.id, now: end))
        XCTAssertEqual(pm.backupProjects[0].noteRows.first?.orari, "23:00-25:29")
        let index = HoursIndex(projects: pm.projects + pm.backupProjects)
        XCTAssertEqual(index.report(for: initial, now: end).registered, 149)
        XCTAssertEqual(index.report(for: midnight, now: end).registered, 0)
        XCTAssertEqual(index.report(for: midnight, now: end).provisional, 89)
        XCTAssertEqual(TimeSegment.display(1529), "01:29 (+1)")
        XCTAssertEqual(pm.activeTimers(now: end).map(\.projectID), pm.projects.map(\.id))
    }

    func testConfirmOnlyWhenLongNoSilentStop() throws {
        let pm = open()
        XCTAssertTrue(pm.addProject(name: "Lunga"))
        let now = day(2026, 12, 12, 12)
        XCTAssertTrue(pm.tapTimer(now: now))
        let item = try XCTUnwrap(pm.activeTimers(now: now).first)
        XCTAssertFalse(item.needsConfirmation(at: now.addingTimeInterval(86399)))
        let end = now.addingTimeInterval(86400)
        XCTAssertTrue(item.needsConfirmation(at: end))
        XCTAssertFalse(pm.stopTimer(item.id, now: end))
        XCTAssertEqual(open().activeTimers(now: end).count, 1)
        XCTAssertTrue(pm.stopTimer(item.id, now: end, confirmLong: true))
        XCTAssertEqual(open().currentProject?.noteRows.first?.orari, "12:00-36:00")
    }

    func testRejectedAndStaleStopsKeepOtherTimers() throws {
        let pm = open()
        XCTAssertTrue(pm.addProject(name: "Test"))
        let now = day(2026, 3, 5, 9)
        XCTAssertTrue(pm.tapTimer(now: now))
        let before = try XCTUnwrap(pm.currentProject)
        let token = try XCTUnwrap(pm.activeTimers(now: now).first?.id)
        var changed = before.noteRows
        changed[0].orari = "08:30-"
        XCTAssertTrue(pm.saveRows(changed, for: before))
        XCTAssertFalse(pm.stopTimer(token, now: now))
        let other = try XCTUnwrap(pm.activeTimers(now: now).first)
        let baseline = pm.library
        try blockCommit()
        XCTAssertFalse(pm.stopTimer(other.id, now: now))
        XCTAssertNotNil(pm.operationError)
        XCTAssertEqual(pm.library, baseline)
        XCTAssertEqual(open().activeTimers(now: now), [other])
    }

    func testLiveActivityMostRecentSameMinuteAndRelaunch() throws {
        let now = day(2026, 3, 22, 10)
        let pm = open()
        for i in 1...3 {
            XCTAssertTrue(pm.addProject(name: "Timer \(i)"))
            XCTAssertTrue(pm.tapTimer(now: now.addingTimeInterval(Double(i))))
        }
        let end = now.addingTimeInterval(125)
        let reopened = open()
        let snapshot = try XCTUnwrap(TimerRuntime.state(for: reopened.activeTimers(now: end)))
        XCTAssertEqual(snapshot.projectName, "Timer 3")
        XCTAssertEqual(snapshot.startedAt, now.addingTimeInterval(3))
        XCTAssertEqual(snapshot.otherCount, 2)
        XCTAssertTrue(reopened.stopTimer(snapshot.intervalID, now: end))
        XCTAssertFalse(reopened.stopTimer(snapshot.intervalID, now: end))
        let next = try XCTUnwrap(TimerRuntime.state(for: reopened.activeTimers(now: end)))
        XCTAssertEqual(next.projectName, "Timer 2")
        XCTAssertEqual(next.otherCount, 1)
        XCTAssertNil(TimerRuntime.state(for: []))
        XCTAssertFalse(pm.stopTimer(next.intervalID, now: end))
        XCTAssertEqual(open().library, reopened.library)
    }

    func testLiveActivityTracksLabelChangesWithoutExposingNotesOrLabelNames() throws {
        let now = day(2026, 3, 22, 10)
        let pm = open()
        XCTAssertTrue(pm.addLabel(title: "Privata", color: "#123"))
        let label = try XCTUnwrap(pm.labels.first)
        XCTAssertTrue(pm.addProject(name: "Escursione", labelID: label.id))
        var first = row("22/03/26", "08:40-")
        first.note = "Promemoria riservato"
        XCTAssertTrue(pm.saveRows([first], for: try XCTUnwrap(pm.currentProject)))
        func snapshot() throws -> MonteOreAttributes.ContentState {
            try XCTUnwrap(TimerRuntime.state(for: pm.activeTimers(now: now), labels: pm.labels))
        }
        let old = try snapshot()
        XCTAssertEqual(old.labelRGB, 0x112233)
        XCTAssertTrue(pm.updateLabel(label) { $0.color = "#00D6AB" })
        let updated = try snapshot()
        XCTAssertEqual(updated.labelRGB, 0x00D6AB)
        XCTAssertEqual(old.intervalID, updated.intervalID)
        XCTAssertNotEqual(old, updated)
        let data = try JSONEncoder().encode(updated)
        XCTAssertLessThan(data.count, 4096)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(label.title))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(first.note))
        XCTAssertTrue(pm.addProject(name: "Altro"))
        XCTAssertTrue(pm.tapTimer(now: now))
        XCTAssertNil(try snapshot().labelRGB)
        XCTAssertTrue(pm.stopTimer(try snapshot().intervalID, now: now))
        XCTAssertEqual(try snapshot(), updated)
    }

    func testLiveActivityDecodesPreviousPayloadAndLegacyColors() throws {
        XCTAssertEqual(ProjectLabel(title: "Bianco", color: "#FFFFFFFF").liveRGB, 0xFFFFFF)
        XCTAssertEqual(ProjectLabel(title: "Nero", color: "000000").liveRGB, 0)
        XCTAssertNil(ProjectLabel(title: "Incompleto", color: "#fg0").liveRGB)
        let previous = Data(#"{"intervalID":"abc","projectName":"Test","startedAt":1,"confirmAfter":86401,"otherCount":0}"#.utf8)
        let decoded = try JSONDecoder().decode(MonteOreAttributes.ContentState.self, from: previous)
        XCTAssertEqual(decoded.intervalID, "abc")
        XCTAssertNil(decoded.labelRGB)
    }

    func testFutureOrMalformedOpenIntervalsAreNotActive() {
        let p = Project(name: "Dati", noteRows: [
            row("31/02/26", "08:00-"), row("27/3", "08:00-"), row("1/1/27", "08:00-"),
            row("17/12/26", "10:75- 25:00- 09:19-x 09:00-10:75 14:31- 15:10-")
        ])
        let now = day(2026, 12, 17, 15)
        let live = WorkInterval.open(in: [p]).filter { $0.isActive(at: now) }
        XCTAssertEqual(live.map(\.segment.start), [871])
        XCTAssertEqual(p.totalProjectMinutes, 135)
        let report = HoursIndex(projects: [p]).report(for: now, now: now)
        XCTAssertEqual(report.entries.count, 2)
        XCTAssertEqual(report.registered, 135)
        XCTAssertEqual(report.provisional, 29)
    }

    func testGoalsAcrossWeekMonthAndYearBoundaries() throws {
        let now = day(2027, 1, 1, 12)
        let week = GoalPeriod.week.dates(containing: now)
        let month = GoalPeriod.month.dates(containing: now)
        XCTAssertEqual(week, day(2026, 12, 28)...day(2027, 1, 3))
        XCTAssertEqual(month, day(2027, 1, 1)...day(2027, 1, 31))
        let leap = GoalPeriod.month.dates(containing: day(2024, 2, 8))
        XCTAssertEqual(leap.upperBound, day(2024, 2, 29))
        let label = ProjectLabel(title: "Obiettivo", color: "#cc0000")
        let current = Project(name: "Nuovo", noteRows: [
            row("1/1/27", "08:00-10:00 11:00-"), row("03/01/2027"),
            row("4/1/27"), row("31/1/27"), row("1/2/27")], labelID: label.id)
        let past = Project(name: "Storico", noteRows: [row("27/12/26"), row("28/12/26"),
            row("31/12/26", "23:00-25:29")], labelID: label.id)
        let index = HoursIndex(projects: [current, past])
        XCTAssertEqual(index.totals(from: week.lowerBound, to: week.upperBound)[label.id], 389)
        XCTAssertEqual(index.totals(from: month.lowerBound, to: month.upperBound)[label.id], 300)
        XCTAssertEqual(index.pending(in: week, now: now)[label.id], 60)
        XCTAssertEqual(index.pending(in: month, now: now)[label.id], 60)
        XCTAssertEqual(GoalProgress(confirmed: 840, goal: 600).percent, "140%")
        XCTAssertEqual(GoalProgress(confirmed: 840, goal: 600).difference, "Obiettivo superato di 4h 0m")
        XCTAssertEqual(GoalProgress(confirmed: 600, goal: 600).difference, "Obiettivo raggiunto")
        XCTAssertEqual(GoalProgress(confirmed: 590, goal: 600).difference, "Mancano 0h 10m")
    }

    func testSaveBothGoalsPersistenceJSONRecoveryAndRemoval() throws {
        let pm = open()
        XCTAssertTrue(pm.addLabel(title: "Lavoro", color: "#123456"))
        let label = try XCTUnwrap(pm.labels.first)
        XCTAssertTrue(pm.setGoals(label, week: 120, month: 625))
        XCTAssertFalse(pm.setGoals(label, week: 240, month: 20))
        pm.setPreference(\.lockScreenTimers, false)
        XCTAssertEqual(open().library, pm.library)
        let file = try pm.getExportURL(directory: root)
        let fromJSON = try ProjectLibrary.importFile(file)
        XCTAssertEqual(fromJSON, pm.library)
        XCTAssertFalse(fromJSON.preferences.showsLiveTimers)
        XCTAssertEqual(GoalPeriod.week.goal(pm.labels[0]), 120)
        XCTAssertEqual(GoalPeriod.month.goal(pm.labels[0]), 625)
        XCTAssertFalse(pm.setGoals(pm.labels[0], week: -1, month: 1))
        XCTAssertTrue(pm.setGoals(pm.labels[0], week: nil, month: nil))
        XCTAssertNil(open().labels.first?.weeklyGoalMinutes)
        XCTAssertNil(open().labels.first?.monthlyGoalMinutes)
        XCTAssertTrue(pm.importLibrary(fromJSON))
        XCTAssertEqual(open().labels.first?.weeklyGoalMinutes, 120)
        XCTAssertNil(try pm.readImportCopy().labels.first?.monthlyGoalMinutes)
    }

    func testGoalsInputValidation() throws {
        var input = GoalInput()
        XCTAssertNil(try input.value())
        input.minutes = "15"
        XCTAssertEqual(try input.value(), 15)
        input.hours = "1"
        XCTAssertEqual(try input.value(), 75)
        input.minutes = "60"
        XCTAssertThrowsError(try input.value())
        input.hours = String(Int.max)
        input.minutes = "0"
        XCTAssertThrowsError(try input.value())
        input.hours = "0"
        XCTAssertThrowsError(try input.value())
        XCTAssertEqual(try GoalInput(123).value(), 123)
    }

    func testBefore470StorageAndOldExportsHaveDefaults() throws {
        let pm = open()
        XCTAssertTrue(pm.addLabel(title: "Prima", color: "#123456"))
        let label = try XCTUnwrap(pm.labels.first)
        XCTAssertTrue(pm.addProject(name: "Prima", labelID: label.id))
        let index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [String: Any])
        let prefs = try XCTUnwrap(index["preferences"] as? [String: Any])
        XCTAssertNil(prefs["lockScreenTimers"])
        let labels = try XCTUnwrap(index["labels"] as? [[String: Any]])
        XCTAssertNil(labels.first?["weeklyGoalMinutes"])
        XCTAssertNil(labels.first?["monthlyGoalMinutes"])
        let reopened = open()
        XCTAssertTrue(reopened.preferences.showsLiveTimers)
        let oldData = try JSONSerialization.data(withJSONObject: ["labels": labels,"projects": [],"backupProjects": []])
        let oldExport = try JSONDecoder().decode(ProjectLibrary.self, from: oldData)
        XCTAssertTrue(oldExport.preferences.showsLiveTimers)
        XCTAssertNil(oldExport.labels.first?.weeklyGoalMinutes)
        XCTAssertNil(oldExport.labels.first?.monthlyGoalMinutes)
    }

    func testMovingAnOpenTimerInvalidatesOldActionAndKeepsTitle() throws {
        let now = day(2026, 7, 1, 11)
        let pm = open()
        XCTAssertTrue(pm.addProject(name: "Uno"))
        XCTAssertTrue(pm.tapTimer(now: now))
        let item = try XCTUnwrap(pm.activeTimers(now: now).first)
        XCTAssertTrue(pm.addProject(name: "Due"))
        let from = pm.projects[0], to = pm.projects[1]
        XCTAssertTrue(pm.moveRow(from.noteRows[0], from: from, to: to))
        XCTAssertFalse(pm.stopTimer(item.id, now: now))
        let moved = try XCTUnwrap(pm.activeTimers(now: now).first)
        XCTAssertEqual(moved.projectName, "Due")
        XCTAssertEqual(moved.rowID, item.rowID)
        XCTAssertTrue(pm.deleteProject(project: to))
        XCTAssertFalse(pm.stopTimer(moved.id, now: now))
        XCTAssertTrue(pm.activeTimers(now: now).isEmpty)
    }

    func testExtremeDurationDoesNotOverflowReport() {
        let now = day(2026, 1, 1, 12)
        let p = Project(name: "Tempi", noteRows: [row("1/1/26","00:00-00:\(Int.max) 09:00-10:75")])
        let report = HoursIndex(projects: [p]).report(for: now, now: now)
        XCTAssertEqual(report.registered, Int.max)
        XCTAssertEqual(report.covered, Int.max)
        XCTAssertFalse(GoalProgress(confirmed: Int.max, goal: 60).percent.isEmpty)
    }

    func testFirstMinuteAlreadyShowsOverlappingTimersButNoCreditedTime() throws {
        let now = day(2026, 12, 17, 8).addingTimeInterval(30)
        let label = ProjectLabel(title: "Turni", color: "#003344")
        let p = Project(name: "Due", noteRows: [row("17/12/26", "07:00-08:00 08:00- 08:00-")], labelID: label.id)
        let index = HoursIndex(projects: [p])
        let report = index.report(for: now, now: now)
        XCTAssertTrue(report.hasOpenIntervals)
        XCTAssertEqual(report.entries.map(\.overlaps), [false, true, true])
        XCTAssertEqual(report.registered, 60)
        XCTAssertEqual(report.covered, 60)
        XCTAssertEqual(report.provisional, 0)
        XCTAssertEqual(index.pending(in: GoalPeriod.week.dates(containing: now), now: now)[label.id], 0)
        XCTAssertEqual(Set(report.entries.map(\.id)).count, 3)
        XCTAssertEqual(index.report(for: now, now: now.addingTimeInterval(60)).provisional, 2)
    }

    func testCoverageAndOverlapsAgainstMinuteGrid() {
        // Confronto indipendente della scansione cronologica con un conteggio minuto per minuto.
        let now = day(2026, 6, 1, 21)
        for sample in 0..<12 {
            var occupancy = Array(repeating: 0, count: 1800)
            var ranges = [Range<Int>]()
            var tokens = [String]()
            for i in 0..<35 {
                let start = (i * 193 + sample * 97) % 1440
                let end = start + (sample * 83 + i * 41) % 221 + 1
                ranges.append(start..<end)
                for minute in start..<end { occupancy[minute] += 1 }
                tokens.append(TimeSegment.clock(start) + "-" + TimeSegment.clock(end))
            }
            let p = Project(name: "Serie", noteRows: [row("1/6/26", tokens.joined(separator: " "))])
            let report = HoursIndex(projects: [p]).report(for: now, now: now)
            XCTAssertEqual(report.covered, occupancy.filter { $0 > 0 }.count)
            XCTAssertEqual(report.registered, occupancy.reduce(0, +))
            XCTAssertEqual(report.entries.count, ranges.count)
            var previousEnd = 0
            for (i, entry) in report.entries.enumerated() {
                let range = ranges[entry.interval.segment.position]
                XCTAssertEqual(entry.overlaps, range.contains { occupancy[$0] > 1 })
                XCTAssertEqual(entry.gapBefore, i == 0 ? 0 : max(0, range.lowerBound - previousEnd))
                previousEnd = max(previousEnd, range.upperBound)
            }
        }
    }

    func testTimerActionDuringNoteEditCannotResurrectClosedInterval() throws {
        let start = day(2026, 6, 1, 11).addingTimeInterval(32.125)
        let pm = open()
        XCTAssertTrue(pm.addProject(name: "Contemporaneo"))
        XCTAssertTrue(pm.tapTimer(now: start))
        let original = try XCTUnwrap(pm.currentProject)
        let originalID = try XCTUnwrap(pm.activeTimers(now: start).first?.id)
        var draft = original.noteRows
        draft[0].note = "Da ricontrollare"
        let reopened = open()
        XCTAssertEqual(reopened.activeTimers(now: start).first?.id, originalID)
        XCTAssertTrue(pm.stopTimer(originalID, now: start.addingTimeInterval(5)))
        XCTAssertFalse(pm.saveRows(draft, for: original))
        XCTAssertTrue(open().activeTimers(now: start.addingTimeInterval(6)).isEmpty)
        XCTAssertTrue(pm.tapTimer(now: start.addingTimeInterval(7)))
        let now = start.addingTimeInterval(10)
        let newID = try XCTUnwrap(pm.activeTimers(now: now).first?.id)
        XCTAssertNotEqual(newID, originalID)
        XCTAssertFalse(pm.stopTimer(originalID, now: now))
        XCTAssertEqual(open().activeTimers(now: now).map(\.id), [newID])
    }

    func testLongTimerLinkIdentifiesOnlyTheDisplayedInterval() throws {
        let start = day(2026, 11, 1, 11).addingTimeInterval(47.75)
        let pm = open()
        XCTAssertTrue(pm.addProject(name: String(repeating: "È", count: 4000)))
        XCTAssertTrue(pm.tapTimer(now: start))
        let item = try XCTUnwrap(pm.activeTimers(now: start).first)
        let state = try XCTUnwrap(TimerRuntime.state(for: [item]))
        XCTAssertEqual(state.confirmAfter, start.addingTimeInterval(86400))
        XCTAssertFalse(item.needsConfirmation(at: state.confirmAfter.addingTimeInterval(-1)))
        XCTAssertTrue(item.needsConfirmation(at: state.confirmAfter))
        let route = try XCTUnwrap(URLComponents(url: state.confirmationURL, resolvingAgainstBaseURL: false))
        XCTAssertEqual(route.scheme, "monteore")
        XCTAssertEqual(route.host, "cronometri")
        XCTAssertEqual(route.queryItems, [URLQueryItem(name: "conferma", value: item.id)])
        XCTAssertLessThan(try JSONEncoder().encode(state).count, 4096)
        XCTAssertFalse(pm.stopTimer(state.intervalID, now: state.confirmAfter))
        XCTAssertTrue(pm.stopTimer(state.intervalID, now: state.confirmAfter, confirmLong: true))
        XCTAssertFalse(pm.stopTimer(state.intervalID, now: state.confirmAfter, confirmLong: true))
        XCTAssertEqual(open().projects[0].totalProjectMinutes, 1440)
    }

    func testWhitespaceAndManualOpenTimerInMiddleOfRow() throws {
        let p = Project(name: "Manuale", noteRows: [row("01/02/26", "  09:00-10:75\t11:00-\n  14:00-15:00  ")])
        try write([p], "projects.json")
        let pm = open()
        let now = day(2026, 2, 1, 12)
        let item = try XCTUnwrap(pm.activeTimers(now: now).first)
        XCTAssertTrue(pm.stopTimer(item.id, now: now))
        XCTAssertEqual(pm.projects[0].noteRows[0].orari, "  09:00-10:75\t11:00-12:00\n  14:00-15:00  ")
        XCTAssertEqual(pm.projects[0].totalProjectMinutes, 255)
        XCTAssertTrue(open().activeTimers(now: now).isEmpty)
    }

    func testDelayedStartAndStopSurviveReopenAndCannotBeReplayed() throws {
        let pm = open()
        XCTAssertTrue(pm.addProject(name: "Studio"))
        let now = day(2026, 8, 3, 10).addingTimeInterval(32)
        let request = try XCTUnwrap(pm.delayedPunch(now: now))
        XCTAssertNil(request.timer)
        let start = now.addingTimeInterval(-15 * 60)
        XCTAssertTrue(pm.applyDelayed(request, at: start, now: now))
        XCTAssertFalse(pm.applyDelayed(request, at: start, now: now))
        XCTAssertEqual(pm.projects[0].noteRows.map(\.orari), ["09:45-"])
        let reopened = open()
        let stop = try XCTUnwrap(reopened.delayedPunch(now: now))
        XCTAssertEqual(stop.timer?.startedAt, start)
        let end = now.addingTimeInterval(-5 * 60)
        XCTAssertTrue(reopened.applyDelayed(stop, at: end, now: now))
        XCTAssertFalse(reopened.applyDelayed(stop, at: end, now: now))
        let after = open()
        XCTAssertTrue(after.activeTimers(now: now).isEmpty)
        XCTAssertEqual(after.projects[0].noteRows.map(\.orari), ["09:45-09:55"])
        XCTAssertEqual(after.currentProject?.totalProjectMinutes, 10)
    }

    func testDelayedPunchNeverCrossesMidnightOrWritesFutureTime() throws {
        let pm = open()
        XCTAssertTrue(pm.addProject(name: "Notte"))
        let midnight = day(2026, 4, 1)
        let now = midnight.addingTimeInterval(150)
        let start = try XCTUnwrap(pm.delayedPunch(now: now))
        XCTAssertFalse(pm.applyDelayed(start, at: now.addingTimeInterval(-300), now: now))
        XCTAssertFalse(pm.applyDelayed(start, at: now.addingTimeInterval(60), now: now))
        XCTAssertFalse(pm.applyDelayed(start, at: now, now: day(2026, 4, 2)))
        XCTAssertTrue(pm.projects[0].noteRows.isEmpty)
        XCTAssertTrue(pm.applyDelayed(start, at: midnight, now: now))
        let stop = try XCTUnwrap(pm.delayedPunch(now: now))
        XCTAssertFalse(pm.applyDelayed(stop, at: midnight.addingTimeInterval(-1), now: now))
        XCTAssertFalse(pm.applyDelayed(stop, at: now.addingTimeInterval(1), now: now))
        XCTAssertTrue(pm.applyDelayed(stop, at: now, now: now))
        XCTAssertEqual(pm.projects[0].noteRows.map(\.orari), ["00:00-00:02"])
    }

    func testDelayedManualTimeChecksOverlapInSameProjectOnly() throws {
        let pm = open()
        let now = day(2026, 12, 17, 15)
        var data = ProjectLibrary()
        let a = Project(name: "A", noteRows: [row("17/12/26", "09:00-10:75 12:00-13:07")])
        data.projects = [a, Project(name: "B", noteRows: [row("17/12/26", "12:00-14:00 14:29-")])]
        XCTAssertTrue(pm.importLibrary(data))
        let request = try XCTUnwrap(pm.delayedPunch(now: now))
        XCTAssertFalse(pm.applyDelayed(request, at: day(2026, 12, 17, 10), now: now))
        XCTAssertEqual(pm.projects[0], a)
        let exact = day(2026, 12, 17, 13).addingTimeInterval(7 * 60)
        XCTAssertTrue(pm.applyDelayed(request, at: exact, now: now))
        XCTAssertEqual(pm.activeTimers(now: now).count, 2)
        XCTAssertEqual(pm.projects[0].noteRows.first?.orari, "09:00-10:75 12:00-13:07 13:07-")
        let stop = try XCTUnwrap(pm.delayedPunch(now: now))
        XCTAssertFalse(pm.applyDelayed(stop, at: exact.addingTimeInterval(-1), now: now))
        XCTAssertTrue(pm.applyDelayed(stop, at: exact.addingTimeInterval(22 * 60), now: now))
        XCTAssertEqual(pm.projects[0].totalProjectMinutes, 135 + 67 + 22)
        XCTAssertEqual(pm.activeTimers(now: now).map(\.projectID), [data.projects[1].id])
    }

    func testDelayedStopCannotChangeAnotherTimerOrUndoALiveStop() throws {
        let pm = open()
        let now = day(2026, 7, 3, 17)
        var data = ProjectLibrary()
        data.projects = [Project(name: "A", noteRows: [
            row("03/07/26", "14:00-   15:00- 16:00-16:05"), row("03/07/26", "08:05-")
        ]), Project(name: "B")]
        XCTAssertTrue(pm.importLibrary(data))
        let stop = try XCTUnwrap(pm.delayedPunch(now: now))
        let id = try XCTUnwrap(stop.timer?.id)
        XCTAssertEqual(stop.timer?.segment.start, 15 * 60)
        pm.select(pm.projects[1])
        XCTAssertFalse(pm.applyDelayed(stop, at: now, now: now))
        pm.select(pm.projects[0])
        XCTAssertTrue(pm.stopTimer(id, now: now))
        XCTAssertFalse(pm.applyDelayed(stop, at: now, now: now))
        XCTAssertEqual(pm.projects[0].noteRows[0].orari, "14:00-   15:00-17:00 16:00-16:05")
        XCTAssertEqual(pm.activeTimers(now: now).map(\.segment.start), [840, 485])
    }

    func testDelayedStartKeepsYesterdayOpenAndArchivesCompletedMonths() throws {
        let pm = open()
        let now = day(2027, 1, 1, 8)
        XCTAssertTrue(pm.addProject(name: "Notte"))
        XCTAssertTrue(pm.tapTimer(now: day(2026, 12, 31, 23)))
        let start = try XCTUnwrap(pm.delayedPunch(now: now))
        XCTAssertNil(start.timer)
        XCTAssertTrue(pm.applyDelayed(start, at: now.addingTimeInterval(-1800), now: now))
        XCTAssertEqual(pm.backupProjects[0].noteRows[0].orari, "23:00-")
        XCTAssertEqual(pm.projects[0].noteRows[0].orari, "07:30-")
        XCTAssertEqual(pm.activeTimers(now: now).count, 2)
        pm.select(pm.backupProjects.first)
        XCTAssertNil(pm.delayedPunch(now: now))
        XCTAssertEqual(open().library, pm.library)
    }

    func testDelayedPunchRefusesMalformedOrFutureStartAndFailedWrite() throws {
        let pm = open()
        let now = day(2026, 6, 1, 14)
        XCTAssertTrue(pm.addProject(name: "Test"))
        for token in ["12:75-", "15:30-"] {
            XCTAssertTrue(pm.update(pm.projects[0]) { $0.noteRows = [row("1/6/26", token)] })
            XCTAssertNil(pm.delayedPunch(now: now))
            XCTAssertEqual(pm.projects.first?.noteRows.first?.orari, token)
        }
        XCTAssertTrue(pm.update(pm.projects[0]) { $0.noteRows = [row("1/6/26", "12:00-")] })
        let stop = try XCTUnwrap(pm.delayedPunch(now: now))
        try blockCommit()
        XCTAssertFalse(pm.applyDelayed(stop, at: now.addingTimeInterval(-300), now: now))
        XCTAssertEqual(pm.activeTimers(now: now).first?.id, stop.timer?.id)
        XCTAssertEqual(open().library, pm.library)
    }

    private func gaps(_ pm: ProjectManager, at now: Date) -> [DayGap] {
        HoursIndex(projects: pm.projects + pm.backupProjects)
            .report(for: now, now: now).entries.compactMap(\.gap)
    }

    func testGapRespectsOverlapsAndExistingDayWithNonstandardFormatting() throws {
        let pm = open()
        var data = ProjectLibrary()
        let now = day(2026, 6, 10, 17)
        let work = NoteRow(giorno: "Lun 10/6/2026", orari: "08:00-10:75   12:00-13:00", note: "Consegna")
        data.projects = [Project(name: "Pianta", noteRows: [work]),
                         Project(name: "Preventivo", noteRows: [row("10/6/26", "11:00-11:30")])]
        XCTAssertTrue(pm.importLibrary(data))
        let home = pm.currentID
        let gap = try XCTUnwrap(gaps(pm, at: now).first)
        XCTAssertEqual(gap, DayGap(day: day(2026, 6, 10), start: 690, end: 720))
        let before = pm.timeRevision
        XCTAssertTrue(pm.fillGap(gap, in: data.projects[0].id, now: now))
        XCTAssertNotEqual(pm.timeRevision, before)
        XCTAssertEqual(pm.currentID, home)
        XCTAssertEqual(pm.projects[0].noteRows.count, 1)
        let actual = pm.projects[0].noteRows[0]
        XCTAssertEqual(actual.id, work.id)
        XCTAssertEqual(actual.giorno, work.giorno)
        XCTAssertEqual(actual.note, work.note)
        XCTAssertEqual(actual.orari, "08:00-10:75   11:30-12:00 12:00-13:00")
        let report = HoursIndex(projects: pm.projects).report(for: now, now: now)
        XCTAssertEqual(report.covered, 300)
        XCTAssertEqual(report.registered, 315)
        XCTAssertTrue(gaps(pm, at: now).isEmpty)
        XCTAssertFalse(pm.fillGap(gap, in: pm.projects[1].id, now: now))
        XCTAssertEqual(open().library, pm.library)
    }

    func testGapReturnsToSameSelectionAndCanUseHiddenArchiveWithYearFilter() throws {
        let pm = open()
        let now = day(2026, 12, 17, 15)
        var data = ProjectLibrary()
        let hidden = ProjectLabel(title: "Nascosta", color: "#222222", weeklyGoalMinutes: 60)
        data.labels = [hidden]
        data.projects = [Project(name: "Sala", noteRows: [row("17/12/26", "08:15-09:00 09:30-10:00"),
                                                         row("17/12", "09:00-09:30")])]
        data.backupProjects = [
            Project(name: "Sala", noteRows: [row("16/12/26"), row("18/12/26")], labelID: hidden.id, archiveYear: 2026),
            Project(name: "Sala Dicembre 25", archiveYear: 2025)
        ]
        data.preferences.selectedBackupYears = [2025]
        data.preferences.hiddenBackupLabelIDs = [hidden.id]
        data.preferences.collapsedBackupLabelIDs = [hidden.id]
        data.preferences.pastMonthsVisible = false
        XCTAssertTrue(pm.importLibrary(data))
        let gap = try XCTUnwrap(gaps(pm, at: now).first)
        let before = pm.preferences
        XCTAssertTrue(pm.fillGap(gap, in: data.backupProjects[0].id, now: now))
        XCTAssertEqual(pm.preferences, before)
        XCTAssertEqual(pm.projects, data.projects)
        XCTAssertEqual(pm.backupProjects[0].noteRows.map(\.orari), ["09:00-10:00", "09:00-09:30", "09:00-10:00"])
        let restored = open()
        XCTAssertEqual(restored.library, pm.library)
        XCTAssertEqual(restored.currentID, data.projects[0].id)
        let index = HoursIndex(projects: restored.projects + restored.backupProjects)
        XCTAssertEqual(index.totals(from: now, to: now)[hidden.id], 30)
        XCTAssertEqual(index.issues.map(\.reason), [.missingYear])
        XCTAssertEqual(index.report(for: now, now: now).covered, 105)
    }

    func testFillingBeforeAnOpenTimerPreservesItsIDAndShortTap() throws {
        let pm = open()
        let started = day(2026, 6, 10, 10).addingTimeInterval(53)
        let now = started.addingTimeInterval(45 * 60)
        XCTAssertTrue(pm.addProject(name: "Altro"))
        XCTAssertTrue(pm.tapTimer(now: day(2026, 6, 10, 8)))
        XCTAssertTrue(pm.tapTimer(now: day(2026, 6, 10, 9)))
        XCTAssertTrue(pm.addProject(name: "In corso"))
        XCTAssertTrue(pm.tapTimer(now: started))
        let timer = try XCTUnwrap(pm.activeTimers(now: now).first)
        let gap = try XCTUnwrap(gaps(pm, at: now).first)
        XCTAssertTrue(pm.fillGap(gap, in: timer.projectID, now: now))
        XCTAssertEqual(pm.activeTimers(now: now), [timer])
        XCTAssertEqual(pm.currentProject?.noteRows.map(\.orari), ["09:00-10:00", "10:00-"])
        XCTAssertEqual(pm.currentProject?.noteRows.last?.timerStartedAt, started)
        XCTAssertEqual(open().activeTimers(now: now), [timer])
        XCTAssertTrue(pm.tapTimer(now: now))
        XCTAssertTrue(pm.activeTimers(now: now).isEmpty)
        XCTAssertEqual(pm.currentProject?.noteRows.last?.orari, "10:00-10:45")
    }

    func testGapDoesNotRewriteAmbiguousManualTokensOrOtherOpenIntervals() throws {
        let pm = open()
        let now = day(2026, 2, 1, 16)
        let manual = row("1/2/26", "08:00-09:15 ?")
        let live = row("1/2/26", "10:00-  11:00-")
        var data = ProjectLibrary()
        data.projects = [Project(name: "Uno", noteRows: [manual, live])]
        XCTAssertTrue(pm.importLibrary(data))
        let ids = pm.activeTimers(now: now).map(\.id)
        let gap = try XCTUnwrap(gaps(pm, at: now).first)
        XCTAssertTrue(pm.fillGap(gap, in: pm.projects[0].id, now: now))
        XCTAssertEqual(pm.projects[0].noteRows.map(\.orari), ["08:00-09:15 ?", "09:15-10:00", "10:00-  11:00-"])
        XCTAssertEqual(pm.projects[0].noteRows.first, manual)
        XCTAssertEqual(pm.projects[0].noteRows.last, live)
        XCTAssertEqual(pm.activeTimers(now: now).map(\.id), ids)
        XCTAssertTrue(pm.stopTimer(ids[1], now: now))
        XCTAssertEqual(pm.projects[0].noteRows.last?.orari, "10:00-16:00  11:00-")
    }

    func testGapIsRevalidatedForStaleFutureAndWrongProject() throws {
        let pm = open()
        let now = day(2026, 5, 1, 12)
        let actual = day(2026, 5, 1, 16)
        var data = ProjectLibrary()
        data.projects = [Project(name: "Uno", noteRows: [row("1/5/26", "10:00-11:00 13:00-13:30")]),
                         Project(name: "Due")]
        XCTAssertTrue(pm.importLibrary(data))
        let gap = try XCTUnwrap(gaps(pm, at: now).first)
        XCTAssertFalse(gap.hasElapsed(at: now))
        XCTAssertFalse(pm.fillGap(gap, in: pm.projects[1].id, now: now))
        XCTAssertFalse(pm.fillGap(gap, in: UUID(), now: actual))
        XCTAssertEqual(pm.projects, data.projects)
        XCTAssertTrue(pm.update(pm.projects[0]) { $0.noteRows.append(row("1/5/26", "11:05-11:30")) })
        let latest = pm.library
        XCTAssertFalse(pm.fillGap(gap, in: pm.projects[1].id, now: actual))
        XCTAssertEqual(pm.library, latest)
        XCTAssertEqual(open().library, latest)
    }

    func testFillingGapIsAtomicIncludingWhenASecondWindowChangedTheLibrary() throws {
        let pm = open()
        let now = day(2026, 5, 1, 16)
        var data = ProjectLibrary()
        data.projects = [Project(name: "Uno", noteRows: [row("1/5/26", "10:00-11:00 13:00-13:30")])]
        XCTAssertTrue(pm.importLibrary(data))
        let gap = try XCTUnwrap(gaps(pm, at: now).first)
        let otherWindow = open()
        XCTAssertTrue(pm.addProject(name: "Nuovo"))
        XCTAssertFalse(otherWindow.fillGap(gap, in: pm.projects[0].id, now: now))
        XCTAssertEqual(open().library, pm.library)
        let initial = pm.library
        try blockCommit()
        XCTAssertFalse(pm.fillGap(gap, in: pm.projects[0].id, now: now))
        XCTAssertEqual(pm.library, initial)
        XCTAssertEqual(open().library, initial)
    }

    func testStatsAcrossNewYearAndDailyAverages() throws {
        let work = ProjectLabel(title: "Lavoro", color: "#12A456")
        let current = Project(name: "Nuovo", noteRows: [
            row("1/1/27", "08:00-10:00 10:30-11:00 11:10-"),
            row("02/01/2027", "07:00-07:21"), row("03/01/27", "10:00-11:00"),
            row("1/1", "10:00-11:00")
        ], labelID: work.id)
        let past = Project(name: "Archivio", noteRows: [
            row("31/12/26", "23:00-25:00"), row("01/01/27", "08:00-09:00")
        ])
        let now = day(2027, 1, 2, 15)
        let index = HoursIndex(projects: [current, past])
        let stats = HourStats(index: index, scale: .days, date: now, now: now, filter: .all)
        XCTAssertEqual(stats.range, day(2026, 12, 28)...day(2027, 1, 3))
        XCTAssertEqual(stats.buckets.map(\.minutes), [0, 0, 0, 120, 210, 21, 0])
        XCTAssertEqual(stats.activeDays, 3)
        XCTAssertEqual(stats.days, 6)
        XCTAssertEqual(stats.minutes, 351)
        XCTAssertEqual(stats.average(activeOnly: true), 117)
        XCTAssertEqual(stats.average(activeOnly: false), 59)
        let label = HourStats(index: index, scale: .days, date: now, now: now, filter: .label(work.id))
        XCTAssertEqual(label.minutes, 171)
        XCTAssertEqual(label.average(activeOnly: true), 86)
        let noLabel = HourStats(index: index, scale: .calendar, date: now, now: now, filter: .label(nil))
        XCTAssertEqual(noLabel.buckets.count, 31)
        XCTAssertEqual(noLabel.minutes, 60)
        XCTAssertEqual(noLabel.activeDays, 1)
        XCTAssertEqual(noLabel.days, 2)
        XCTAssertEqual(noLabel.average(activeOnly: false), 30)
        XCTAssertEqual(index.issues.map(\.reason), [.missingYear])
    }

    func testCalendarWeeksAndMonthsAgreeDuringLeapYearsAndDST() {
        let rows = [row("31/1/24"), row("1/2/24"), row("29/2/24", "10:00-11:30"), row("1/3/24"),
                    row("31/3/24"), row("27/10/24"), row("31/12/24"), row("1/1/25")]
        let index = HoursIndex(projects: [Project(name: "Test", noteRows: rows)])
        let now = day(2025, 1, 3)
        let date = day(2024, 2, 28)
        let calendar = HourStats(index: index, scale: .calendar, date: date, now: now, filter: .all)
        XCTAssertEqual(calendar.buckets.count, 29)
        XCTAssertEqual(calendar.buckets.last?.minutes, 90)
        let weeks = HourStats(index: index, scale: .weeks, date: date, now: now, filter: .all)
        XCTAssertEqual(weeks.buckets.map(\.minutes), [60, 0, 0, 0, 90])
        XCTAssertEqual(weeks.buckets.first?.start, day(2024, 2, 1))
        XCTAssertEqual(weeks.buckets.last?.end, day(2024, 2, 29))
        XCTAssertEqual(weeks.minutes, calendar.minutes)
        let year = HourStats(index: index, scale: .months, date: date, now: now, filter: .all)
        XCTAssertEqual(year.days, 366)
        XCTAssertEqual(year.activeDays, 7)
        XCTAssertEqual(year.buckets.map(\.minutes), [60, 150, 120, 0, 0, 0, 0, 0, 0, 60, 0, 60])
        XCTAssertEqual(year.minutes, 450)
        XCTAssertEqual(year.average(activeOnly: true), 64)
    }

    func testStatsEmptyAndExtremeManualTimes() {
        let now = day(2026, 3, 10)
        let index = HoursIndex(projects: [Project(name: "Test", noteRows: [
            row("1/3/26", "09:00-"), row("5/3/26", ""), row("32/3/26")
        ])])
        let empty = HourStats(index: index, scale: .calendar, date: now, now: now, filter: .all)
        XCTAssertEqual(empty.days, 10)
        XCTAssertEqual(empty.activeDays, 0)
        XCTAssertEqual(empty.average(activeOnly: true), 0)
        XCTAssertEqual(empty.average(activeOnly: false), 0)
        let edge = TimeSegment.clock(Int.max)
        let huge = Project(name: "Ore", noteRows: [row("9/3/26", "0:00-\(edge)"), row("10/3/26")])
        let stats = HourStats(index: HoursIndex(projects: [huge]), scale: .months, date: now, now: now, filter: .all)
        XCTAssertEqual(stats.minutes, Int.max)
        XCTAssertEqual(stats.average(activeOnly: true), Int.max / 2 + 1)
    }

    func testReportRequiresWholeClosedRowAndKeepsOriginalManualTimes() throws {
        let pm = open()
        var data = ProjectLibrary()
        let work = row("04/05/26", "09:00-10:75   12:00-13:15")
        data.projects = [Project(name: "Situazione", noteRows: [
            work, row("04/05/26", "13:15-14:00 14:30-"), row("04/05/26", "09:00-10:00 ?"),
            row("04/05/26", "15:00-12:00"), row("04/05/26", ""), row("4/5", "10:00-11:00")
        ])]
        XCTAssertTrue(pm.importLibrary(data))
        let all = ReportRow.collect(current: pm.projects, past: [])
        XCTAssertEqual(all.map(\.status), [.pending, .open, .incomplete, .incomplete])
        let date = day(2026, 5, 4)
        let before = ReportSummary(all, from: date, to: date, projects: nil, filter: .pending)
        XCTAssertEqual(before.pending, 210)
        XCTAssertEqual(before.open, 1)
        XCTAssertEqual(before.incomplete, 2)
        XCTAssertEqual(before.rows.count, 1)
        XCTAssertFalse(pm.setReported(all, reported: true))
        XCTAssertEqual(pm.library, data)
        XCTAssertTrue(pm.setReported(before.rows, reported: true))
        XCTAssertEqual(pm.projects[0].noteRows[0].orari, work.orari)
        XCTAssertEqual(pm.projects[0].noteRows[0].id, work.id)
        XCTAssertEqual(pm.activeTimers(now: day(2026, 5, 4, 16)).count, 1)
        XCTAssertFalse(pm.setReported(before.rows, reported: true))
        let restored = open()
        let items = ReportRow.collect(current: restored.projects, past: [])
        let summary = ReportSummary(items, from: date, to: date, projects: nil, filter: .reported)
        XCTAssertEqual(summary.rows.count, 1)
        XCTAssertEqual(summary.reported, 210)
        XCTAssertEqual(summary.pending, 0)
        XCTAssertTrue(restored.setReported(summary.rows, reported: false))
        XCTAssertEqual(open().library, data)
    }

    func testReportStatusComparesDatesAndIntervalsNotNoteTextOrWhitespace() throws {
        let pm = open()
        var data = ProjectLibrary()
        data.projects = [Project(name: "Cantiere", noteRows: [row("15/3/26", "08:00-10:00 10:30-11:00")])]
        XCTAssertTrue(pm.importLibrary(data))
        func records() -> [ReportRow] { ReportRow.collect(current: pm.projects, past: []) }
        XCTAssertTrue(pm.setReported(records(), reported: true))
        let first = pm.projects[0]
        var revised = first.noteRows
        revised[0].note = "Solo il testo"
        revised[0].giorno = "Domenica 15/03/2026"
        revised[0].orari = "08:00-10:00\n  10:30-11:00"
        XCTAssertTrue(pm.saveRows(revised, for: first))
        XCTAssertEqual(records().first?.status, .reported)
        revised[0].orari = "08:05-10:05 10:30-11:00"
        XCTAssertTrue(pm.saveRows(revised, for: pm.projects[0]))
        XCTAssertEqual(records().first?.status, .review)
        XCTAssertTrue(pm.setReported(records(), reported: true))
        var changed = pm.projects[0].noteRows
        changed[0].giorno = "16/03/26"
        XCTAssertTrue(pm.saveRows(changed, for: pm.projects[0]))
        let altered = records()
        XCTAssertEqual(altered.first?.status, .review)
        let date = day(2026, 3, 16)
        XCTAssertEqual(ReportSummary(altered, from: date, to: date, projects: nil, filter: .pending).pending, 150)
        XCTAssertTrue(pm.setReported(altered, reported: true))
        XCTAssertTrue(pm.tapTimer(now: day(2026, 3, 16, 13)))
        XCTAssertEqual(records().first?.status, .open)
        XCTAssertTrue(pm.tapTimer(now: day(2026, 3, 16, 14)))
        XCTAssertEqual(records().first?.status, .review)
        XCTAssertEqual(open().library, pm.library)
    }

    func testReportRangeSelectionAndAtomicCommitAcrossHiddenArchivedProjects() throws {
        let pm = open()
        var data = ProjectLibrary()
        let label = ProjectLabel(title: "Nascosta", color: "#1778E9")
        let sameID = row("15/05/26", "11:00-11:30")
        data.projects = [Project(name: "Studio", noteRows: [row("16/05/26"), sameID])]
        data.backupProjects = [Project(name: "Studio", noteRows: [sameID, row("14/05/26")], labelID: label.id)]
        data.labels = [label]
        data.preferences.hiddenBackupLabelIDs = [label.id]
        data.preferences.pastMonthsVisible = false
        XCTAssertTrue(pm.importLibrary(data))
        let all = ReportRow.collect(current: pm.projects, past: pm.backupProjects)
        XCTAssertEqual(Set(all.map(\.id)).count, 4)
        let a = day(2026, 5, 15, 11)
        let b = day(2026, 5, 16, 20)
        let selected = ReportSummary(all, from: b, to: a, projects: nil, filter: .pending)
        XCTAssertEqual(selected.pending, 120)
        XCTAssertTrue(pm.setReported(selected.rows, reported: true))
        let restored = open()
        let current = ReportRow.collect(current: restored.projects, past: restored.backupProjects)
        XCTAssertEqual(ReportSummary(current, from: b, to: a, projects: nil, filter: .reported).reported, 120)
        let hidden = ReportSummary(current, from: day(2026, 5, 1), to: b,
                                   projects: [data.backupProjects[0].id], filter: .all)
        XCTAssertEqual(hidden.reported, 30)
        XCTAssertEqual(hidden.pending, 60)
        XCTAssertTrue(hidden.rows.allSatisfy(\.archived))
        XCTAssertEqual(restored.currentID, data.projects[0].id)
        XCTAssertEqual(restored.preferences, pm.preferences)
        XCTAssertEqual(restored.projects[0].totalProjectMinutes, 90)
    }

    func testReportSnapshotAndProjectFilterPersistInJSONAndAfterMonthChange() throws {
        let pm = open()
        var data = ProjectLibrary()
        let original = Project(name: "Archivio", noteRows: [row("31/12/26", "23:00-25:29")])
        data.projects = [original, Project(name: "Altro")]
        XCTAssertTrue(pm.importLibrary(data))
        let oldData = try JSONEncoder().encode(pm.library)
        let legacy = try JSONDecoder().decode(ProjectLibrary.self, from: oldData)
        XCTAssertNil(legacy.projects[0].noteRows.first?.reported)
        XCTAssertNil(legacy.preferences.reportProjectIDs)
        pm.setPreference(\.reportProjectIDs, [original.id])
        XCTAssertTrue(pm.setReported(ReportRow.collect(current: pm.projects, past: []), reported: true))
        XCTAssertTrue(pm.tapTimer(now: day(2027, 1, 1, 8)))
        let archive = try XCTUnwrap(pm.backupProjects.first)
        XCTAssertEqual(pm.preferences.reportProjectIDs, [original.id, archive.id])
        let dataWithReports = try JSONEncoder().encode(pm.library)
        let decoded = try JSONDecoder().decode(ProjectLibrary.self, from: dataWithReports)
        XCTAssertEqual(decoded, pm.library)
        XCTAssertEqual(open().library, decoded)
        let items = ReportRow.collect(current: decoded.projects, past: decoded.backupProjects)
        XCTAssertEqual(items.map(\.status), [.open, .reported])
        XCTAssertEqual(items.last?.minutes, 149)
        XCTAssertTrue(pm.importLibrary(legacy))
        XCTAssertNil(pm.preferences.reportProjectIDs)
        XCTAssertTrue(pm.importLibrary(decoded))
        XCTAssertEqual(pm.library, decoded)
    }

    func testReportRejectsStaleAndFailedBulkUpdatesWithoutPartialWrites() throws {
        let pm = open()
        var data = ProjectLibrary()
        data.projects = [Project(name: "A", noteRows: [row("1/1/26")]),
                         Project(name: "B", noteRows: [row("2/1/26")])]
        XCTAssertTrue(pm.importLibrary(data))
        let first = pm.projects[0]
        let stale = ReportRow.collect(current: pm.projects, past: [])
        XCTAssertTrue(pm.update(first) { $0.noteRows[0].orari = "08:00-11:30" })
        let before = pm.library
        XCTAssertFalse(pm.setReported(stale, reported: true))
        XCTAssertEqual(pm.library, before)
        let batch = ReportRow.collect(current: pm.projects, past: [])
        XCTAssertFalse(pm.setReported([], reported: true))
        try blockCommit()
        XCTAssertFalse(pm.setReported(batch, reported: true))
        XCTAssertEqual(pm.library, before)
        XCTAssertEqual(open().library, before)
    }

    func testReportAfterGapFillingAndCompetingEditor() throws {
        let pm = open()
        let now = day(2026, 6, 17, 18)
        var data = ProjectLibrary()
        data.projects = [Project(name: "Unica", noteRows: [row("17/6/26", "08:00-10:00 10:15-12:00")])]
        XCTAssertTrue(pm.importLibrary(data))
        let old = pm.projects[0]
        XCTAssertTrue(pm.setReported(ReportRow.collect(current: pm.projects, past: []), reported: true))
        XCTAssertFalse(pm.saveRows(old.noteRows, for: old))
        let gap = try XCTUnwrap(gaps(pm, at: now).first)
        XCTAssertTrue(pm.fillGap(gap, in: old.id, now: now))
        let items = ReportRow.collect(current: pm.projects, past: [])
        XCTAssertEqual(items.first?.status, .review)
        XCTAssertEqual(items.first?.minutes, 240)
        XCTAssertTrue(pm.setReported(items, reported: true))
        XCTAssertEqual(ReportRow.collect(current: open().projects, past: []).first?.status, .reported)
    }

    func testDelayedFixedSelectionAfterMinuteChangeAndAmbiguousRows() throws {
        let pm = open()
        let now = day(2026, 6, 15, 13).addingTimeInterval(59)
        let later = now.addingTimeInterval(5)
        var data = ProjectLibrary()
        let morning = NoteRow(giorno: "15/6/26", orari: "08:00-09:00", note: "Cliente 1")
        let second = NoteRow(giorno: "15/6/26", orari: "09:30-11:00", note: "Cliente 2")
        data.projects = [Project(name: "Studio", noteRows: [morning, second])]
        XCTAssertTrue(pm.importLibrary(data))
        let gap = try XCTUnwrap(gaps(pm, at: now).first)
        XCTAssertTrue(pm.fillGap(gap, in: pm.projects[0].id, now: now))
        XCTAssertEqual(pm.projects[0].noteRows.map(\.note), ["Cliente 1", "", "Cliente 2"])
        let start = try XCTUnwrap(pm.delayedPunch(now: now))
        let selected = now.addingTimeInterval(-15 * 60)
        XCTAssertEqual(start.duration(at: selected, now: later), 16)
        XCTAssertTrue(pm.applyDelayed(start, at: selected, now: later))
        XCTAssertEqual(pm.activeTimers(now: later).first?.startedAt, selected)
        XCTAssertTrue(pm.tapTimer(now: later))
        XCTAssertEqual(pm.currentProject?.noteRows.last?.orari, "09:30-11:00 12:45-13:01")
    }

    func testReportSelectionSurvivesOnlyUnchangedRowsWhenReturningFromOtherApps() throws {
        var p = Project(name: "Registro", noteRows: [row("17/12/26"), row("16/12/26"), row("15/12/26")])
        let original = ReportRow.collect(current: [p], past: [])
        let keys = Set(original.map(\.id))
        XCTAssertEqual(ReportRow.retainedSelection(keys, before: original, after: original), keys)
        p.noteRows[1].orari = "08:00-11:00"
        p.noteRows.removeLast()
        let after = ReportRow.collect(current: [p], past: [])
        XCTAssertEqual(ReportRow.retainedSelection(keys, before: original, after: after), [original[0].id])
        p.name = "Altro progetto"
        XCTAssertTrue(ReportRow.retainedSelection(keys, before: original,
                                                  after: ReportRow.collect(current: [p], past: [])).isEmpty)
    }

    func testHourChartScaleIsLinearAndCoversVeryLargeValues() {
        let now = day(2026, 8, 25, 16)
        for minutes in [0, 5, 65, 92, 250, 360, 960, 100000, Int.max] {
            let item = Project(name: "Dati", noteRows: [row("25/08/26", "00:00-" + TimeSegment.clock(minutes))])
            let index = HoursIndex(projects: [item])
            let stats = HourStats(index: index, scale: .days, date: now, now: now, filter: .all)
            XCTAssertTrue((1...4).contains(stats.axis.count))
            XCTAssertGreaterThanOrEqual(Double(stats.axis.step) * Double(stats.axis.count), Double(minutes))
            if minutes == 360 { XCTAssertEqual(stats.axis.step, 120) }
            if minutes == 0 { XCTAssertEqual(stats.axis.step, 15) }
        }
    }

    func testGoalRoundingNeverPromisesAnUnreachedTarget() {
        XCTAssertEqual(GoalProgress(confirmed: 126*60, goal: 160*60).percent, "79%")
        XCTAssertEqual(GoalProgress(confirmed: 8*60, goal: 12*60).percent, "67%")
        XCTAssertEqual(GoalProgress(confirmed: 29, goal: 100).percent, "29%")
        XCTAssertEqual(GoalProgress(confirmed: 9599, goal: 9600).percent, "99%")
        XCTAssertEqual(GoalProgress(confirmed: 9600, goal: 9600).percent, "100%")
        XCTAssertEqual(GoalProgress(confirmed: 9601, goal: 9600).percent, ">100%")
    }
}
