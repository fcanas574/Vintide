import Foundation
import Combine
import Sparkle

// AppUpdates owns scheduling and release discovery. Sparkle verifies the
// signed feed and archive and replaces the app only after it has quit.
@MainActor final class SignedUpdater: NSObject, ObservableObject, SPUUpdaterDelegate {
    enum Stage: Equatable { case idle, downloading, ready, failed }
    @Published private(set) var stage = Stage.idle
    @Published var busy = false
    static let downloadKey = "downloadSignedUpdates"
    private var restart: (() -> Void)?
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false,
                                                               updaterDelegate: self, userDriverDelegate: nil)
    private var started = false
    @Published private(set) var version: String?
    static var supported: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    @Published private(set) var failureDetails = ""

    private func fail(_ error: Error?) {
        restart = nil
        var lines = [String]()
        var current = error as NSError?
        // Keep only the localized explanation and codes, never raw userInfo or request URLs.
        for _ in 0..<3 {
            guard let cause = current else { break }
            for text in [cause.localizedDescription, cause.localizedFailureReason, cause.localizedRecoverySuggestion].compactMap({ $0 }) {
                if !lines.contains(text) { lines.append(text) }
            }
            lines.append("\(cause.domain) (\(cause.code))")
            current = cause.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        failureDetails = lines.joined(separator: "\n")
        stage = .failed
    }

    func download(_ version: String) {
        guard Self.supported, restart == nil, stage != .downloading else { return }
        guard !controller.updater.sessionInProgress else { return }
        failureDetails = ""
        self.version = version
        stage = .downloading
        if !started {
            do {
                try controller.updater.start()
                started = true
            } catch {
                fail(error)
                return
            }
        }
        controller.updater.checkForUpdatesInBackground()
    }

    func restartNow() {
        guard !busy, stage == .ready else { return }
        restart?()
    }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock handler: @escaping () -> Void) -> Bool {
        version = item.displayVersionString
        restart = handler
        stage = .ready
        return true
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor check: SPUUpdateCheck, error: Error?) {
        if stage == .downloading { fail(error) }
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        fail(error)
    }
}
