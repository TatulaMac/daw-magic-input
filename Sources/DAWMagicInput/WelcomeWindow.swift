// First-run guide (owner, 2026-12-07): the app lives only in the menu bar, where its icon
// may land far right or be hidden, so a new user could think nothing happened. This window
// shows where the icon is, asks for Accessibility (with a live status), says how to set up
// the DAW and how to play. Shown once on the first launch; again from the menu.
// "Start Playing" closes it and activates playing (as the 5-finger tap would).
import AppKit
import SwiftUI

@MainActor
final class WelcomeWindow {
    private var window: NSWindow?
    static let shownKey = "welcomeShown"

    func show(model: AppModel) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: WelcomeView(model: model))
            w.contentView = hosting
            w.setContentSize(hosting.fittingSize)
            w.center()
            window = w
        }
        window?.title = L("welcome.windowTitle \(AppInfo.name)")
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    var view: NSView? { window?.contentView }
}

struct WelcomeView: View {
    let model: AppModel

    var body: some View {
        let _ = model.language
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("welcome.title \(AppInfo.name)")).font(.title2.bold())
                    Text(L("welcome.subtitle")).foregroundStyle(.secondary)
                }
            }
            step(1, L("welcome.menuBar.title")) {
                Text("\(L("welcome.menuBar.body")) \(Image(systemName: "hand.tap"))")
            }
            step(2, L("welcome.access.title")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("welcome.access.body"))
                    if model.accessibilityGranted {
                        Label(L("welcome.access.granted"), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button(L("welcome.access.button")) { model.requestAccessibility() }
                    }
                }
            }
            step(3, L("welcome.daw.title")) {
                Text(L("welcome.daw.body \(AppInfo.midiSourceName)"))
            }
            step(4, L("welcome.play.title")) {
                Text(L("welcome.play.body"))
            }
            HStack {
                Spacer()
                Button(L("welcome.close")) { model.welcome.close() }
                    .keyboardShortcut(.cancelAction)
                Button(L("welcome.start")) { model.startFromWelcome() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func step(_ n: Int, _ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)")
                .font(.headline)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.accentColor.opacity(0.2)))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                content().fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
