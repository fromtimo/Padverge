import SwiftUI

@MainActor
final class OnboardingModel: ObservableObject {
    enum Step { case welcome, permission }

    @Published private(set) var step: Step = .welcome
    @Published private(set) var hasAccess: Bool
    @Published private(set) var changingStep = false
    @Published private(set) var finishing = false
    @Published private(set) var demoVisible = false

    private let readAccess: () -> Bool
    private let completion: () -> Void
    private var transition: Task<Void, Never>?
    private var demoStart = Date()
    private var pausedAt: Date? = Date()

    init(hasAccess: Bool, readAccess: @escaping () -> Bool, completion: @escaping () -> Void) {
        self.hasAccess = hasAccess
        self.readAccess = readAccess
        self.completion = completion
    }

    func setDemoVisible(_ visible: Bool) {
        guard demoVisible != visible else { return }
        let now = Date()
        if visible, let pausedAt {
            demoStart = demoStart.addingTimeInterval(now.timeIntervalSince(pausedAt))
            self.pausedAt = nil
        } else if !visible {
            pausedAt = now
        }
        demoVisible = visible
    }

    func demoTime(at date: Date) -> TimeInterval {
        max(0, (pausedAt ?? date).timeIntervalSince(demoStart))
    }

    func navigate(to destination: Step, reduceMotion: Bool) {
        guard !changingStep, !finishing, step != destination else { return }
        let duration = reduceMotion ? 0.18 : 0.36
        changingStep = true
        if destination == .welcome {
            demoStart = Date()
            pausedAt = demoVisible ? nil : demoStart
        }
        withAnimation(.easeInOut(duration: duration)) { step = destination }
        transition = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, let self else { return }
            changingStep = false
            transition = nil
        }
    }

    func updateAccess(_ granted: Bool) {
        hasAccess = granted
        if !granted { finishing = false }
    }

    func openTrackpadSettings() {
        guard step == .permission, hasAccess, !changingStep, !finishing else { return }
        guard readAccess() else {
            updateAccess(false)
            return
        }
        finishing = true
        completion()
    }

    func cancel() {
        transition?.cancel()
        transition = nil
        setDemoVisible(false)
    }
}
