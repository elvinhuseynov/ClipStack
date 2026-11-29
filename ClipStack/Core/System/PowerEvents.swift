import AppKit

/// Reports system sleep and wake (Milestone 6).
///
/// Before sleep ClipStack stops polling and background recognition and closes the panel; after wake
/// it resumes and checks the clipboard once straight away (it may have changed meanwhile, for
/// example through Universal Clipboard). Timers would not fire during sleep anyway, but stopping
/// them avoids work during maintenance wake-ups (Power Nap).
@MainActor
final class PowerEvents {
    var onSleep: (() -> Void)?
    var onWake: (() -> Void)?
    private(set) var isAsleep = false

    private let center: NotificationCenter
    private var observers: [NSObjectProtocol] = []

    /// `center` is the workspace notification center in the app, and a private one in tests.
    init(center: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.center = center
    }

    func start() {
        guard observers.isEmpty else { return }
        observers.append(
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleSleep() }
            })
        observers.append(
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleWake() }
            })
    }

    func stop() {
        observers.forEach(center.removeObserver)
        observers = []
    }

    private func handleSleep() {
        guard !isAsleep else { return }
        isAsleep = true
        Log.app.info("System will sleep")
        onSleep?()
    }

    private func handleWake() {
        // A wake without a preceding sleep notification (it can happen) is still handled.
        isAsleep = false
        Log.app.info("System did wake")
        onWake?()
    }
}
