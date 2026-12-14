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

    func download(_ version: String) {
        guard Self.supported, restart == nil, stage != .downloading else { return }
        self.version = version
        stage = .downloading
        if !started {
            do {
                try controller.updater.start()
                started = true
            } catch {
                stage = .failed
                return
            }
        }
        guard !controller.updater.sessionInProgress else { return }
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
        if stage == .downloading { stage = .failed }
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        restart = nil
        stage = .failed
    }
}
