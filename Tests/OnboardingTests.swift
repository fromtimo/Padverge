import Foundation

@main
struct OnboardingTests {
    @MainActor static func main() async {
        var access = true
        var completions = 0
        let welcome = OnboardingModel(hasAccess: true, readAccess: { access }) { completions += 1 }
        welcome.openTrackpadSettings()
        precondition(completions == 0 && welcome.step == .welcome)
        precondition(welcome.demoTime(at: .now) == welcome.demoTime(at: .now.addingTimeInterval(60)))

        welcome.navigate(to: .permission, reduceMotion: true)
        welcome.navigate(to: .welcome, reduceMotion: true)
        precondition(welcome.step == .permission)
        try? await Task.sleep(for: .milliseconds(300))
        precondition(completions == 0)
        welcome.openTrackpadSettings()
        welcome.openTrackpadSettings()
        precondition(completions == 1 && welcome.finishing)
        welcome.cancel()

        access = false
        let pending = OnboardingModel(hasAccess: false, readAccess: { access }) { completions += 1 }
        pending.navigate(to: .permission, reduceMotion: true)
        try? await Task.sleep(for: .milliseconds(250))
        pending.openTrackpadSettings()
        precondition(completions == 1 && !pending.hasAccess)
        access = true
        pending.updateAccess(true)
        try? await Task.sleep(for: .milliseconds(800))
        precondition(completions == 1 && pending.hasAccess && pending.step == .permission)

        // Recheck before continuing in case permission was revoked since the last update.
        access = false
        pending.openTrackpadSettings()
        precondition(completions == 1 && !pending.hasAccess)
        pending.navigate(to: .welcome, reduceMotion: true)
        try? await Task.sleep(for: .milliseconds(250))
        precondition(completions == 1 && pending.step == .welcome)
        pending.cancel()

        let resumed = OnboardingModel(hasAccess: false, readAccess: { access }) { completions += 1 }
        resumed.navigate(to: .permission, reduceMotion: true)
        access = true
        resumed.updateAccess(true)
        try? await Task.sleep(for: .milliseconds(250))
        precondition(completions == 1 && resumed.hasAccess && resumed.step == .permission)
        resumed.openTrackpadSettings()
        precondition(completions == 2)
        resumed.cancel()
        print("Onboarding waits for the Settings button, rechecks access, and ignores duplicate taps.")
    }
}
