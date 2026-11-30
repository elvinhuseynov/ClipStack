import AppKit
import SwiftUI

/// The welcome guide (first launch, and menu bar › Welcome Guide…).
///
/// Four short steps that the user actually performs: copy something, open the panel, paste. Each
/// step notices when it has been done, but every step can be skipped, and the guide never asks for
/// a permission by itself: Accessibility is requested only when the user clicks the button.
@MainActor
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    private let environment: AppEnvironment

    init(environment: AppEnvironment) {
        self.environment = environment
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 460),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.title = "Welcome to \(Brand.displayName)"
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func show() {
        guard let window else { return }
        window.contentViewController = NSHostingController(
            rootView: OnboardingView(environment: environment, onFinish: { [weak self] in self?.finish() }))
        window.setContentSize(NSSize(width: 560, height: 460))
        window.center()
        NSApp.activate()
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        environment.settings.hasCompletedOnboarding = true
        close()
    }

    /// Closing the window counts as skipping; the guide stays available from the menu.
    func windowWillClose(_ notification: Notification) {
        environment.settings.hasCompletedOnboarding = true
    }
}

private enum OnboardingStep: Int, CaseIterable {
    case welcome, copy, open, paste, done
}

private struct OnboardingView: View {
    let environment: AppEnvironment
    let onFinish: () -> Void

    @State private var step: OnboardingStep = .welcome
    @State private var capturedBaseline = 0
    @State private var opensBaseline = 0

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case .welcome: welcome
                case .copy: copyStep
                case .open: openStep
                case .paste: pasteStep
                case .done: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 44)
            .padding(.top, 40)

            footer
        }
        .frame(width: 560, height: 460)
        .onAppear {
            #if DEBUG
                if let index = DemoMode.argument("onboarding-step").flatMap(Int.init),
                    let start = OnboardingStep(rawValue: index)
                {
                    step = start
                }
            #endif
            resetBaselines()
        }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: DesignTokens.Spacing.l) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 88, height: 88)
                .accessibilityHidden(true)
            Text("Welcome to \(Brand.displayName)")
                .font(.system(size: 24, weight: .bold))
            Text("Everything you copy, one shortcut away.")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.m) {
                Bullet(symbol: "lock.shield", text: "History stays on this Mac, encrypted. No account, no network.")
                Bullet(symbol: "key.slash", text: "Password managers and secret-looking text are never recorded.")
                Bullet(symbol: "pause.circle", text: "Pause recording or clear history any time from the menu bar.")
            }
            .padding(.top, DesignTokens.Spacing.s)
        }
    }

    private var copyStep: some View {
        StepLayout(
            number: 1, title: "Copy something",
            detail: "Select the sentence below and press ⌘C — or copy anything from another app.",
            isDone: environment.diagnostics.capturedCount + environment.diagnostics.duplicateCount > capturedBaseline
        ) {
            Text("The quick brown fox jumps over the lazy dog.")
                .font(.system(size: 14, design: .monospaced))
                .textSelection(.enabled)
                .padding(DesignTokens.Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.small).fill(.quaternary))
            if !environment.accessStatus.isHealthy {
                Label(
                    "If macOS asks whether \(Brand.displayName) may paste from other apps, choose Allow.",
                    systemImage: "hand.raised"
                )
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            if environment.settings.isMonitoringPaused {
                Label("Recording is paused. Resume it from the menu bar to continue.", systemImage: "pause.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(DesignTokens.Palette.warning)
            }
        }
    }

    private var openStep: some View {
        StepLayout(
            number: 2, title: "Open your clipboard",
            detail:
                "Press \(environment.settings.panelHotkey.displayString) anywhere. The panel shows everything you copied, newest first.",
            isDone: environment.diagnostics.panelOpenCount > opensBaseline
        ) {
            HStack(spacing: DesignTokens.Spacing.s) {
                Text("Shortcut").foregroundStyle(.secondary)
                KeyCap(environment.settings.panelHotkey.displayString)
                Spacer()
                Button("Open It for Me") { environment.showPanel() }
            }
            Text("You can change the shortcut in Settings › General.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var pasteStep: some View {
        StepLayout(
            number: 3, title: "Pick and paste",
            detail:
                "In the panel, use ← → to choose and ⏎ to paste into the app you were using. Type to search; ⌘P pins an item so it never expires.",
            isDone: nil
        ) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.s) {
                HStack(alignment: .top) {
                    Image(systemName: environment.accessibilityTrusted ? "checkmark.circle.fill" : "hand.point.up.left")
                        .foregroundStyle(environment.accessibilityTrusted ? DesignTokens.Palette.healthy : .secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(
                            environment.accessibilityTrusted
                                ? "\(Brand.displayName) can paste for you."
                                : "Optional: let \(Brand.displayName) paste for you."
                        )
                        .font(.system(size: 13, weight: .semibold))
                        Text(
                            "This uses the Accessibility permission only to press ⌘V once in the app you were using. Without it, \(Brand.displayName) copies the item and you press ⌘V yourself."
                        )
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !environment.accessibilityTrusted {
                        Button("Allow…") {
                            environment.settings.hasPromptedForAccessibility = true
                            _ = AccessibilityPermission.requestWithPrompt()
                        }
                    }
                }
            }
            .padding(DesignTokens.Spacing.m)
            .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.medium).fill(.quaternary))
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            environment.refreshSystemStatus()
        }
    }

    private var done: some View {
        VStack(spacing: DesignTokens.Spacing.l) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundStyle(DesignTokens.Palette.healthy)
                .accessibilityHidden(true)
            Text("You're all set").font(.system(size: 24, weight: .bold))
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.m) {
                Bullet(
                    symbol: "menubar.rectangle",
                    text: "\(Brand.displayName) lives in the menu bar. This guide is there too: Welcome Guide….")
                Bullet(symbol: "hammer", text: "Developer Tools (JSON, compare, regex, snippets) are in the menu bar menu.")
                Bullet(symbol: "envelope", text: "Found a problem? Menu bar › Send Feedback… — it never includes your clipboard.")
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            if step != .done {
                Button("Skip Guide", action: onFinish)
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.link)
            }
            Spacer()
            StepDots(current: step.rawValue, total: OnboardingStep.allCases.count)
            Spacer()
            if step != .welcome && step != .done {
                Button("Back") { move(-1) }
            }
            Button(primaryTitle) {
                step == .done ? onFinish() : move(1)
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background(.bar)
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: "Get Started"
        case .done: "Done"
        default: "Continue"
        }
    }

    private func move(_ offset: Int) {
        guard let next = OnboardingStep(rawValue: step.rawValue + offset) else { return }
        step = next
        resetBaselines()
    }

    private func resetBaselines() {
        capturedBaseline = environment.diagnostics.capturedCount + environment.diagnostics.duplicateCount
        opensBaseline = environment.diagnostics.panelOpenCount
    }
}

// MARK: Pieces

private struct StepLayout<Content: View>: View {
    let number: Int
    let title: String
    let detail: String
    /// `nil`: the step has no automatic completion check.
    let isDone: Bool?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.l) {
            HStack(spacing: DesignTokens.Spacing.m) {
                Text("\(number)")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.accentColor))
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 22, weight: .bold))
                Spacer()
                if let isDone {
                    Label(isDone ? "Done" : "Waiting…", systemImage: isDone ? "checkmark.circle.fill" : "circle.dotted")
                        .foregroundStyle(isDone ? DesignTokens.Palette.healthy : .secondary)
                        .font(.system(size: 13, weight: .medium))
                        .accessibilityLabel(isDone ? "Step done" : "Waiting for this step")
                }
            }
            Text(detail)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            content()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(number): \(title)")
    }
}

private struct Bullet: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.m) {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct StepDots: View {
    let current: Int
    let total: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { index in
                Circle()
                    .fill(index == current ? Color.accentColor : Color.secondary.opacity(0.35))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(total)")
    }
}
