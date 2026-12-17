import ActivityKit
import AppIntents
import Foundation

struct MonteOreAttributes: ActivityAttributes {
    static let timersURL = URL(string: "monteore://cronometri")!

    struct ContentState: Codable, Hashable {
        let intervalID: String
        let projectName: String
        let startedAt: Date
        let confirmAfter: Date
        let otherCount: Int
        // Facoltativo anche per le attività avviate prima dell'aggiornamento.
        var labelRGB: UInt32?

        var confirmationURL: URL {
            MonteOreAttributes.timersURL.appending(queryItems: [URLQueryItem(name: "conferma", value: intervalID)])
        }
    }
}

struct StopMonteOreTimer: LiveActivityIntent {
    static let title: LocalizedStringResource = "Ferma cronometro"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Intervallo") var intervalID: String

    init() {}
    init(intervalID: String) { self.intervalID = intervalID }

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        typealias Result = IntentResultContainer<Never, Never, Never, Never>
        #if !MONTE_WIDGET
        // LiveActivityIntent viene eseguito nel processo dell'app. Rileggere
        // l'intervallo anche quando il pulsante è rimasto a lungo sullo schermo.
        let runtime = TimerRuntime.shared
        let now = Date()
        if let item = runtime.manager.activeTimers(now: now).first(where: { $0.id == intervalID }) {
            if item.needsConfirmation(at: now) {
                runtime.presentTimers(confirming: intervalID)
                // Il timer può aver superato le 24 ore dopo il rendering.
                if #available(iOS 18.2, *) {
                    return Result.result(opensIntent: OpenMonteOreTimers())
                } else {
                    await runtime.synchronize().value
                    try await requestToContinueInForeground("Controlla la durata in Monte Ore prima di confermare.")
                    return Result.result()
                }
            }
            if !runtime.manager.stopTimer(intervalID, now: now), let error = runtime.manager.operationError {
                throw StoreError(error)
            }
        }
        await runtime.synchronize().value
        #endif
        return Result.result()
    }
}

#if !MONTE_WIDGET
extension StopMonteOreTimer: ForegroundContinuableIntent {}

struct OpenMonteOreTimers: AppIntent {
    static let title: LocalizedStringResource = "Apri cronometri"
    static var isDiscoverable: Bool { false }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        TimerRuntime.shared.showQueuedPanel()
        return .result()
    }
}
#endif
