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
        pm.setPreference(\.groupPastByProject, false)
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
        XCTAssertEqual(pm.currentProject?.noteRows.map(\.orari), ["09:00-10:00 10:00-10:45"])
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
        XCTAssertEqual(pm.projects[0].noteRows.map(\.note), ["Cliente 1\nCliente 2"])
        let start = try XCTUnwrap(pm.delayedPunch(now: now))
        let selected = now.addingTimeInterval(-15 * 60)
        XCTAssertEqual(start.duration(at: selected, now: later), 16)
        XCTAssertTrue(pm.applyDelayed(start, at: selected, now: later))
        XCTAssertEqual(pm.activeTimers(now: later).first?.startedAt, selected)
        XCTAssertTrue(pm.tapTimer(now: later))
        XCTAssertEqual(pm.currentProject?.noteRows.map(\.orari), ["08:00-09:00 09:00-09:30 09:30-11:00 12:45-13:01"])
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

    // MARK: - Progetti e storia mensile

    private func sheet(_ parent: Project, _ y: Int, _ m: Int, _ rows: [NoteRow]) -> Project {
        Project(name: parent.projectName, noteRows: rows, labelID: parent.labelID,
                archiveYear: y, archiveMonth: m, seriesID: parent.familyID)
    }

    private func install(_ active: [Project], past: [Project] = [], labels: [ProjectLabel] = []) -> ProjectManager {
        let pm = open()
        var data = ProjectLibrary()
        data.projects = active
        data.backupProjects = past
        data.labels = labels
        XCTAssertTrue(pm.importLibrary(data), pm.operationError ?? "")
        return pm
    }

    private func key(_ p: Project, _ r: NoteRow) -> ReportRow.ID {
        .init(projectID: p.id, rowID: r.id)
    }

    func test480JSONHasIndependentArchivesAndDefaultPreferences() throws {
        let id = UUID(), b = UUID(), r = UUID()
        let old = """
        {"projects":[{"id":"\(id)","name":"Film","noteRows":[]}],
         "backupProjects":[{"id":"\(b)","name":"Film Marzo 26","archiveYear":2026,
         "noteRows":[{"id":"\(r)","giorno":"27/03/26","orari":"09:00-10:75","note":"Audio"}]}],
         "labels":[],"pastMonthsVisible":false,"selectedBackupYears":[2026]}
        """
        let data = try JSONDecoder().decode(ProjectLibrary.self, from: Data(old.utf8))
        XCTAssertEqual(data.projects.first?.familyID, id)
        XCTAssertEqual(data.backupProjects.first?.familyID, b)
        XCTAssertNil(data.backupProjects.first?.period)
        XCTAssertTrue(data.preferences.sortsPast && data.preferences.groupsCanCollapse && data.preferences.locksVisible)
        XCTAssertFalse(data.preferences.pastMonthsVisible)
        XCTAssertEqual(data.backupProjects.first?.totalProjectMinutes, 135)
        let pm = open()
        XCTAssertTrue(pm.importLibrary(data))
        XCTAssertTrue(pm.update(pm.projects[0]) { $0.name = "Nuovo nome" })
        XCTAssertEqual(open().backupProjects[0].projectName, "Film Marzo 26")
        XCTAssertEqual(try ProjectLibrary.importFile(pm.getExportURL(directory: root)), pm.library)
    }

    func testSameNameNeverLinksProjectsAndChangesFollowOnlyOneFamily() throws {
        let label = ProjectLabel(title: "A", color: "#123456")
        let other = ProjectLabel(title: "B", color: "#654321")
        let a = Project(name: "Film", noteRows: [row("01/12/26")], labelID: label.id)
        let b = Project(name: "Film", labelID: label.id)
        let old = sheet(a, 2025, 11, [row("1/11/25")])
        let pm = install([a, b], past: [old, sheet(a, 2026, 8, [row("1/8/26")]),
                                       sheet(b, 2025, 11, [row("2/11/25")])], labels: [label, other])
        XCTAssertTrue(pm.update(old) { $0.name = " Aurora "; $0.labelID = other.id })
        let result = open().library
        let changed = result.allProjects.filter { $0.familyID == a.id }
        XCTAssertEqual(changed.count, 3)
        XCTAssertTrue(changed.allSatisfy { $0.projectName == "Aurora" && $0.labelID == other.id })
        XCTAssertEqual(result.item(old.id)?.displayName, "Aurora - Novembre 2025")
        XCTAssertTrue(result.allProjects.filter { $0.familyID == b.id }.allSatisfy {
            $0.projectName == "Film" && $0.labelID == label.id
        })
        XCTAssertTrue(result.backupProjects[0].matches("Novembre 2025"))
        XCTAssertTrue(result.backupProjects[0].matches("Novembre 25"))
        XCTAssertEqual(try ProjectLibrary.importFile(pm.getExportURL(directory: root)), result)
        var broken = result
        broken.backupProjects[0].projectName = "Falso"
        XCTAssertFalse(pm.importLibrary(broken))
        broken = result
        broken.backupProjects.append(sheet(changed[0], 2025, 11, []))
        XCTAssertFalse(pm.importLibrary(broken))
        XCTAssertEqual(open().library, result)
    }

    func testAutomaticPastOrderManualOverrideAndPersistence() throws {
        let l1 = ProjectLabel(title: "Video", color: "#123456")
        let l2 = ProjectLabel(title: "Arte", color: "#ABCDEF")
        let a = Project(name: "Aurora", labelID: l1.id)
        let b = Project(name: "Beta", labelID: l1.id)
        let c = Project(name: "Alba", labelID: l2.id)
        let notes = [sheet(a, 2025, 12, []), sheet(c, 2026, 4, []), sheet(b, 2026, 3, []),
                     sheet(a, 2026, 1, []), sheet(a, 2026, 8, [])]
        let pm = install([a, b, c], past: notes, labels: [l1, l2])
        let expected = [4, 3, 0, 2, 1].map { notes[$0].id }
        XCTAssertEqual(pm.displayedBackupProjects().map(\.id), expected)
        XCTAssertEqual(pm.navigationProjects(backup: true).map(\.id), expected)
        pm.setPreference(\.groupPastByProject, false)
        pm.moveProjects(Array(pm.displayedBackupProjects().prefix(4)), backup: true, indices: [3], offset: 1)
        XCTAssertFalse(open().preferences.sortsPast)
        XCTAssertEqual(open().displayedBackupProjects().map(\.id), [4, 2, 3, 0, 1].map { notes[$0].id })
        pm.setPreference(\.automaticPastOrder, true)
        XCTAssertEqual(open().displayedBackupProjects().map(\.id), expected)
        pm.setPreference(\.automaticPastOrder, false)
        XCTAssertEqual(open().displayedBackupProjects().map(\.id), [4, 2, 3, 0, 1].map { notes[$0].id })
    }

    func testLegacySortDoesNotChangeTheFamily() {
        let old = Project(name: "Foto Dicembre 25")
        let recent = Project(name: "Foto Gennaio 2026")
        let last = Project(name: "Foto - Febbraio 2026")
        let pm = install([], past: [old, Project(name: "Zeta Ottobre 25"), recent, last])
        XCTAssertEqual(Array(pm.displayedBackupProjects().prefix(3)).map(\.id), [last.id, recent.id, old.id])
        XCTAssertEqual(Set(pm.backupProjects.map(\.familyID)).count, 4)
    }

    func testLocksVisibilityAndRestoringCollapsedLabelsIndependently() throws {
        let label = ProjectLabel(title: "Film", color: "#123456")
        let p = Project(name: "A", labelID: label.id)
        let past = sheet(p, 2026, 3, [row("1/03/26")])
        let pm = install([p], past: [past], labels: [label])
        pm.toggleLock(label, backup: false)
        pm.toggleLock(label, backup: true)
        XCTAssertEqual(pm.currentID, past.id)
        pm.setPreference(\.showLocks, false)
        XCTAssertNil(pm.preferences.lockedLabelID)
        XCTAssertNil(pm.preferences.lockedBackupLabelID)
        pm.setPreference(\.collapsedCurrentLabelIDs, [label.id])
        pm.setPreference(\.cycleIncludesCollapsedLabels, false)
        XCTAssertTrue(pm.navigationProjects(backup: false).isEmpty)
        pm.setPreference(\.allowCollapsing, false)
        XCTAssertEqual(pm.navigationProjects(backup: false), [p])
        XCTAssertEqual(pm.preferences.collapsedCurrentLabelIDs, [label.id])
        pm.setPreference(\.pastMonthsVisible, false)
        XCTAssertTrue(pm.navigationProjects(backup: true).isEmpty)
        XCTAssertEqual(pm.currentID, p.id)
        pm.setPreference(\.automaticPastOrder, false)
        let loaded = open()
        XCTAssertEqual(loaded.currentID, p.id)
        XCTAssertFalse(loaded.preferences.locksVisible || loaded.preferences.groupsCanCollapse ||
                       loaded.preferences.pastMonthsVisible || loaded.preferences.sortsPast)
        XCTAssertEqual(try ProjectLibrary.importFile(pm.getExportURL(directory: root)), loaded.library)
        loaded.setPreference(\.allowCollapsing, true)
        loaded.setPreference(\.pastMonthsVisible, true)
        XCTAssertTrue(loaded.navigationProjects(backup: false).isEmpty)
        XCTAssertEqual(loaded.navigationProjects(backup: true), [past])
    }

    func testHistoryGroupsActualRowsSkipsEmptyMonthsAndNeverTouchesHome() {
        let label = ProjectLabel(title: "Nascosta", color: "#123456")
        let a = Project(name: "Film", noteRows: [row("5/3/26"), row("2/12/26"), row("3/4")], labelID: label.id)
        let b = Project(name: "Film", noteRows: [row("2/12/26")], labelID: label.id)
        let pm = install([a, b], past: [sheet(a, 2025, 11, [row("1/11/25", "23:00-25:29")]),
                                        sheet(a, 2026, 3, [row("28/3/26", "16:00-16:45 17:00-17:30")]),
                                        sheet(a, 2026, 6, [])], labels: [label])
        pm.setPreference(\.selectedBackupYears, [2025])
        pm.setPreference(\.hiddenBackupLabelIDs, [label.id])
        pm.toggleLock(label, backup: false)
        let start = pm.library
        let story = ProjectHistory(a, in: start)
        XCTAssertEqual(story.pages.map(\.id.id), [202511, 202603, 202612])
        XCTAssertEqual(story.page(at: nil)?.id.id, 202612)
        let march = NoteMonth(day(2026, 3, 1))
        XCTAssertEqual(story.adjacent(-1, to: march)?.id.id, 202511)
        XCTAssertEqual(story.adjacent(1, to: march)?.id.id, 202612)
        XCTAssertEqual(story.page(at: march)?.sources.count, 2)
        XCTAssertNil(story.adjacent(1, to: NoteMonth(day(2026, 12, 1))))
        XCTAssertEqual(story.totals, [2025: 149, 2026: 195])
        XCTAssertEqual(story.invalidCount, 1)
        XCTAssertEqual(open().currentID, a.id)
        XCTAssertEqual(open().library, start)
    }

    func testProjectBreakdownReconcilesHiddenHistoryUnlabelledAndStatistics() {
        let label = ProjectLabel(title: "Studio", color: "#123456")
        let a = Project(name: "Montaggio", noteRows: [row("5/3/26"), row("6/3/26", "09:00-10:75")], labelID: label.id)
        let b = Project(name: "Montaggio", noteRows: [row("5/3/26"), row("4/3", "08:00-10:00")], labelID: label.id)
        let c = Project(name: "Spese", noteRows: [row("1/3/26"), row("31/3/26"), row("1/4/26")])
        let pm = install([a, b, c], past: [sheet(a, 2026, 2, [row("28/2/26", "23:00-25:00")])], labels: [label])
        pm.setPreference(\.hiddenBackupLabelIDs, [label.id])
        let index = HoursIndex(projects: pm.library.allProjects)
        let first = day(2026, 2, 28), last = day(2026, 3, 31)
        let totals = index.projectTotals(from: last, to: first)
        XCTAssertEqual(totals, [a.id: 315, b.id: 60, c.id: 120])
        XCTAssertEqual(index.groups.count, 3)
        XCTAssertEqual(index.totals(from: first, to: last), [label.id: 375, nil: 120])
        XCTAssertEqual(index.issues.count, 1)
        let stats = HourStats(index: index, scale: .months, date: last, now: last, filter: .project(a.id))
        XCTAssertEqual(stats.minutes, 315)
        XCTAssertEqual(stats.buckets[1].totals[label.id], 120)
        XCTAssertEqual(stats.buckets[2].minutes, 195)
        XCTAssertEqual(stats.activeDays, 3)
        XCTAssertEqual(HourStats(index: index, scale: .calendar, date: last, now: last, filter: .project(c.id)).minutes, 120)
    }

    func testDateCorrectionUsesOneDestinationAndKeepPersistsThroughRollover() throws {
        let a = Project(name: "Film Aurora", noteRows: [row("3/5/26"), row("4/5/26"), row("5/5/26")])
        let old = sheet(a, 2026, 4, [row("5/4/26")])
        let pm = install([a], past: [old])
        let now = day(2026, 5, 18)
        var rows = a.noteRows
        rows[0].giorno = "27/04/26"
        rows[1].giorno = "27/03/26"
        rows[2].giorno = "5/5/2026"
        let moves = pm.library.proposedMoves(rows, from: a, now: now)
        XCTAssertEqual(moves.map(\.destination), ["Film Aurora - Aprile 2026", "Film Aurora - Marzo 2026"])
        XCTAssertFalse(pm.saveRows(rows, for: a, moves: [rows[0].id: true], now: now))
        XCTAssertEqual(pm.currentProject, a)
        XCTAssertTrue(pm.saveRows(rows, for: a, moves: [rows[0].id: true, rows[1].id: false], now: now))
        let reloaded = open()
        XCTAssertEqual(reloaded.currentProject?.noteRows.first?.keepInPlace, true)
        XCTAssertEqual(reloaded.backupProjects.count, 1)
        XCTAssertEqual(reloaded.backupProjects[0].id, old.id)
        XCTAssertEqual(reloaded.backupProjects[0].noteRows.last?.id, rows[0].id)
        XCTAssertTrue(reloaded.tapTimer(now: day(2026, 6, 2, 11)))
        XCTAssertEqual(reloaded.currentProject?.noteRows.first?.id, rows[1].id)
        XCTAssertEqual(reloaded.backupProjects.map(\.archiveMonth), [4, 5])
        var revised = try XCTUnwrap(reloaded.currentProject?.noteRows.first)
        revised.giorno = "27/05/26"
        XCTAssertNil(revised.keepInPlace)
    }

    func testArchiveCorrectionIntoActiveMonthOrLegacyFamilyWithoutTitleDuplication() throws {
        let p = Project(name: "Aurora", noteRows: [row("2/4/26")])
        let march = sheet(p, 2026, 3, [row("2/3/26")])
        let legacy = Project(name: "Aurora Marzo 26", noteRows: [row("1/3/26")])
        let pm = install([p], past: [march, legacy])
        let now = day(2026, 4, 11)
        for sheet in pm.backupProjects {
            var r = sheet.noteRows[0]
            r.giorno = "3/4/26"
            XCTAssertEqual(pm.library.proposedMoves([r], from: sheet, now: now).first?.destination, "Aurora - Aprile 2026")
            XCTAssertTrue(pm.saveRows([r], for: sheet, moves: [r.id: true], now: now))
        }
        let reopened = open()
        XCTAssertEqual(reopened.projects.map(\.totalProjectMinutes), [120, 60])
        XCTAssertNotEqual(reopened.projects[0].id, reopened.projects[1].id)
        XCTAssertEqual(reopened.projects.map(\.projectName), ["Aurora", "Aurora"])
        XCTAssertTrue(reopened.backupProjects.allSatisfy(\.noteRows.isEmpty))
        XCTAssertEqual(reopened.backupProjects[1].familyID, reopened.projects[1].id)
    }

    // MARK: - Riunisci progetti

    func testMergeReviewOnlyExaminesSelectedSourcesAndSameLabelOptions() {
        let l = ProjectLabel(title: "Etichetta", color: "#222222")
        let current = Project(name: "Destinazione", labelID: l.id)
        let first = Project(name: "Foglio 1", noteRows: [row("01/02/26")], labelID: l.id)
        let second = Project(name: "Foglio 2", noteRows: [row("01/02/26")])
        let stray = Project(name: "Stesso giorno", noteRows: [row("01/02/26")], labelID: l.id)
        let other = Project(name: "Diverso")
        let pm = install([current, other], past: [first, second, stray], labels: [l])
        let now = day(2026, 12, 12)
        let original = pm.library
        let mixed = MergeChoice(sources: [first.id, second.id], name: "Mix")
        XCTAssertFalse(MergeReview(mixed, in: original, now: now).ready)
        XCTAssertFalse(pm.unite(mixed, comparedTo: original, now: now))
        XCTAssertFalse(pm.unite(MergeChoice(sources: [first.id], target: other.id), comparedTo: original, now: now))
        XCTAssertFalse(pm.unite(MergeChoice(sources: [first.id], name: " destinazione "), comparedTo: original, now: now))
        XCTAssertFalse(pm.unite(MergeChoice(sources: [first.id], name: "  "), comparedTo: original, now: now))
        let review = MergeReview(MergeChoice(sources: [first.id], target: current.id), in: original, now: now)
        XCTAssertTrue(review.ready)
        XCTAssertFalse(review.months[0].needsReview)
        XCTAssertEqual(review.months[0].minutes, 60)
        XCTAssertEqual(pm.library, original)
        XCTAssertNil(pm.lastBatch)
    }

    func testMergePartialChoicePreservesUnselectedRowsAndReportAndCanUndo() throws {
        let current = Project(name: "Film")
        let a = Project(name: "A", noteRows: [row("5/3/26"), row("2/4/26"), row("2/3")])
        var b = Project(name: "B", noteRows: [row("5/3/26"), row("22/4/26")])
        b.noteRows[0].note = "Da conservare"
        let pm = install([current], past: [a, b])
        let now = day(2026, 12, 15)
        pm.setPreference(\.reportProjectIDs, [b.id])
        let item = try XCTUnwrap(ReportRow(project: b, row: b.noteRows[0], archived: true))
        XCTAssertTrue(pm.setReported([item], reported: true))
        let original = pm.library
        var choice = MergeChoice(sources: [a.id, b.id], target: current.id)
        let initial = MergeReview(choice, in: original, now: now)
        XCTAssertEqual(initial.invalid.map(\.id), [key(a, a.noteRows[2])])
        XCTAssertEqual(initial.months.map(\.id.id), [202603, 202604])
        XCTAssertEqual(initial.months.map(\.needsReview), [true, true])
        XCTAssertEqual(initial.months[0].conflictIDs.count, 2)
        XCTAssertEqual(initial.months[1].conflictIDs.count, 0)
        XCTAssertFalse(pm.unite(choice, comparedTo: original, now: now))
        choice.excluded = [key(a, a.noteRows[2]), key(a, a.noteRows[0])]
        let partial = MergeReview(choice, in: original, now: now)
        XCTAssertFalse(partial.ready)
        XCTAssertTrue(partial.months[0].conflictIDs.isEmpty)
        choice.confirmed = [NoteMonth(day(2026, 4, 1))]
        XCTAssertTrue(pm.unite(choice, comparedTo: original, now: now))
        let saved = open()
        XCTAssertEqual(saved.library, pm.library)
        XCTAssertNil(saved.library.item(b.id))
        XCTAssertEqual(saved.library.item(a.id)?.noteRows, [a.noteRows[0], a.noteRows[2]])
        let march = try XCTUnwrap(saved.library.archive(in: current.id, month: NoteMonth(day(2026, 3, 1))))
        XCTAssertEqual(march.noteRows.first?.note, "Da conservare")
        XCTAssertNotNil(march.noteRows.first?.reported)
        XCTAssertEqual(saved.preferences.reportProjectIDs, Set(saved.backupProjects.filter { $0.familyID == current.id }.map(\.id)))
        XCTAssertEqual(saved.backupProjects.flatMap(\.noteRows).count, 5)
        let token = try XCTUnwrap(pm.lastBatch)
        XCTAssertTrue(pm.undoBatch(token))
        XCTAssertEqual(open().library, original)
        XCTAssertFalse(pm.undoBatch(token))
    }

    func testMergeNeverSilentlyRemovesDuplicatesAndDetectsExistingRowsAcrossMidnight() throws {
        let source = row("01/01/26", "00:00-01:30")
        let a = Project(name: "A", noteRows: [source])
        let b = Project(name: "B", noteRows: [source])
        let current = Project(name: "Dest", noteRows: [row("31/12/25", "23:00-25:29")])
        let pm = install([current], past: [a, b])
        let now = day(2026, 1, 15)
        var choice = MergeChoice(sources: [a.id], target: current.id)
        let review = MergeReview(choice, in: pm.library, now: now)
        XCTAssertEqual(review.months.first?.conflictIDs, [key(a, source)])
        choice.sources.insert(b.id)
        XCTAssertFalse(pm.unite(choice, comparedTo: pm.library, now: now))
        choice.confirmed = [NoteMonth(now)]
        XCTAssertTrue(pm.unite(choice, comparedTo: pm.library, now: now))
        XCTAssertEqual(pm.projects.first?.totalProjectMinutes, 329)
        XCTAssertEqual(Set(pm.projects[0].noteRows.map(\.id)).count, 3)
        XCTAssertEqual(pm.projects[0].noteRows.filter { $0.orari == source.orari }.count, 2)
        XCTAssertTrue(pm.backupProjects.isEmpty)
        XCTAssertEqual(open().library, pm.library)
    }

    func testMergeMissingYearCanBeFixedOrSkippedWithoutTouchingOtherRows() throws {
        let now = day(2026, 12, 10)
        let a = Project(name: "Impreciso", noteRows: [row("28/2"), row("31/2/26"), row("2/3/26")])
        let pm = install([], past: [a])
        var choice = MergeChoice(sources: [a.id], name: "  Progetto nuovo ")
        let original = pm.library
        XCTAssertFalse(pm.unite(choice, comparedTo: original, now: now))
        choice.corrections[key(a, a.noteRows[0])] = day(2024, 2, 29)
        choice.excluded = [key(a, a.noteRows[1])]
        let review = MergeReview(choice, in: original, now: now)
        XCTAssertTrue(review.ready)
        XCTAssertEqual(review.selectedCount, 2)
        XCTAssertEqual(review.months.map(\.id.id), [202402, 202603])
        XCTAssertEqual(pm.library, original)
        XCTAssertTrue(pm.unite(choice, comparedTo: original, now: now))
        XCTAssertEqual(pm.library.item(a.id)?.noteRows, [a.noteRows[1]])
        let linked = pm.backupProjects.filter { $0.projectName == "Progetto nuovo" }
        XCTAssertEqual(linked.count, 2)
        XCTAssertEqual(Set(linked.map(\.familyID)).count, 1)
        XCTAssertEqual(linked[0].noteRows[0].date, day(2024, 2, 29))
        XCTAssertEqual(try ProjectLibrary.importFile(pm.getExportURL(directory: root)), pm.library)
        XCTAssertEqual(pm.projects.count, 0)
        XCTAssertEqual(MergeReview.targets(pm.library, label: nil, excluding: [a.id]).count, 1)
    }

    func testMergeWithExistingMonthRequiresApprovalEvenWithoutOverlap() {
        let p = Project(name: "P")
        let past = sheet(p, 2026, 2, [row("7/2/26", "09:00-10:00")])
        let touching = Project(name: "P2", noteRows: [row("7/2/26", "10:00-10:30")])
        let pm = install([p], past: [past, touching])
        let now = day(2026, 12, 12)
        var choice = MergeChoice(sources: [touching.id], target: p.id)
        let review = MergeReview(choice, in: pm.library, now: now)
        XCTAssertFalse(review.ready)
        XCTAssertTrue(review.months[0].conflictIDs.isEmpty)
        XCTAssertEqual(review.months[0].minutes, 90)
        choice.confirmed = [NoteMonth(day(2026, 2, 1))]
        XCTAssertTrue(pm.unite(choice, comparedTo: pm.library, now: now))
        XCTAssertEqual(pm.backupProjects.map(\.id), [past.id])
        XCTAssertEqual(pm.backupProjects[0].totalProjectMinutes, 90)
    }

    func testMergeCannotOverwriteLaterChangesOrPartiallyCommitOnFailure() throws {
        let pm = install([Project(name: "Film")], past: [Project(name: "A", noteRows: [row("12/3/26"), row("2/8/26")])])
        let now = day(2026, 12, 15)
        let original = pm.library
        let choice = MergeChoice(sources: [pm.backupProjects[0].id], target: pm.projects[0].id)
        XCTAssertTrue(pm.update(pm.projects[0]) { $0.name = "Nuovo" })
        let latest = pm.library
        XCTAssertFalse(pm.unite(choice, comparedTo: original, now: now))
        try blockCommit()
        XCTAssertFalse(pm.unite(choice, comparedTo: latest, now: now))
        XCTAssertEqual(pm.library, latest)
        XCTAssertEqual(open().library, latest)
        XCTAssertNil(pm.lastBatch)
    }

    // MARK: - Inserimenti a memoria

    func testMemoryIntelligentSplitUsesHiddenProjectsAndOnlyOneReportRow() throws {
        let a = Project(name: "Film")
        let label = ProjectLabel(title: "Nascosta", color: "#222222")
        let b = Project(name: "Beta", noteRows: [row("2/12/26"), row("2/12", "07:00-14:00")], labelID: label.id)
        let pm = install([a], past: [b], labels: [label])
        pm.setPreference(\.hiddenBackupLabelIDs, [label.id])
        pm.setPreference(\.pastMonthsVisible, false)
        let now = day(2026, 12, 10), date = day(2026, 12, 2)
        let request = MemoryRequest(from: date, to: date, minutes: 275, band: .morning)
        let plan = MemoryPlan(request, index: pm.memoryIndex(for: a), now: now)
        XCTAssertEqual(plan.days.first?.token, "07:25-09:00 10:00-13:00")
        XCTAssertEqual(plan.overlap, 0)
        XCTAssertTrue(pm.recordMemory(plan, for: a, now: now))
        let rows = pm.projects[0].noteRows
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows[0].displayedTimes.hasPrefix("≈ "))
        XCTAssertFalse(rows[0].orari.contains("≈"))
        XCTAssertEqual(rows[0].totalMinutes, 275)
        let report = ReportRow.collect(current: pm.projects, past: [])
        XCTAssertEqual(report.count, 1)
        XCTAssertEqual(report[0].status, .pending)
        let index = HoursIndex(projects: pm.library.allProjects)
        let daily = index.report(for: date, now: now)
        XCTAssertTrue(daily.hasRecalledTimes)
        XCTAssertEqual(daily.covered, 335)
        XCTAssertEqual(daily.registered, 335)
        XCTAssertEqual(index.issues.count, 1)
        XCTAssertEqual(try ProjectLibrary.importFile(pm.getExportURL(directory: root)), pm.library)
        XCTAssertTrue(try String(contentsOf: pm.getCSVExportURL(directory: root), encoding: .utf8).contains("≈ 07:25-09:00 ≈ 10:00-13:00"))
        XCTAssertTrue(pm.setReported(report, reported: true))
        var changed = rows[0]
        changed.note = "Correzione"
        XCTAssertEqual(changed.recalled, true)
        changed.orari = "08:00-12:35"
        XCTAssertNil(changed.recalled)
        XCTAssertEqual(changed.totalMinutes, 275)
    }

    func testMemoryEveningNightAndTodayNeverInventFutureIntervals() {
        let date = day(2026, 12, 2), now = day(2026, 12, 5)
        let index = MemoryIndex(projects: [], family: UUID())
        var request = MemoryRequest(from: date, to: date, minutes: 275, band: .evening)
        func plan(_ at: Date) -> MemoryPlan { MemoryPlan(request, index: index, now: at) }
        XCTAssertEqual(plan(now).inserted.first?.token, "19:00-23:35")
        request.minutes = 360
        XCTAssertEqual(plan(now).inserted.first?.token, "18:00-24:00")
        request.minutes = 275
        request.band = .night
        XCTAssertEqual(plan(now).inserted.first?.token, "23:00-27:35")
        XCTAssertNotNil(plan(day(2026, 12, 3, 1)).error)
        request.minutes = 90
        XCTAssertEqual(plan(day(2026, 12, 3, 1)).inserted.first?.token, "23:00-24:30")
        request.band = .evening
        XCTAssertNotNil(plan(day(2026, 12, 2, 10)).error)
        request.band = .morning
        XCTAssertEqual(plan(day(2026, 12, 2, 9)).inserted.first?.token, "07:30-09:00")
        request.from = day(2026, 12, 7)
        request.to = request.from
        XCTAssertNotNil(plan(now).error)
    }

    func testMemoryConfirmationForOverlapAndProvisionalTimer() throws {
        let date = day(2026, 11, 12), now = day(2026, 11, 13, 14)
        let p = Project(name: "P")
        let busy = Project(name: "B", noteRows: [row("12/11/26", "09:00-10:00"), row("12/11/26", "09:45-10:15")])
        let pm = install([p, busy])
        let request = MemoryRequest(from: date, to: date, minutes: 360, band: .morning)
        let plan = MemoryPlan(request, index: pm.memoryIndex(for: p), now: now)
        XCTAssertEqual(plan.overlap, 75)
        XCTAssertEqual(plan.inserted.first?.token, "07:00-13:00")
        XCTAssertEqual(plan.inserted.first?.conflicts.count, 2)
        XCTAssertFalse(pm.recordMemory(plan, for: p, now: now))
        XCTAssertEqual(pm.projects[0], p)
        XCTAssertTrue(pm.recordMemory(plan, for: p, allowOverlap: true, now: now))
        XCTAssertFalse(pm.recordMemory(plan, for: p, allowOverlap: true, now: now))
        let daily = HoursIndex(projects: open().projects).report(for: date, now: now)
        XCTAssertEqual(daily.registered, 450)
        XCTAssertEqual(daily.covered, 360)
        XCTAssertTrue(daily.entries.allSatisfy(\.overlaps))
        let live = Project(name: "Studio", noteRows: [row("11/11/26", "21:35-")])
        let unclosed = MemoryIndex(projects: [live], family: p.id)
        XCTAssertEqual(MemoryPlan(request, index: unclosed, now: now).overlap, 360)
    }

    func testMemoryMonthTransitionExactBalanceAndGroupedUndo() throws {
        let start = day(2026, 11, 30), middle = day(2026, 12, 1), end = day(2026, 12, 2)
        let now = day(2026, 12, 10)
        let p = Project(name: "Film", noteRows: [row("1/12/26", "14:00-16:00")])
        let november = sheet(p, 2026, 11, [row("17/11/26")])
        let pm = install([p], past: [november])
        let before = pm.library
        let request = MemoryRequest(from: start, to: end, minutes: 1235, band: .evening)
        let plan = MemoryPlan(request, index: pm.memoryIndex(for: p), now: now)
        XCTAssertNil(plan.error)
        XCTAssertEqual(plan.total, 1235)
        XCTAssertEqual(plan.added, 1115)
        XCTAssertEqual(plan.days.map(\.addition), [410, 290, 415])
        XCTAssertEqual(plan.days[1].date, middle)
        XCTAssertEqual(plan.byMonth.map(\.1), [410, 705])
        XCTAssertTrue(pm.recordMemory(plan, for: p, now: now))
        XCTAssertEqual(pm.backupProjects.map(\.id), [november.id])
        XCTAssertEqual(pm.backupProjects[0].totalProjectMinutes, 470)
        XCTAssertEqual(pm.projects[0].totalProjectMinutes, 825)
        XCTAssertEqual(open().library, pm.library)
        let token = try XCTUnwrap(pm.lastBatch)
        XCTAssertTrue(pm.undoBatch(token))
        XCTAssertEqual(pm.library, before)
        XCTAssertEqual(open().library, before)
        XCTAssertNil(pm.lastBatch)
    }

    func testMemoryExclusionsFixedTotalAndExtraMinutes() {
        let fri = day(2026, 12, 4), mon = day(2026, 12, 7), tue = day(2026, 12, 8)
        let p = Project(name: "Ora", noteRows: [row("7/12/26", "10:00-12:00"), row("5/12/26", "12:00-13:00")])
        let index = MemoryIndex(projects: [p], family: p.id)
        var r = MemoryRequest(from: fri, to: tue, minutes: 777, band: .afternoon, weekdaysOnly: true)
        func plan() -> MemoryPlan { MemoryPlan(r, index: index, now: day(2026, 12, 15)) }
        XCTAssertEqual(plan().days.map(\.date), [fri, mon, tue])
        XCTAssertEqual(plan().added, 597)
        r.pinned[mon] = 221
        r.excluded.insert(tue)
        XCTAssertEqual(plan().days.map(\.addition), [496, 101, 0])
        XCTAssertEqual(plan().days[1].total, 221)
        r.includeExisting = false
        XCTAssertEqual(plan().added, 777)
        XCTAssertEqual(plan().total, 957)
        r.pinned[mon] = 100
        XCTAssertNotNil(plan().error)
        r.pinned[mon] = 1500
        XCTAssertNotNil(plan().error)
        r.pinned.removeAll()
        r.excluded = [fri, mon, tue]
        XCTAssertNotNil(plan().error)
        r.excluded.removeAll()
        r.minutes = 0
        XCTAssertNotNil(plan().error)
        r.minutes = 120
        r.includeExisting = true
        XCTAssertNotNil(plan().error)
    }

    func testMemoryRebalancesBeforeOverlappingAndChecksCrossYearNight() {
        let a = Project(name: "A")
        let b = Project(name: "B", noteRows: [row("31/12/25", "07:00-13:00"), row("1/1/26", "01:00-03:00")])
        let now = day(2026, 1, 7)
        let pm = install([a, b])
        let start = day(2025, 12, 31)
        var request = MemoryRequest(from: start, to: day(2026, 1, 1), minutes: 360, band: .morning)
        let balanced = MemoryPlan(request, index: pm.memoryIndex(for: a), now: now)
        XCTAssertEqual(balanced.overlap, 0)
        XCTAssertEqual(balanced.days.map(\.addition), [0, 360])
        request.minutes = 420
        request.band = .night
        request.to = start
        let night = MemoryPlan(request, index: pm.memoryIndex(for: a), now: now)
        XCTAssertEqual(night.overlap, 60)
        XCTAssertTrue(pm.recordMemory(night, for: a, allowOverlap: true, now: now))
        XCTAssertEqual(pm.backupProjects.first?.archiveYear, 2025)
        XCTAssertEqual(pm.backupProjects.first?.noteRows.first?.date, start)
        let index = HoursIndex(projects: pm.library.allProjects)
        XCTAssertEqual(index.projectTotals(from: start, to: start)[a.id], 420)
        XCTAssertNil(index.projectTotals(from: day(2026, 1, 1), to: now)[a.id])
    }

    func testMemoryPreservesRunningPunchAndConsolidatesOnStop() throws {
        let pm = open()
        XCTAssertTrue(pm.addProject(name: "Studio"))
        let now = day(2026, 12, 12, 16)
        XCTAssertTrue(pm.tapTimer(now: now))
        let p = try XCTUnwrap(pm.currentProject)
        let before = try XCTUnwrap(pm.activeTimers(now: now).first)
        let r = MemoryRequest(from: now, to: now, minutes: 120, band: .morning)
        let plan = MemoryPlan(r, index: pm.memoryIndex(for: p), now: now)
        XCTAssertTrue(pm.recordMemory(plan, for: p, now: now))
        XCTAssertEqual(pm.activeTimers(now: now).first?.id, before.id)
        XCTAssertTrue(pm.tapTimer(now: now.addingTimeInterval(3600)))
        XCTAssertEqual(pm.projects[0].noteRows.map(\.orari), ["08:00-10:00 16:00-17:00"])
        XCTAssertTrue(pm.activeTimers(now: now.addingTimeInterval(3600)).isEmpty)
        XCTAssertEqual(open().projects[0].noteRows.first?.displayedTimes, "≈ 08:00-10:00 16:00-17:00")
        XCTAssertFalse(pm.undoBatch(try XCTUnwrap(pm.lastBatch)))
        XCTAssertEqual(pm.projects[0].totalProjectMinutes, 180)
    }

    func testMemoryIsAtomicAcrossYearsAndRejectsChangedStore() throws {
        let now = day(2026, 3, 12), p = Project(name: "Video")
        let pm = install([p])
        let r = MemoryRequest(from: day(2025, 12, 30), to: day(2026, 1, 2), minutes: 805, band: .evening)
        let original = pm.library
        let plan = MemoryPlan(r, index: pm.memoryIndex(for: p), now: now)
        XCTAssertEqual(plan.days.map(\.addition), [200, 200, 200, 205])
        let otherWindow = open()
        XCTAssertTrue(pm.recordMemory(plan, for: p, now: now))
        XCTAssertEqual(pm.backupProjects.compactMap(\.period).map(\.id), [202512, 202601])
        let stale = MemoryPlan(r, index: otherWindow.memoryIndex(for: p), now: now)
        XCTAssertFalse(otherWindow.recordMemory(stale, for: p, now: now))
        XCTAssertEqual(otherWindow.library, original)
        XCTAssertEqual(open().library, pm.library)
        XCTAssertTrue(pm.undoBatch(try XCTUnwrap(pm.lastBatch)))
        let latest = MemoryPlan(r, index: pm.memoryIndex(for: p), now: now)
        try blockCommit()
        XCTAssertFalse(pm.recordMemory(latest, for: p, now: now))
        XCTAssertEqual(open().library, original)
    }

    func testMemoryMinuteConservationOverBandsRemaindersAndClockChanges() {
        let start = day(2026, 3, 26), now = day(2026, 4, 10)
        let p = Project(name: "A", noteRows: [row("29/3/26", "12:00-13:15")])
        let b = Project(name: "B", noteRows: [row("26/3/26", "09:00-10:45 12:00-13:15"),
                                              row("27/3/26", "21:00-25:00"), row("30/3/26", "14:00-18:00")])
        let index = MemoryIndex(projects: [p, b], family: p.id)
        for band in MemoryBand.allCases {
            for length in [1, 2, 6, 7] {
                let end = NoteDay.calendar.date(byAdding: .day, value: length - 1, to: start)!
                for minutes in [1, 3, 4, 5, 61, 102, 274, 361, 779, 1320, 1440, 1440 * length] {
                    let r = MemoryRequest(from: start, to: end, minutes: minutes, band: band, includeExisting: false)
                    let plan = MemoryPlan(r, index: index, now: now)
                    XCTAssertNil(plan.error, "\(band), \(length), \(minutes): \(plan.error ?? "")")
                    XCTAssertEqual(plan.added, minutes)
                    XCTAssertEqual(plan.inserted.reduce(0) { $0 + $1.newRow.totalMinutes }, minutes)
                    XCTAssertEqual(plan.byMonth.map(\.1).reduce(0, +), minutes)
                    for day in plan.inserted {
                        XCTAssertEqual(day.slots, TimeBlock.union(day.slots))
                        XCTAssertEqual(day.addition, day.slots.reduce(0) { $0 + $1.length })
                        XCTAssertTrue(day.slots.allSatisfy { $0.start >= 0 && $0.end <= 1860 })
                    }
                }
            }
        }
    }

    func testYearRepairIsExplicitAndChecksLeapDays() {
        XCTAssertNil(NoteDay.completingYear("29/02", with: 2025))
        XCTAssertNil(NoteDay.completingYear("31/04", with: 2024))
        XCTAssertEqual(NoteDay.completingYear("Giovedì 29/02/", with: 2024), day(2024, 2, 29))
        XCTAssertEqual(NoteDay.completingYear(" 1/7 ", with: 2025), day(2025, 7, 1))
        XCTAssertNil(NoteDay.completingYear("1/7/24", with: 2025))
        XCTAssertNil(NoteDay.completingYear("1/7", with: 1999))
    }

    func testLeaveInPlacePreservesLegacyTitleAndIdentity() throws {
        let old = Project(name: "Film Aurora Marzo 26", noteRows: [row("24/03/26")])
        let pm = install([], past: [old])
        let original = try XCTUnwrap(pm.library.item(old.id))
        var corrected = original.noteRows[0]
        corrected.giorno = "24/04/26"
        XCTAssertTrue(pm.saveRows([corrected], for: original, moves: [corrected.id: false], now: day(2026, 6, 3)))
        let reread = open()
        XCTAssertTrue(reread.projects.isEmpty)
        XCTAssertEqual(reread.backupProjects.count, 1)
        let saved = try XCTUnwrap(reread.library.item(old.id))
        XCTAssertEqual(saved.projectName, original.projectName)
        XCTAssertEqual(saved.familyID, original.familyID)
        XCTAssertNil(saved.archiveMonth)
        XCTAssertEqual(saved.noteRows.first?.keepInPlace, true)
        XCTAssertEqual(saved.noteRows.first?.date, day(2026, 4, 24))
        XCTAssertEqual(try ProjectLibrary.importFile(pm.getExportURL(directory: root)), pm.library)
    }

    func testPartialMergeAcrossYearsKeepsBackupConsistentAndRestoresSelection() throws {
        let project = Project(name: "Aurora")
        let old = Project(name: "Montaggio", noteRows: [row("31/12/25"), row("1/1/26")])
        let selected = Project(name: "Riprese", noteRows: [row("8/2/26")])
        let pm = install([project], past: [old, selected])
        pm.select(selected)
        let original = pm.library
        XCTAssertNil(original.item(old.id)?.archiveYear)
        let choice = MergeChoice(sources: [old.id, selected.id], target: project.id,
                                 excluded: [key(old, old.noteRows[0])])
        XCTAssertTrue(pm.unite(choice, comparedTo: original, now: day(2026, 5, 3)))
        XCTAssertEqual(pm.library.item(old.id)?.archiveYear, 2025)
        XCTAssertNil(pm.library.item(selected.id))
        XCTAssertNotEqual(pm.currentID, selected.id)
        XCTAssertEqual(try ProjectLibrary.importFile(pm.getExportURL(directory: root)), pm.library)
        XCTAssertEqual(open().library, pm.library)
        XCTAssertTrue(pm.undoBatch(try XCTUnwrap(pm.lastBatch)))
        XCTAssertEqual(pm.library, original)
        XCTAssertEqual(open().currentID, selected.id)
    }

    func testMergeIntoTodayDoesNotMaskTheRunningTimer() throws {
        let active = Project(name: "Aurora", noteRows: [row("9/5/26", "11:00-")])
        let incoming = Project(name: "Scena", noteRows: [row("9/5/26")])
        let pm = install([active], past: [incoming])
        let now = day(2026, 5, 9, 12)
        let choice = MergeChoice(sources: [incoming.id], target: active.id, confirmed: [NoteMonth(now)])
        XCTAssertTrue(pm.unite(choice, comparedTo: pm.library, now: now))
        XCTAssertEqual(pm.activeTimers(now: now).count, 1)
        XCTAssertTrue(pm.tapTimer(now: now))
        XCTAssertTrue(pm.activeTimers(now: now).isEmpty)
        XCTAssertEqual(pm.currentProject?.noteRows.map(\.orari), ["09:00-10:00 11:00-12:00"])
        XCTAssertEqual(open().currentProject?.totalProjectMinutes, 120)
    }

    func testMemoryBeforeFirstPunchAndRolloverShareOneMonth() throws {
        let project = Project(name: "Montaggio", noteRows: [row("28/2/26")])
        let pm = install([project])
        let now = day(2026, 3, 5, 11)
        let when = day(2026, 2, 27)
        let request = MemoryRequest(from: when, to: when, minutes: 125, band: .evening)
        let plan = MemoryPlan(request, index: pm.memoryIndex(for: project), now: now)
        XCTAssertTrue(pm.recordMemory(plan, for: project, now: now))
        let archive = try XCTUnwrap(pm.backupProjects.first)
        XCTAssertEqual(archive.totalProjectMinutes, 125)
        XCTAssertEqual(ProjectHistory(project, in: pm.library).pages.map(\.minutes), [185])
        XCTAssertTrue(pm.tapTimer(now: now))
        let reread = open()
        XCTAssertEqual(reread.backupProjects.map(\.id), [archive.id])
        XCTAssertEqual(reread.backupProjects.first?.noteRows.map(\.totalMinutes), [125, 60])
        XCTAssertEqual(reread.projects.first?.noteRows.map(\.orari), ["11:00-"])
        XCTAssertEqual(ProjectHistory(project, in: reread.library).totals[2026], 185)
    }

    func testNamesDisambiguateOnlyIndependentProjectsWithinOneLabel() {
        let label = ProjectLabel(title: "Foto", color: "#123456")
        let first = Project(name: "Aurora", labelID: label.id)
        let second = Project(name: "Aurora", labelID: label.id)
        let other = Project(name: "Aurora")
        let old = sheet(first, 2025, 5, [row("01/05/25")])
        let list = [first, second, other, old]
        let names = Project.choiceNames(in: list)
        XCTAssertEqual(names, [first.id: "Aurora · 1", second.id: "Aurora · 2"])
        XCTAssertTrue(Project.choiceNames(in: [first, other, old]).isEmpty)
        let index = HoursIndex(projects: list)
        XCTAssertEqual(index.groups.count, 3)
        XCTAssertEqual(index.groups.first(where: { $0.id == first.id })?.name, names[first.id])
        XCTAssertEqual(index.groups.first(where: { $0.id == other.id })?.name, "Aurora")
        XCTAssertEqual(list.map(\.projectName), Array(repeating: "Aurora", count: 4))
    }

    func testMovingTwoRowsToTheSameDateKeepsTheirDecisionsIndependent() throws {
        let original = Project(name: "Film Aurora", noteRows: [row("2/3/26"), row("4/3/26", "11:00-14:00")])
        let pm = install([original])
        let now = day(2026, 3, 27, 16)
        var rows = original.noteRows
        rows[0].giorno = "27/4/26"
        rows[1].giorno = "27/4/26"
        rows[1].note = "Audio"
        let moves = pm.library.proposedMoves(rows, from: original, now: now)
        XCTAssertEqual(moves.map(\.destination), Array(repeating: "Film Aurora - Aprile 2026", count: 2))
        XCTAssertEqual(moves.map(\.id), rows.map(\.id))
        XCTAssertTrue(moves.first?.details.contains("09:00-10:00") == true)
        XCTAssertTrue(moves.last?.details.contains("Audio") == true)
        XCTAssertTrue(pm.saveRows(rows, for: original, moves: [rows[0].id: false, rows[1].id: true], now: now))
        XCTAssertTrue(pm.tapTimer(now: day(2026, 5, 1, 9)))
        let reread = open()
        XCTAssertEqual(reread.backupProjects.count, 1)
        XCTAssertEqual(reread.backupProjects.first?.noteRows, [rows[1]])
        XCTAssertEqual(reread.currentProject?.noteRows.first?.keepInPlace, true)
        XCTAssertEqual(ProjectHistory(original, in: reread.library).totals[2026], 240)
    }

    // MARK: - Date e intervalli della stessa nota

    func testSaveConsolidatesDatesWithoutLosingNotesEstimatesDuplicatesOrTotals() throws {
        let p = Project(name: "Riprese")
        let pm = install([p])
        let morning = NoteRow(giorno: "Martedì 2/6/2026", orari: "09:00-10:75", note: "Cliente 1")
        var estimate = NoteRow(giorno: "02/06/26", orari: "18:00-19:00 08:00-09:00", note: "Cliente 2")
        estimate.recalled = true
        let overnight = row("2/6/26", "23:00-25:29")
        let duplicate = row("02/06/26", "09:00-10:75")
        let otherDay = row("3/6/26")
        let edited = [otherDay, morning, estimate, overnight, duplicate]
        let now = day(2026, 6, 5)
        XCTAssertTrue(pm.saveRows(edited, for: p, now: now))
        let actual = try XCTUnwrap(open().currentProject)
        XCTAssertEqual(actual.noteRows.count, 2)
        XCTAssertEqual(actual.noteRows.last, otherDay)
        let merged = actual.noteRows[0]
        XCTAssertEqual(merged.id, morning.id)
        XCTAssertEqual(merged.giorno, morning.giorno)
        XCTAssertEqual(merged.note, "Cliente 1\nCliente 2")
        XCTAssertEqual(merged.displayedTimes, "≈ 08:00-09:00 09:00-10:75 09:00-10:75 ≈ 18:00-19:00 23:00-25:29")
        XCTAssertEqual(merged.recalledPositions, [0, 3])
        XCTAssertNil(merged.recalled)
        XCTAssertEqual(merged.totalMinutes, 539)
        XCTAssertEqual(actual.totalProjectMinutes, edited.map(\.totalMinutes).reduce(0, +))
        let daily = HoursIndex(projects: [actual]).report(for: day(2026, 6, 2), now: now)
        XCTAssertEqual(daily.entries.map(\.interval.recalled), [true, false, false, true, false])
        XCTAssertEqual(daily.registered, 539)
        XCTAssertEqual(daily.covered, 404)
        XCTAssertEqual(ReportRow.collect(current: [actual], past: []).count, 2)
        XCTAssertEqual(try ProjectLibrary.importFile(pm.getExportURL(directory: root)), pm.library)
        XCTAssertTrue(try String(contentsOf: pm.getCSVExportURL(directory: root), encoding: .utf8).contains(merged.displayedTimes))
        XCTAssertTrue(pm.saveRows(actual.noteRows, for: actual, now: now))
        XCTAssertEqual(open().projects, [actual])
    }

    func testEstimateMovesWithTheTokenWhileUnchangedTokensKeepTheirOrigin() throws {
        var row = row("12/2/26", "08:00-09:00 15:00-16:00")
        row.recalled = true
        let oldData = try JSONEncoder().encode(row)
        XCTAssertFalse(String(decoding: oldData, as: UTF8.self).contains("recalledPositions"))
        row = try JSONDecoder().decode(NoteRow.self, from: oldData)
        row.orari = "15:00-16:00 11:30-13:00 08:00-09:00"
        XCTAssertEqual(row.displayedTimes, "≈ 15:00-16:00 11:30-13:00 ≈ 08:00-09:00")
        let sorted = try XCTUnwrap(NoteDay.consolidated([row]).first)
        XCTAssertEqual(sorted.displayedTimes, "≈ 08:00-09:00 11:30-13:00 ≈ 15:00-16:00")
        row = sorted
        row.orari = "08:00-09:15 11:30-13:00 15:00-16:00"
        XCTAssertEqual(row.displayedTimes, "08:00-09:15 11:30-13:00 ≈ 15:00-16:00")
        row.orari = "08:00-09:15\t15:00-16:00"
        XCTAssertEqual(row.recalledPositions, [1])
        row.orari = "08:00-09:15 15:00-17:00"
        XCTAssertNil(row.recalled)
        XCTAssertNil(row.recalledPositions)
        XCTAssertEqual(row.displayedTimes, row.orari)
    }

    func testConsolidationDoesNotTouchUnparseableRowsOrUnrelatedDates() {
        let incomplete = row("3/6/26", "09:00-10:00 ???")
        let backwards = row("3/6/26", "12:00-11:00")
        let missing = row("3/6", "11:00-11:05")
        let invalid = row("31/02/26")
        let blank = row("", "")
        let manual = row("03/06/26", "13:00-14:00")
        let live = row("3/6/26", "15:00-")
        let other = [row("04/06/26", "11:00-12:00"), row("04/06/26")]
        let existing = [incomplete, backwards, missing, missing, invalid, blank, live] + other
        var annotation = NoteRow(giorno: "3/6/26", orari: "", note: "Da rileggere")
        annotation.keepInPlace = true
        let input = existing + [manual, row("3/6/2026", "09:00-10:75"), annotation]
        let output = NoteDay.consolidated(input, on: [day(2026, 6, 3)])
        XCTAssertEqual(Array(output.dropLast()), existing)
        XCTAssertEqual(output.last?.orari, "09:00-10:75 13:00-14:00")
        XCTAssertEqual(output.last?.note, "Da rileggere")
        XCTAssertEqual(output.last?.keepInPlace, true)
        XCTAssertEqual(output.last?.id, manual.id)
    }

    func testConsolidationRetainsReportedOnlyIfAllIntervalsWereReported() throws {
        let date = day(2026, 3, 5)
        var a = row("05/03/26", "15:00-16:00")
        var b = row("5/3/26", "11:00-11:30")
        func status() -> ReportRow.Status? {
            let item = Project(name: "Film", noteRows: NoteDay.consolidated([a, b]))
            XCTAssertEqual(item.noteRows.count, 1)
            return ReportRow.collect(current: [item], past: []).first?.status
        }
        XCTAssertEqual(status(), .pending)
        a.reported = ReportStamp(day: date, segments: a.segments)
        XCTAssertEqual(status(), .review)
        b.reported = ReportStamp(day: date, segments: b.segments)
        XCTAssertEqual(status(), .reported)
        a.note = "Sola annotazione"
        XCTAssertEqual(status(), .reported)
        b.orari = "11:00-12:00"
        XCTAssertEqual(status(), .review)
        a.reported = nil
        XCTAssertEqual(status(), .review)
    }

    func testDirectMemoryOnlyChangesTheSelectedDayAndRestoresItWithUndo() throws {
        let now = day(2026, 2, 28, 17)
        let date = day(2026, 2, 12)
        let exact = row("12/02/26", "12:00-13:00")
        let other = [row("11/02/26"), row("11/02/26", "17:00-18:00")]
        let a = Project(name: "Film", noteRows: other + [exact])
        let b = Project(name: "Film", noteRows: [row("12/02/26", "19:00-20:00")])
        let pm = install([a, b])
        let before = pm.library
        let r = MemoryRequest(from: date, to: date, minutes: 120, band: .morning, includeExisting: false)
        let plan = MemoryPlan(r, index: pm.memoryIndex(for: a), now: now)
        XCTAssertTrue(pm.recordMemory(plan, for: a, now: now))
        XCTAssertEqual(pm.projects[0].noteRows.count, 3)
        XCTAssertEqual(pm.projects[0].noteRows.last?.displayedTimes, "≈ 08:00-10:00 12:00-13:00")
        XCTAssertEqual(pm.projects[0].noteRows.last?.id, exact.id)
        XCTAssertEqual(Array(pm.projects[0].noteRows.dropLast()), other)
        XCTAssertEqual(pm.projects[1], b)
        XCTAssertTrue(pm.undoBatch(try XCTUnwrap(pm.lastBatch)))
        XCTAssertEqual(open().library, before)
    }

    func testStagedMemoryIncludesUnsavedTimesAndRoutesAcrossYearsInOneCommit() throws {
        let now = day(2026, 1, 4)
        let from = day(2025, 12, 31), to = day(2026, 1, 1)
        let project = Project(name: "Teatro")
        let past = sheet(project, 2025, 12, [row("31/12/25", "18:00-19:00")])
        let pm = install([project], past: [past])
        let original = pm.library
        let manual = row("1/1/26", "08:00-09:00")
        let request = MemoryRequest(from: from, to: to, minutes: 240, band: .morning)
        let draftIndex = pm.memoryIndex(for: project, draftRows: [manual])
        let plan = MemoryPlan(request, index: draftIndex, now: now)
        XCTAssertEqual(plan.existing, 120)
        XCTAssertEqual(plan.added, 120)
        XCTAssertEqual(plan.inserted.map(\.token), ["08:00-09:00", "07:00-08:00"])
        XCTAssertThrowsError(try pm.checkMemory(plan, for: project, draftRows: [], allowOverlap: false, now: now))
        try pm.checkMemory(plan, for: project, draftRows: [manual], allowOverlap: false, now: now)
        let inserted = plan.inserted.map(\.newRow)
        let draft = [manual] + inserted
        let staged = Dictionary(uniqueKeysWithValues: inserted.map { ($0.id, $0.date!) })
        XCTAssertNotNil(pm.library.proposedMoves(draft, from: project, now: now).first)
        XCTAssertTrue(pm.library.proposedMoves(draft, from: project, staged: staged, now: now).isEmpty)
        XCTAssertEqual(pm.memoryIndex(for: project, draftRows: draft).minutes(to), 120)
        XCTAssertEqual(pm.library, original)
        XCTAssertEqual(open().library, original)
        XCTAssertTrue(pm.saveRows(draft, for: project, staged: staged, now: now))
        let reopened = open()
        XCTAssertEqual(reopened.backupProjects.count, 1)
        XCTAssertEqual(reopened.backupProjects[0].id, past.id)
        XCTAssertEqual(reopened.backupProjects[0].noteRows.map(\.displayedTimes), ["≈ 08:00-09:00 18:00-19:00"])
        XCTAssertEqual(reopened.projects[0].noteRows.map(\.displayedTimes), ["≈ 07:00-08:00 08:00-09:00"])
        XCTAssertEqual(ProjectHistory(project, in: reopened.library).totals, [2025: 120, 2026: 120])
    }

    func testTimerJumpTargetsTheActualHiddenNoteWithoutChangingFiltersOrStoppingAnything() throws {
        let hidden = ProjectLabel(title: "Privato", color: "#222222")
        let current = Project(name: "Quaderno", noteRows: [row("04/12/26", "11:00-")])
        let targetRow = row("04/12/25", "15:00-")
        let archived = Project(name: "Quaderno", noteRows: [targetRow], labelID: hidden.id,
                               archiveYear: 2025, archiveMonth: 12, seriesID: UUID())
        let other = sheet(current, 2024, 10, [row("01/10/24")])
        let pm = install([current], past: [other, archived], labels: [hidden])
        pm.setPreference(\.hiddenBackupLabelIDs, [hidden.id])
        pm.setPreference(\.selectedBackupYears, [2024])
        pm.setPreference(\.pastMonthsVisible, false)
        let before = pm.library
        let now = day(2026, 12, 4, 20)
        let target = try XCTUnwrap(pm.activeTimers(now: now).last)
        XCTAssertEqual(target.rowID, targetRow.id)
        XCTAssertTrue(pm.showTimerOnHome(target.id, now: now))
        XCTAssertEqual(pm.currentID, archived.id)
        let first = try XCTUnwrap(pm.timerFocus)
        XCTAssertEqual(first.rowID, targetRow.id)
        XCTAssertEqual(first.projectID, archived.id)
        XCTAssertEqual(pm.library, before)
        XCTAssertTrue(pm.navigationProjects(backup: true).isEmpty)
        XCTAssertEqual(pm.activeTimers(now: now).count, 2)
        XCTAssertTrue(pm.showTimerOnHome(target.id, now: now))
        XCTAssertNotEqual(pm.timerFocus?.token, first.token)
        pm.returnToCurrent()
        XCTAssertNil(pm.timerFocus)
        XCTAssertTrue(pm.stopTimer(target.id, now: now, confirmLong: true))
        XCTAssertFalse(pm.showTimerOnHome(target.id, now: now))
        XCTAssertEqual(pm.currentID, current.id)
        XCTAssertEqual(pm.activeTimers(now: now).count, 1)
    }

    func testNamesakeArchivesHaveAnExplicitReviewAfterRenameButNoAutomaticLink() throws {
        let label = ProjectLabel(title: "Lavoro", color: "#012345")
        let current = Project(name: "Film Auroa", labelID: label.id)
        let first = Project(name: "Errori", noteRows: [row("3/9/26")], labelID: label.id)
        let second = Project(name: "Da correggere", noteRows: [row("5/10/26")], labelID: label.id)
        let unrelated = Project(name: "Film Aurora", noteRows: [row("6/09/26")])
        let pm = install([current], past: [first, second, unrelated], labels: [label])
        let now = day(2026, 12, 8)
        let created = MergeChoice(sources: [first.id, second.id], name: "Film Aurora")
        XCTAssertTrue(pm.unite(created, comparedTo: pm.library, now: now))
        XCTAssertNil(pm.library.suggestedMerge(for: current))
        XCTAssertTrue(pm.library.hasNamesake(" film aurora ", label: label.id, excluding: current.id))
        XCTAssertFalse(pm.library.hasNamesake("Film Auroa", label: label.id, excluding: current.id))
        XCTAssertTrue(pm.update(current) { $0.name = "Film Aurora" })
        let renamed = try XCTUnwrap(pm.currentProject)
        let before = pm.library
        XCTAssertTrue(ProjectHistory(renamed, in: before).pages.isEmpty)
        let choice = try XCTUnwrap(before.suggestedMerge(for: renamed))
        XCTAssertEqual(choice.target, current.id)
        XCTAssertEqual(choice.sources.count, 2)
        XCTAssertFalse(choice.sources.contains(unrelated.id))
        XCTAssertTrue(MergeReview(choice, in: before, now: now).ready)
        XCTAssertEqual(open().library, before)
        XCTAssertTrue(pm.unite(choice, comparedTo: before, now: now))
        XCTAssertNil(pm.library.suggestedMerge(for: renamed))
        XCTAssertEqual(ProjectHistory(renamed, in: open().library).pages.map(\.id.id), [202609, 202610])
        XCTAssertEqual(pm.library.item(unrelated.id), before.item(unrelated.id))
        XCTAssertTrue(pm.undoBatch(try XCTUnwrap(pm.lastBatch)))
        XCTAssertEqual(open().library, before)
    }

    func testArchiveSuggestionExcludesOtherActiveProjectsAndChecksConflicts() throws {
        let a = Project(name: "Aurora", noteRows: [row("12/11/26")])
        let b = Project(name: "Aurora")
        let linkedToB = sheet(b, 2026, 10, [row("6/10/26")])
        let old = Project(name: "Aurora Novembre 26", noteRows: [row("12/11/26")])
        let other = Project(name: "Aurora 2", noteRows: [row("7/10/26")])
        let pm = install([a, b], past: [linkedToB, old, other])
        let choice = try XCTUnwrap(pm.library.suggestedMerge(for: a))
        XCTAssertEqual(choice.sources, [old.id])
        XCTAssertTrue(pm.library.hasNamesake("aurora", label: nil, excluding: b.id))
        let review = MergeReview(choice, in: pm.library, now: day(2026, 11, 20))
        XCTAssertFalse(review.ready)
        XCTAssertEqual(review.months.first?.conflictIDs.count, 1)
        XCTAssertEqual(ProjectHistory(old, in: pm.library).pages.first?.presentation.projectName, "Aurora")
        XCTAssertEqual(open().projects, [a, b])
    }

    func testMonthlyTitlesPreferenceRoundTripsWithoutChangingNamesFiltersOrOldBackups() throws {
        let p = Project(name: "Teatro")
        let old = sheet(p, 2025, 9, [row("3/9/25")])
        let pm = install([p], past: [old])
        XCTAssertNil(pm.preferences.fullMonthTitles)
        let before = try JSONEncoder().encode(pm.library)
        XCTAssertFalse(String(decoding: before, as: UTF8.self).contains("fullMonthTitles"))
        XCTAssertNil(try JSONDecoder().decode(ProjectLibrary.self, from: before).preferences.fullMonthTitles)
        pm.setPreference(\.fullMonthTitles, true)
        XCTAssertEqual(open().preferences.fullMonthTitles, true)
        XCTAssertEqual(try ProjectLibrary.importFile(pm.getExportURL(directory: root)), pm.library)
        XCTAssertEqual(pm.displayedBackupProjects(), [old])
        XCTAssertEqual(old.displayName, "Teatro - Settembre 2025")
        XCTAssertEqual(old.period?.abbreviated, "Set 25")
        XCTAssertEqual(old.period?.numeric, "09/25")
        XCTAssertTrue(old.matches("Settembre 2025"))
        pm.setPreference(\.fullMonthTitles, false)
        XCTAssertEqual(open().preferences.fullMonthTitles, false)
        XCTAssertEqual(pm.displayedBackupProjects(), [old])
    }

    func testTwoOpenTimersConsolidateOnlyAfterEachStopAndKeepIndependentActions() throws {
        let now = day(2026, 3, 5, 16)
        var a = row("5/3/26", "11:00-")
        a.timerStartedAt = day(2026, 3, 5, 11).addingTimeInterval(31)
        let b = row("5/3/26", "13:00-")
        var estimate = row("05/03/2026", "08:00-09:00")
        estimate.recalled = true
        let p = Project(name: "Set", noteRows: [a, b])
        let pm = install([p])
        let original = pm.activeTimers(now: now)
        XCTAssertEqual(original.count, 2)
        XCTAssertTrue(pm.saveRows([a, b, estimate], for: p, now: now))
        XCTAssertEqual(pm.activeTimers(now: now), original)
        XCTAssertTrue(pm.stopTimer(original[0].id, now: now))
        XCTAssertFalse(pm.stopTimer(original[0].id, now: now))
        XCTAssertEqual(open().activeTimers(now: now), [original[1]])
        XCTAssertTrue(pm.stopTimer(original[1].id, now: now))
        XCTAssertEqual(open().projects[0].noteRows.map(\.displayedTimes), ["≈ 08:00-09:00 11:00-16:00 13:00-16:00"])
        XCTAssertTrue(pm.activeTimers(now: now).isEmpty)
        XCTAssertEqual(pm.currentProject?.totalProjectMinutes, 540)
        XCTAssertTrue(pm.tapTimer(now: now))
        XCTAssertTrue(pm.tapTimer(now: now.addingTimeInterval(600)))
        XCTAssertEqual(open().projects[0].noteRows.map(\.displayedTimes), ["≈ 08:00-09:00 11:00-16:00 13:00-16:00 16:00-16:10"])
    }

    func testStagedSaveFailureAndConcurrentChangesCannotCommitPartOfTheDraft() throws {
        let p = Project(name: "Set", noteRows: [row("04/11/26", "10:00-")])
        let pm = install([p])
        let now = day(2026, 11, 4, 12)
        let request = MemoryRequest(from: day(2026, 10, 31), to: day(2026, 11, 1),
                                    minutes: 240, band: .evening)
        let plan = MemoryPlan(request, index: pm.memoryIndex(for: p), now: now)
        let added = plan.inserted.map(\.newRow)
        let dates = Dictionary(uniqueKeysWithValues: added.map { ($0.id, $0.date!) })
        XCTAssertEqual(added.count, 2)
        try pm.checkMemory(plan, for: p, draftRows: p.noteRows, allowOverlap: false, now: now)
        XCTAssertTrue(pm.stopTimer(try XCTUnwrap(pm.activeTimers(now: now).first?.id), now: now))
        let afterStop = pm.library
        XCTAssertThrowsError(try pm.checkMemory(plan, for: p, draftRows: p.noteRows, allowOverlap: false, now: now))
        XCTAssertFalse(pm.saveRows(p.noteRows + added, for: p, staged: dates, now: now))
        XCTAssertEqual(pm.library, afterStop)
        XCTAssertTrue(pm.backupProjects.isEmpty)
        let latest = try XCTUnwrap(pm.currentProject)
        try blockCommit()
        XCTAssertFalse(pm.saveRows(latest.noteRows + added, for: latest, staged: dates, now: now))
        XCTAssertEqual(pm.library, afterStop)
        XCTAssertEqual(open().library, afterStop)
    }

    func testChangingStagedDateStillAsksWhetherToTransfer() throws {
        let p = Project(name: "Viaggio")
        let pm = install([p])
        let now = day(2026, 12, 12)
        var estimate = row("10/10/26", "08:00-09:00")
        estimate.recalled = true
        let original = [estimate.id: day(2026, 10, 10)]
        XCTAssertTrue(pm.library.proposedMoves([estimate], from: p, staged: original, now: now).isEmpty)
        estimate.giorno = "11/11/26"
        let moves = pm.library.proposedMoves([estimate], from: p, staged: original, now: now)
        XCTAssertEqual(moves.map(\.destination), ["Viaggio - Novembre 2026"])
        XCTAssertTrue(pm.saveRows([estimate], for: p, moves: [estimate.id: false], staged: original, now: now))
        XCTAssertEqual(open().currentProject?.noteRows.first?.keepInPlace, true)
        XCTAssertTrue(pm.backupProjects.isEmpty)
    }

    func testMixedIdenticalIntervalsRemainDistinctOnEditReopenAndNewReport() throws {
        let exact = row("22/02/26")
        var estimate = row("22/02/26")
        estimate.recalled = true
        let p = Project(name: "Omonimi", noteRows: [exact])
        let pm = install([p])
        let now = day(2026, 2, 22, 16)
        XCTAssertTrue(pm.setReported(ReportRow.collect(current: pm.projects, past: []), reported: true))
        let marked = try XCTUnwrap(pm.currentProject)
        XCTAssertTrue(pm.saveRows(marked.noteRows + [estimate], for: marked, now: now))
        let merged = try XCTUnwrap(open().currentProject)
        let items = ReportRow.collect(current: [merged], past: [])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.status, .review)
        XCTAssertEqual(items.first?.minutes, 120)
        XCTAssertEqual(items.first?.row.displayedTimes, "09:00-10:00 ≈ 09:00-10:00")
        var changed = merged.noteRows[0]
        changed.orari = "08:30-09:00 09:00-10:00"
        XCTAssertEqual(changed.displayedTimes, "08:30-09:00 ≈ 09:00-10:00")
        XCTAssertTrue(pm.setReported(items, reported: true))
        XCTAssertEqual(ReportRow.collect(current: open().projects, past: []).first?.status, .reported)
    }

    func testOldTitlesUseAnAbbreviationOnlyWhenTheMonthWasPartOfTheName() {
        let legacy = Project(name: "Film - Settembre 2025")
        XCTAssertEqual(legacy.archiveSortName, "Film")
        XCTAssertEqual(legacy.titleMonth?.id, 202509)
        let onlyDates = Project(name: "Film", noteRows: [row("10/02/25")])
        XCTAssertNil(onlyDates.titleMonth)
        XCTAssertEqual(onlyDates.legacyPeriod?.id, 202502)
        XCTAssertEqual(legacy.displayName, "Film - Settembre 2025")
    }

    func test490BackupGroupsOnlyAfterSaveAndPreservesLegacyEstimatesAndReport() throws {
        let projectID = UUID(), labelID = UUID(), oldID = UUID()
        let raw = """
        {"projects":[{"id":"\(projectID)","name":"Audio","labelID":"\(labelID)","noteRows":[
          {"id":"\(UUID())","giorno":"3/12/26","orari":"16:00-17:00","note":"Consegna",
           "reported":{"day":20261203,"times":[960,1020]}},
          {"id":"\(UUID())","giorno":"Giovedì 03/12/26","orari":"12:00-12:15 08:00-09:00","note":"Mix",
           "recalled":true,"reported":{"day":20261203,"times":[720,735,480,540]}}]}],
         "backupProjects":[{"id":"\(oldID)","seriesID":"\(projectID)","name":"Audio","labelID":"\(labelID)",
          "archiveYear":2026,"archiveMonth":11,"noteRows":[
          {"id":"\(UUID())","giorno":"18/11/26","orari":"21:00-22:00","note":"","recalled":true}]}],
         "labels":[{"id":"\(labelID)","title":"Lavoro","color":"#000000",
          "weeklyGoalMinutes":2100,"monthlyGoalMinutes":7200}],"collapsedBackupLabelIDs":["\(labelID)"]}
        """
        let data = try JSONDecoder().decode(ProjectLibrary.self, from: Data(raw.utf8))
        let pm = open()
        XCTAssertTrue(pm.importLibrary(data))
        let before = open()
        let note = try XCTUnwrap(before.currentProject)
        XCTAssertEqual(before.library, data)
        XCTAssertEqual(note.noteRows.count, 2)
        XCTAssertNil(before.preferences.fullMonthTitles)
        XCTAssertEqual(before.preferences.collapsedBackupLabelIDs, [labelID])
        XCTAssertTrue(before.saveRows(note.noteRows, for: note, now: day(2026, 12, 4)))
        let after = open()
        let result = try XCTUnwrap(after.currentProject)
        XCTAssertEqual(result.noteRows.map(\.displayedTimes), ["≈ 08:00-09:00 ≈ 12:00-12:15 16:00-17:00"])
        XCTAssertEqual(result.noteRows.first?.note, "Consegna\nMix")
        XCTAssertEqual(ReportRow.collect(current: [result], past: []).map(\.status), [.reported])
        XCTAssertEqual(after.backupProjects, data.backupProjects)
        XCTAssertEqual(after.labels, data.labels)
        XCTAssertEqual(ProjectHistory(result, in: after.library).totals, [2026: 195])
        XCTAssertEqual(try ProjectLibrary.importFile(after.getExportURL(directory: root)), after.library)
    }

    func testSameDayOrderIsStableAndConservesEveryIntervalAcrossPermutations() {
        let raw = ["16:00-17:00", "08:00-09:30", "08:00-09:30", "10:00-10:75", "23:00-25:29"]
        for offset in raw.indices {
            let order = Array(raw.indices.dropFirst(offset)) + Array(raw.indices.prefix(offset))
            for mask in 0..<(1 << raw.count) {
                let rows = order.map { index -> NoteRow in
                    var r = row("04/11/26", raw[index])
                    if mask & (1 << index) != 0 { r.recalled = true }
                    return r
                }
                let result = NoteDay.consolidated(rows)
                let ordered = rows.sorted { $0.orari.prefix(5) < $1.orari.prefix(5) }
                XCTAssertEqual(result.count, 1)
                XCTAssertEqual(result.first?.displayedTimes, ordered.map(\.displayedTimes).joined(separator: " "))
                XCTAssertEqual(result.first?.totalMinutes, rows.map(\.totalMinutes).reduce(0, +))
                XCTAssertEqual(NoteDay.consolidated(result), result)
            }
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

// MARK: - Archiviazione esplicita

extension MonteOreTests {
    func testClosedMonthsPreserveEmptyHomeIdentityLabelsReportsRowsAndUndo() throws {
        let now = day(2026, 12, 24, 10)
        let label = ProjectLabel(title: "Nascosta", color: "#058288", weeklyGoalMinutes: 45)
        var estimated = NoteRow(giorno: "03/11/26", orari: "10:00-10:75", note: "A memoria")
        estimated.recalled = true
        estimated.reported = ReportStamp(day: day(2026, 11, 3), segments: estimated.segments)
        let september = NoteRow(giorno: "20/09/25", orari: "22:30-25:00", note: "Tardi")
        let older = row("01/11/26")
        let project = Project(name: "Cinema", noteRows: [estimated, september], labelID: label.id)
        let empty = Project(name: "Vuoto")
        let unlabelled = Project(name: "Cinema", noteRows: [row("04/11/26", "")])
        let existing = sheet(project, 2026, 11, [older])
        let pm = install([empty, project, unlabelled], past: [existing], labels: [label])
        pm.select(project)
        pm.setPreference(\.reportProjectIDs, [project.id])
        pm.setPreference(\.hiddenCurrentLabelIDs, [label.id])
        pm.setPreference(\.pastMonthsVisible, false)
        let before = pm.library
        let plan = ClosedMonthsPlan(before, now: now)
        XCTAssertEqual(plan.eligible.map(\.id), [project.id, unlabelled.id])
        XCTAssertEqual(plan.eligible.first?.months.map(\.id), [202509, 202611])
        XCTAssertEqual(plan.eligible.first?.existing.map(\.id), [202611])
        XCTAssertFalse(plan.eligible[0].needsReview)
        XCTAssertTrue(pm.archiveClosedMonths(plan, now: now), pm.operationError ?? "")
        XCTAssertEqual(pm.currentID, project.id)
        XCTAssertEqual(pm.projects.map(\.id), before.projects.map(\.id))
        XCTAssertEqual(pm.projects.map(\.projectName), before.projects.map(\.projectName))
        XCTAssertEqual(pm.projects.map(\.labelID), before.projects.map(\.labelID))
        XCTAssertTrue(pm.projects.allSatisfy(\.noteRows.isEmpty))
        XCTAssertEqual(pm.backupProjects.count, 3)
        XCTAssertEqual(pm.library.item(existing.id)?.noteRows, [older, estimated])
        let early = try XCTUnwrap(pm.library.archive(in: project.id, month: NoteMonth(day(2025,9,1))))
        XCTAssertEqual(early.noteRows, [september])
        XCTAssertEqual(pm.preferences.reportProjectIDs, [project.id, early.id, existing.id])
        XCTAssertEqual(pm.library.archive(in: unlabelled.id, month: NoteMonth(day(2026,11,1)))?.noteRows, unlabelled.noteRows)
        XCTAssertEqual(pm.preferences.hiddenCurrentLabelIDs, [label.id])
        XCTAssertFalse(pm.preferences.pastMonthsVisible)
        XCTAssertEqual(open().library, pm.library)
        XCTAssertEqual(open().currentID, project.id)
        XCTAssertTrue(ClosedMonthsPlan(pm.library, now: now).eligible.isEmpty)
        let receipt = try XCTUnwrap(pm.lastBatch)
        XCTAssertTrue(pm.undoBatch(receipt))
        XCTAssertEqual(open().library, before)
        XCTAssertEqual(pm.currentID, project.id)
        XCTAssertFalse(pm.undoBatch(receipt))
    }

    func testClosedMonthsNeverSplitMixedOpenFutureUndatedOrPinnedProjects() {
        let now = day(2026, 12, 24, 8)
        var pinned = row("04/10/26")
        pinned.keepInPlace = true
        let excluded = [row("24/12/26"), row("01/01/27"), row("31/11/26"), row("15/08"),
                        row(""), row("19/11/26", "05:00- 06:00-08:00"), row("22/10/26", "12:90-"),
                        row("19/11/26", "22:00-01:30"), row("25/11/26", "testo"), pinned]
        let mixed = excluded.enumerated().map {
            Project(name: "Misto \($0.offset)", noteRows: [row("05/10/26"), $0.element])
        }
        let pm = install(mixed)
        let before = pm.library
        let plan = ClosedMonthsPlan(before, now: now)
        XCTAssertTrue(plan.eligible.isEmpty)
        XCTAssertEqual(plan.unchanged.map(\.project), mixed)
        XCTAssertFalse(pm.archiveClosedMonths(plan, reviewed: Set(mixed.map(\.id)), now: now))
        XCTAssertEqual(pm.library, before)
        XCTAssertEqual(open().library, before)
        XCTAssertNil(pm.lastBatch)
    }

    func testArchiveReviewIsPerProjectAndKeepsOverlappingRowsIntact() throws {
        let now = day(2026, 12, 24, 8)
        let a = Project(name: "A", noteRows: [row("10/10/26")])
        let b = Project(name: "B", noteRows: [row("01/11/26", "00:20-00:50")])
        let c = Project(name: "C", noteRows: [row("10/10/26")])
        let r = a.noteRows[0]
        let previous = sheet(a, 2026, 10, [r])
        let night = sheet(b, 2026, 10, [row("31/10/26", "23:00-25:30")])
        let pm = install([a,b,c], past: [previous, night])
        let original = pm.library
        let plan = ClosedMonthsPlan(original, now: now)
        XCTAssertEqual(plan.eligible.map(\.needsReview), [true,true,false])
        XCTAssertEqual(plan.selected(reviewed: []).map(\.id), [c.id])
        XCTAssertTrue(pm.archiveClosedMonths(plan, reviewed: [a.id], now: now))
        XCTAssertEqual(pm.library.item(b.id), b)
        XCTAssertEqual(pm.library.item(night.id), night)
        XCTAssertTrue(pm.library.item(a.id)?.noteRows.isEmpty == true)
        XCTAssertTrue(pm.library.item(c.id)?.noteRows.isEmpty == true)
        let finished = try XCTUnwrap(pm.library.item(previous.id))
        XCTAssertEqual(finished.noteRows.map(\.orari), [r.orari, r.orari])
        XCTAssertEqual(finished.totalProjectMinutes, r.totalMinutes * 2)
        XCTAssertEqual(Set(finished.noteRows.map(\.id)).count, 2)
        XCTAssertFalse(pm.archiveClosedMonths(plan, reviewed: [b.id], now: now))
        XCTAssertTrue(pm.undoBatch(try XCTUnwrap(pm.lastBatch)))
        XCTAssertEqual(original, open().library)
    }

    func testArchiveStalePreviewMonthChangeDiskErrorAndInterveningWrite() throws {
        let now = day(2026, 12, 31, 23)
        let a = Project(name: "Prova", noteRows: [row("04/10/26")])
        let b = Project(name: "Altro", noteRows: [row("5/11/26")])
        let pm = install([a,b])
        let plan = ClosedMonthsPlan(pm.library, now: now)
        XCTAssertFalse(pm.archiveClosedMonths(plan, now: now.addingTimeInterval(3600)))
        XCTAssertTrue(pm.update(b) { $0.noteRows[0].note = "Revisione" })
        XCTAssertFalse(pm.archiveClosedMonths(plan, now: now))
        let next = ClosedMonthsPlan(pm.library, now: now)
        XCTAssertTrue(pm.archiveClosedMonths(next, now: now))
        let undo = try XCTUnwrap(pm.lastBatch)
        XCTAssertTrue(pm.tapTimer(now: now))
        let saved = pm.library
        XCTAssertFalse(pm.undoBatch(undo))
        XCTAssertEqual(open().library, saved)
        XCTAssertTrue(pm.importLibrary(plan.original))
        try blockCommit()
        XCTAssertFalse(pm.archiveClosedMonths(plan, now: now))
        XCTAssertEqual(pm.library, plan.original)
        XCTAssertEqual(open().library, plan.original)
        XCTAssertNil(pm.lastBatch)
    }

    func testQuickGestureBoundariesReturnToCenterAndCancellation() {
        var g = PunchGesture()
        XCTAssertEqual(g.finish(), .now)
        XCTAssertEqual(g.finish(held: true), .quick)
        XCTAssertNil(g.finish(cancelled: true))
        g.update(x: 3, y: -7)
        XCTAssertEqual(g.finish(), .now)
        g.update(x: 2, y: -9)
        XCTAssertNil(g.finish())
        XCTAssertEqual(g.direction, .quick)
        g.update(x: 1, y: -31.9)
        XCTAssertNil(g.finish())
        g.update(x: 0, y: -32)
        XCTAssertEqual(g.finish(), .quick)
        XCTAssertNil(g.finish(cancelled: true))
        g.update(x: 1, y: 0)
        XCTAssertNil(g.finish())
        XCTAssertNil(g.finish(held: true))
        g.update(x: 26, y: 32)
        XCTAssertNil(g.finish())
        g.update(x: 22, y: 400)
        XCTAssertEqual(g.finish(), .memory)
        XCTAssertEqual(g.follow, 14)
        g.update(x: 0, y: 12)
        XCTAssertNil(g.finish())
        g.update(x: 80, y: 1)
        XCTAssertNil(g.finish())
    }

    func testQuickUndoRestoresRolloverAndStopWithMergedRowsAndSeconds() throws {
        let now = day(2026,12,24,16).addingTimeInterval(37)
        let old = row("25/11/26")
        let pm = install([Project(name: "A", noteRows: [old])])
        let before = pm.library
        let start = try XCTUnwrap(pm.delayedPunch(now: now))
        let picked = now.addingTimeInterval(-15*60)
        XCTAssertTrue(pm.applyDelayed(start, at: picked, now: now))
        XCTAssertEqual(pm.lastBatch?.title, "Avviato alle 15:45")
        XCTAssertEqual(pm.backupProjects.first?.noteRows, [old])
        XCTAssertTrue(pm.undoBatch(try XCTUnwrap(pm.lastBatch)))
        XCTAssertEqual(before, open().library)
        XCTAssertTrue(pm.applyDelayed(start, at: picked, now: now))
        XCTAssertTrue(pm.update(pm.projects[0]) { $0.noteRows.append(self.row("24/12/26")) })
        let openRows = pm.library
        let stop = try XCTUnwrap(pm.delayedPunch(now: now))
        XCTAssertEqual(stop.wheelRange(now: now), picked...now)
        XCTAssertEqual(stop.wheelSelection(picked, now: now), picked)
        XCTAssertTrue(pm.applyDelayed(stop, at: now.addingTimeInterval(-300), now: now))
        XCTAssertEqual(pm.lastBatch?.title, "Fermato alle 15:55")
        XCTAssertEqual(pm.projects[0].noteRows.count, 1)
        XCTAssertFalse(pm.applyDelayed(stop, at: now, now: now))
        XCTAssertTrue(pm.undoBatch(try XCTUnwrap(pm.lastBatch)))
        XCTAssertEqual(pm.library, openRows)
        XCTAssertEqual(open().activeTimers(now: now).first?.id, stop.timer?.id)
        XCTAssertEqual(pm.projects[0].noteRows.count, 2)
    }

    func testWheelRangeAndQuickUndoCannotOverwriteANewerAction() throws {
        let now = day(2026, 12, 24, 1).addingTimeInterval(23)
        let pm = install([Project(name: "Film")])
        let request = try XCTUnwrap(pm.delayedPunch(now: now))
        let midnight = day(2026,12,24)
        XCTAssertEqual(request.wheelRange(now: now).lowerBound, midnight)
        XCTAssertEqual(request.wheelSelection(now, now: now), now.addingTimeInterval(-23))
        XCTAssertEqual(request.wheelSelection(midnight.addingTimeInterval(-60), now: now), midnight)
        XCTAssertTrue(pm.applyDelayed(request, at: midnight, now: now))
        let receipt = try XCTUnwrap(pm.lastBatch)
        let timer = try XCTUnwrap(pm.activeTimers(now: now).first)
        XCTAssertTrue(pm.stopTimer(timer.id, now: now))
        XCTAssertFalse(pm.undoBatch(receipt))
        XCTAssertTrue(pm.activeTimers(now: now).isEmpty)
        XCTAssertEqual(open().projects[0].noteRows[0].orari, "00:00-01:00")
        XCTAssertTrue(pm.update(pm.projects[0]) { $0.noteRows.insert(self.row("24/12/26", "09:78-"), at: 0) })
        XCTAssertNil(pm.delayedPunch(now: now))
    }
}

// MARK: - Monte Ore 4.9.2: due ordinamenti, collegamenti e titoli

extension MonteOreTests {
    private func outline(_ pm: ProjectManager, searching term: String = "") -> ArchiveOutline {
        let items = pm.grouped(backup: true, includeHidden: !term.isEmpty, query: term)
        return ArchiveOutline(items, expanded: pm.preferences.expandedPastFamilies ?? [], searching: !term.isEmpty)
    }

    func testOutlineUsesPermanentIDNeverSimilarNamesOrTitles() throws {
        let a = Project(name: "Cinema")
        let b = Project(name: "Cinema")
        let other = Project(name: "Cinema Settembre 26")
        let notes = [sheet(a, 2026, 9, []), sheet(a, 2025, 6, []), sheet(b, 2026, 9, []),
                     sheet(b, 2026, 1, []), other]
        let pm = install([a], past: notes)
        XCTAssertTrue(pm.preferences.groupsPast)
        XCTAssertNil(pm.preferences.expandedPastFamilies)
        let before = outline(pm)
        XCTAssertEqual(before.rows.count, 3)
        XCTAssertEqual(before.rows.compactMap(\.note).map(\.id), [other.id])
        let links = Dictionary(uniqueKeysWithValues: before.families.map { ($0.id, $0.link(home: [a.id])) })
        XCTAssertEqual(links[a.id], .home)
        XCTAssertEqual(links[b.id], .archive)
        XCTAssertEqual(links[other.id], .independent)
        let yellow = pm.navigationProjects(backup: true)
        pm.togglePastFamily(a.id)
        XCTAssertEqual(outline(open()).rows.filter(\.nested).compactMap(\.note).map(\.id), [notes[0].id, notes[1].id])
        XCTAssertEqual(pm.navigationProjects(backup: true), yellow)
        XCTAssertEqual(outline(pm, searching: "Cinema").rows.count, 7)
        XCTAssertEqual(pm.preferences.expandedPastFamilies, [a.id])
        XCTAssertTrue(pm.update(a) { $0.projectName = "Progetto" })
        XCTAssertEqual(outline(pm).rows.filter(\.nested).map(\.family.name), ["Progetto", "Progetto"])
        pm.togglePastFamily(a.id)
        XCTAssertEqual(outline(open()).rows.count, 3)
        let soleArchive = ArchiveFamily.grouped([notes[3]])[0]
        XCTAssertEqual(soleArchive.link(home: [a.id]), .archive)
    }

    func testMigration491SeparateOrdersAndJSONRoundTrip() throws {
        let a = Project(name: "Alfa"), b = Project(name: "Beta"), c = Project(name: "C")
        let past = [sheet(b, 2026, 2, []), sheet(a, 2026, 4, []), sheet(b, 2026, 6, []),
                    sheet(c, 2026, 5, []), sheet(a, 2026, 1, [])]
        var old = ProjectLibrary()
        old.backupProjects = past
        old.preferences.automaticPastOrder = false
        old.preferences.fullMonthTitles = true
        let serialized = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: serialized, as: UTF8.self).contains("pastMonthOrder"))
        let pm = open()
        XCTAssertTrue(pm.importLibrary(try JSONDecoder().decode(ProjectLibrary.self, from: serialized)))
        XCTAssertEqual(pm.preferences.monthFormat, .full)
        func order() -> [UUID] { pm.displayedBackupProjects().map(\.id) }
        XCTAssertEqual(order(), [0,2,1,4,3].map { past[$0].id })
        pm.togglePastFamily(b.id)
        pm.moveArchive(outline(pm), indices: [1], offset: 3)
        XCTAssertEqual(order(), [2,0,1,4,3].map { past[$0].id })
        pm.moveArchive(outline(pm), indices: [0], offset: 5)
        let grouped = [1,4,3,2,0].map { past[$0].id }
        XCTAssertEqual(order(), grouped)
        XCTAssertEqual(pm.backupProjects, past)
        pm.setPreference(\.groupPastByProject, false)
        XCTAssertEqual(order(), past.map(\.id))
        pm.moveProjects(pm.displayedBackupProjects(), backup: true, indices: [4], offset: 1)
        let free = [0,4,1,2,3].map { past[$0].id }
        XCTAssertEqual(order(), free)
        pm.setPreference(\.groupPastByProject, true)
        XCTAssertEqual(order(), grouped)
        pm.setPreference(\.automaticPastOrder, true)
        XCTAssertEqual(order(), [1,4,2,0,3].map { past[$0].id })
        pm.setPreference(\.automaticPastOrder, false)
        XCTAssertEqual(order(), grouped)
        pm.setPreference(\.monthFormat, .numeric)
        let exported = try ProjectLibrary.importFile(pm.getExportURL(directory: root))
        XCTAssertEqual(exported, open().library)
        XCTAssertEqual(exported.preferences.expandedPastFamilies, [b.id])
        XCTAssertEqual(exported.preferences.monthFormat, .numeric)
        XCTAssertEqual(exported.orderedArchives.map(\.id), grouped)
        XCTAssertEqual(exported.backupProjects.map(\.id), free)
    }

    func testDraggingOneMonthCannotChangeFamilyAndChangesOnlyVisibleSlots() throws {
        let a = Project(name: "A"), b = Project(name: "B")
        let past = [sheet(a, 2026, 1, []), sheet(a, 2025, 3, []), sheet(a, 2024, 6, []),
                    sheet(b, 2026, 10, [])]
        let pm = install([], past: past)
        pm.togglePastFamily(a.id)
        pm.setPreference(\.selectedBackupYears, [2024,2026])
        let view = outline(pm)
        XCTAssertNil(view.move(from: [2], to: 4))
        XCTAssertNil(view.move(from: [0], to: 3))
        XCTAssertNil(view.move(from: [1], to: 0))
        XCTAssertNil(view.move(from: [1,2], to: 4))
        XCTAssertNil(view.move(from: [2], to: 10))
        pm.moveArchive(view, indices: [2], offset: 4)
        XCTAssertTrue(pm.preferences.sortsPast)
        pm.moveArchive(view, indices: [2], offset: 1)
        XCTAssertFalse(pm.preferences.sortsPast)
        XCTAssertEqual(pm.navigationProjects(backup: true).map(\.id), [past[2].id, past[0].id, past[3].id])
        pm.moveArchive(view, indices: [2], offset: 1)
        XCTAssertNotNil(pm.operationError)
        pm.setPreference(\.selectedBackupYears, [])
        XCTAssertEqual(pm.navigationProjects(backup: true).map(\.id), [2,1,0,3].map { past[$0].id })
        pm.setPreference(\.selectedBackupYears, [2024])
        XCTAssertEqual(outline(pm).rows.count, 1)
        XCTAssertEqual(outline(pm).rows.first?.note?.id, past[2].id)
        XCTAssertEqual(outline(pm, searching: "A").rows.count, 4)
        XCTAssertEqual(pm.preferences.selectedBackupYears, [2024])
    }

    func testNewMonthJoinsManuallyOrderedFamilyAndOldKeysArePruned() throws {
        let a = Project(name: "A"), b = Project(name: "B")
        let past = [sheet(a, 2026, 1, []), sheet(b, 2025, 9, [])]
        let pm = install([a, b], past: past)
        pm.moveArchive(outline(pm), indices: [1], offset: 0)
        pm.togglePastFamily(a.id)
        var data = pm.library
        let month = sheet(b, 2026, 11, [])
        data.backupProjects.append(month)
        data.preferences.pastMonthOrder?.append(contentsOf: [past[0].id, UUID()])
        data.preferences.pastFamilyOrder?.append(contentsOf: [a.id, UUID()])
        data.preferences.expandedPastFamilies?.insert(UUID())
        XCTAssertTrue(pm.importLibrary(data))
        XCTAssertEqual(pm.preferences.pastFamilyOrder, [b.id, a.id])
        XCTAssertEqual(pm.preferences.pastMonthOrder, past.map(\.id))
        XCTAssertEqual(pm.preferences.expandedPastFamilies, [a.id])
        XCTAssertEqual(pm.navigationProjects(backup: true), [past[1], month, past[0]])
        data.backupProjects.removeFirst()
        XCTAssertTrue(pm.importLibrary(data))
        XCTAssertEqual(pm.preferences.expandedPastFamilies, [])
        XCTAssertEqual(pm.preferences.pastFamilyOrder, [b.id])
        XCTAssertEqual(pm.preferences.pastMonthOrder, [past[1].id])
    }

    func testUniformFormatsAcrossLegacyAndStructuredMonthsWithoutChangingSearchOrData() throws {
        let a = Project(name: "X")
        let old = Project(name: "Lunghissimo progetto - Novembre 2026")
        let month = sheet(a, 2026, 11, [])
        let pm = install([Project(name: "Lunghissimo progetto - Novembre 2026")], past: [old, month])
        XCTAssertEqual(pm.preferences.monthFormat, .abbreviated)
        let before = pm.backupProjects
        for format in MonthTitleFormat.allCases {
            pm.setPreference(\.monthFormat, format)
            XCTAssertEqual(open().preferences.monthFormat, format)
            XCTAssertEqual(old.archiveTitle(format), "Lunghissimo progetto - " + format.rawValue)
            XCTAssertEqual(month.archiveTitle(format), "X - " + format.rawValue)
            XCTAssertEqual(pm.grouped(backup: true, query: format.rawValue).count, 2)
            XCTAssertEqual(pm.navigationProjects(backup: true, query: "X - " + format.rawValue), [month])
            XCTAssertEqual(pm.backupProjects, before)
        }
        XCTAssertTrue(pm.navigationProjects(backup: false, query: "11/26").isEmpty)
        let unknown = Project(name: "Indipendente", noteRows: [row("04/11/26")])
        XCTAssertEqual(unknown.archiveTitle(.numeric), "Indipendente")
        XCTAssertEqual(month.name, "X Novembre 26")
        XCTAssertEqual(old.name, "Lunghissimo progetto - Novembre 2026")
    }
}

// MARK: - Monte Ore 4.9.3: posizione iniziale e suggerimenti di riunione

extension MonteOreTests {
    func testOpeningUsesSelectedNoteWithoutChangingSavedCollapseOrCycle() throws {
        let label = ProjectLabel(title: "Studio", color: "#123456")
        let project = Project(name: "Cinema", labelID: label.id)
        let past = [sheet(project, 2025, 3, []), sheet(project, 2025, 4, [])]
        let pm = install([project], past: past, labels: [label])
        pm.setPreference(\.collapsedCurrentLabelIDs, [label.id])
        pm.setPreference(\.collapsedBackupLabelIDs, [label.id])
        pm.setPreference(\.cycleIncludesCollapsedLabels, false)
        pm.select(past[0])
        let before = pm.library
        let opening = try XCTUnwrap(ProjectListOpening(pm.library, selection: pm.currentID))
        XCTAssertTrue(opening.backup)
        XCTAssertEqual(opening.projectID, past[0].id)
        XCTAssertEqual(opening.revealLabel, label.id)
        XCTAssertEqual(opening.revealFamily, project.id)
        let rows = ArchiveOutline(pm.displayedBackupProjects(), expanded: [try XCTUnwrap(opening.revealFamily)],
                                  searching: false).rows
        XCTAssertEqual(rows.first(where: { $0.id == .note(opening.projectID) })?.note, past[0])
        XCTAssertTrue(pm.navigationProjects(backup: true).isEmpty)
        XCTAssertEqual(open().library, before)
        XCTAssertEqual(open().currentID, past[0].id)
        pm.select(project)
        let current = try XCTUnwrap(ProjectListOpening(pm.library, selection: pm.currentID))
        XCTAssertFalse(current.backup)
        XCTAssertEqual(current.revealLabel, label.id)
        XCTAssertNil(current.revealFamily)
        XCTAssertEqual(pm.library, before)
        pm.setPreference(\.allowCollapsing, false)
        pm.setPreference(\.groupPastByProject, false)
        let flat = try XCTUnwrap(ProjectListOpening(pm.library, selection: past[0].id))
        XCTAssertNil(flat.revealFamily)
        XCTAssertNil(flat.revealLabel)
    }

    func testOpeningRespectsHiddenLabelsYearsAndArchiveAndMissingSelections() throws {
        let label = ProjectLabel(title: "Prove", color: "#123456")
        let a = Project(name: "A", labelID: label.id), b = Project(name: "A")
        let past = [sheet(a, 2025, 11, []), sheet(a, 2026, 2, []), sheet(b, 2025, 1, [])]
        let pm = install([a, b], past: past, labels: [label])
        func opening(_ id: UUID?) -> ProjectListOpening? { ProjectListOpening(pm.library, selection: id) }
        XCTAssertNil(opening(nil))
        XCTAssertNil(opening(UUID()))
        pm.setPreference(\.hiddenCurrentLabelIDs, [label.id])
        XCTAssertNil(opening(a.id))
        XCTAssertEqual(opening(b.id)?.projectID, b.id)
        XCTAssertEqual(opening(past[0].id)?.projectID, past[0].id)
        pm.setPreference(\.selectedBackupYears, [2025])
        XCTAssertNil(opening(past[1].id))
        XCTAssertNotNil(opening(past[0].id))
        pm.setPreference(\.hiddenBackupLabelIDs, [label.id])
        XCTAssertNil(opening(past[0].id))
        XCTAssertNotNil(opening(past[2].id))
        pm.setPreference(\.pastMonthsVisible, false)
        XCTAssertNil(opening(past[2].id))
        XCTAssertNotNil(opening(b.id))
    }

    func testOpenAtSelectionDefaultOldBackupRestartAndExport() throws {
        let id = UUID()
        let old = """
        {"projects":[{"id":"\(id)","name":"Excel","noteRows":[]}],"backupProjects":[],"labels":[],
         "groupPastByProject":false,"numericMonthTitles":true,"allowCollapsing":false}
        """
        let pm = open()
        XCTAssertTrue(pm.importLibrary(try JSONDecoder().decode(ProjectLibrary.self, from: Data(old.utf8))))
        XCTAssertTrue(pm.preferences.opensAtSelection)
        XCTAssertNotNil(ProjectListOpening(pm.library, selection: id))
        pm.setPreference(\.openAtSelection, false)
        let restored = open()
        XCTAssertFalse(restored.preferences.opensAtSelection)
        XCTAssertNil(ProjectListOpening(restored.library, selection: id))
        XCTAssertEqual(restored.currentID, id)
        let exported = try ProjectLibrary.importFile(pm.getExportURL(directory: root))
        XCTAssertEqual(exported, restored.library)
        XCTAssertFalse(exported.preferences.opensAtSelection)
        XCTAssertFalse(exported.preferences.groupsPast)
        XCTAssertEqual(exported.preferences.monthFormat, .numeric)
        pm.setPreference(\.openAtSelection, true)
        XCTAssertTrue(open().preferences.opensAtSelection)
        XCTAssertTrue(pm.importLibrary(exported))
        XCTAssertFalse(open().preferences.opensAtSelection)
    }

    func testMergeSuggestsDistinctNamesWithoutMonthSuffixOrDisambiguation() {
        let title = "Excel (creazione e gestione)"
        let inputs = [title + " - Maggio 25", title + " Aprile 2025",
                      title + " - Mar 25", title + " - 02/25",
                      "  EXCEL (creazione   e gestione)  ", "Video · HD",
                      "Video · HD - Settembre 2024", "Prove - 13/25", "  "]
        let named = Project(name: "Cinema - Mag 25")
        let sources = inputs.map { Project(name: $0) } + [sheet(named, 2025, 9, []), sheet(named, 2025, 10, [])]
        let list = MergeDestinations(sources: sources, options: [], homeIDs: [])
        XCTAssertEqual(list.suggestions, [title, "Video · HD", "Prove - 13/25", "Cinema - Mag 25"])
        XCTAssertTrue(list.matchingIDs.isEmpty)
        XCTAssertNil(list.existing(title))
        XCTAssertEqual(sources.first?.projectName, title + " - Maggio 25")
    }

    func testMergeRanksNamesakesInEachListButNeverChoosesOrLinksThem() throws {
        let label = ProjectLabel(title: "Studio", color: "#123456")
        let other = Project(name: "Excel")
        let a = Project(name: "Alfa", labelID: label.id), b = Project(name: "Beta", labelID: label.id)
        let excel = Project(name: "Excel", labelID: label.id), twin = Project(name: "EXCEL", labelID: label.id)
        let linked = Project(name: "Produzione", labelID: label.id)
        let graphic = Project(name: "Arte grafica", labelID: label.id)
        let old = Project(name: "Excel - Marzo 25", noteRows: [row("04/03/25")], labelID: label.id)
        let otherName = Project(name: "Arte   Grafica Aprile 25", noteRows: [row("05/04/25")], labelID: label.id)
        let stored = [sheet(a, 2026, 7, []), sheet(linked, 2025, 8, []), sheet(twin, 2024, 3, []),
                      sheet(graphic, 2026, 5, []), sheet(twin, 2026, 6, []), sheet(excel, 2026, 6, [])]
        let pm = install([a, other, b, excel], past: [old, otherName] + stored, labels: [label])
        let original = pm.library
        let selected = MergeChoice(sources: [old.id, otherName.id])
        let targets = MergeReview.targets(original, label: label.id, excluding: selected.sources)
        let list = MergeDestinations(sources: [old, otherName], options: targets, homeIDs: Set(pm.projects.map(\.id)))
        XCTAssertEqual(list.home.map(\.id), [excel.id, a.id, b.id])
        XCTAssertEqual(list.archived.map(\.id), [stored[2].id, stored[3].id, stored[1].id])
        XCTAssertEqual(list.matchingIDs, [excel.id, stored[2].id, stored[3].id])
        XCTAssertEqual(list.existing("  EXCEL ")?.id, excel.id)
        XCTAssertEqual(list.existing("arte grafica")?.id, stored[3].id)
        XCTAssertNotNil(list.displayNames[excel.id])
        XCTAssertNotNil(list.displayNames[twin.id])
        XCTAssertNil(list.existing("Excel 2"))
        XCTAssertNil(selected.target)
        XCTAssertFalse(MergeReview(selected, in: original, now: day(2026, 12, 12)).ready)
        XCTAssertEqual(pm.library, original)
    }

    func testSuggestionForSelectedSeriesExcludesItsOtherMonthsAndHome() {
        let first = Project(name: "Excel"), unrelated = Project(name: "Excel 2")
        let notes = [sheet(first, 2025, 1, []), sheet(first, 2025, 2, [])]
        let pm = install([first, unrelated], past: notes)
        let options = MergeReview.targets(pm.library, label: nil, excluding: [notes[1].id])
        let list = MergeDestinations(sources: [notes[1]], options: options, homeIDs: Set(pm.projects.map(\.id)))
        XCTAssertEqual(list.home, [unrelated])
        XCTAssertTrue(list.archived.isEmpty)
        XCTAssertTrue(list.matchingIDs.isEmpty)
        XCTAssertEqual(list.suggestions, ["Excel"])
        XCTAssertNil(list.existing("Excel"))
    }

    func testThreeExcelMonthsOneSuggestedNameNewAndExistingDestinationUndo() throws {
        let title = "Excel (creazione e gestione)"
        let a = Project(name: title + " - Maggio 25", noteRows: [row("14/05/25", "10:00-11:30")])
        let b = Project(name: title + " Aprile 25", noteRows: [row("09/04/25")])
        let c = Project(name: title + " - Marzo 2025", noteRows: [row("10/03/25")])
        let old = [a, b, c]
        let pm = install([], past: old)
        let now = day(2026, 12, 7)
        let original = pm.library
        let suggestions = MergeDestinations(sources: old, options: [], homeIDs: [])
        XCTAssertEqual(suggestions.suggestions, [title])
        var choice = MergeChoice(sources: Set(old.map(\.id)), name: try XCTUnwrap(suggestions.suggestions.first))
        XCTAssertTrue(pm.unite(choice, comparedTo: original, now: now))
        let grouped = outline(open())
        XCTAssertEqual(grouped.families.count, 1)
        XCTAssertEqual(grouped.families.first?.name, title)
        XCTAssertEqual(grouped.families.first?.notes.compactMap(\.archiveMonth), [5, 4, 3])
        XCTAssertEqual(pm.backupProjects.flatMap(\.noteRows), old.reversed().flatMap(\.noteRows))
        XCTAssertTrue(pm.undoBatch(try XCTUnwrap(pm.lastBatch)))
        XCTAssertEqual(pm.library, original)
        XCTAssertTrue(pm.addProject(name: title))
        choice.name = "  EXCEL  (creazione e gestione) "
        XCTAssertFalse(pm.unite(choice, comparedTo: pm.library, now: now))
        choice.target = pm.currentID
        XCTAssertTrue(pm.unite(choice, comparedTo: pm.library, now: now))
        XCTAssertEqual(Set(open().backupProjects.compactMap(\.seriesID)), [try XCTUnwrap(pm.currentID)])
        XCTAssertEqual(open().backupProjects.reduce(0) { $0 + $1.totalProjectMinutes }, 210)
    }
}
