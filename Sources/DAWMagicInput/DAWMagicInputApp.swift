import AppKit
import Presets
import Engine
import SwiftUI
import TouchInput

@main
struct DAWMagicInputApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: "hand.tap")
                .accessibilityLabel(AppInfo.name)
        }
        Window(manageTitle, id: ManageLayoutsView.windowID) {
            ManageLayoutsView(model: model)
        }
        .defaultSize(width: 520, height: 460)
        .windowResizability(.contentMinSize)
        Window(editorTitle, id: LayoutEditorView.windowID) {
            LayoutEditorView(app: model)
        }
        .defaultSize(width: 1040, height: 640)
        .windowResizability(.contentMinSize)
    }
}

extension DAWMagicInputApp {
    /// Reads `model.language`, so the title follows a language change.
    private var manageTitle: String {
        _ = model.language
        return L("manage.title")
    }

    private var editorTitle: String {
        _ = model.language
        return L("editor.title")
    }
}

struct MenuContent: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let _ = model.language          // redraw all texts when the language changes
        // No "active / inactive" status line (owner, 2026-12-05): while playing the cursor is
        // hidden, so the menu is only seen when not playing; the window shows playing.
        if model.isCalibrating {
            Button(L("menu.calibration.cancel")) { model.cancelCalibration() }
        } else if model.isActive {
            Button(L("menu.deactivate")) { model.deactivate() }
        } else {
            Text(L("menu.hint.activate"))
            Button(L("menu.activate")) { model.activate() }
        }
        Menu(L("menu.preset")) {
            // The position decides the shortcut (⌃1 … ⌃0); it works while playing.
            ForEach(model.library.visible) { entry in
                Toggle(model.displayName(entry), isOn: Binding(get: { model.layoutID == entry.id },
                                                               set: { _ in model.selectLayout(entry.id) }))
                    .keyboardShortcut(shortcut(for: entry))
            }
            Divider()
            Button(L("menu.editLayout")) {
                model.openEditor(model.layoutID)
                openWindow(id: LayoutEditorView.windowID)
                NSApp.activate()
            }
            .disabled(model.isActive)
            Button(L("menu.manageLayouts")) {
                model.reloadLibrary()
                openWindow(id: ManageLayoutsView.windowID)
                NSApp.activate()                     // the app has no Dock icon: bring the window forward
            }
            .disabled(model.isActive)
        }
        // Sensitivity: velocity from pressing force (curve) or the layout's fixed velocity.
        // Only shown when the device senses force; otherwise there is nothing to choose.
        if model.deviceSensesForce {
            Picker(L("menu.velocity"), selection: Binding(get: { model.velocityChoice },
                                                          set: { model.velocityChoice = $0 })) {
                ForEach(VelocityCurve.allCases, id: \.self) { c in
                    Text(velocityName(c)).tag(c.rawValue)
                }
                Text(L("menu.velocity.fixed")).tag(AppModel.fixedVelocity)
            }
            // Aftertouch: pressing a held note harder.
            Picker(L("menu.aftertouch"), selection: Binding(get: { model.aftertouchChoice },
                                                            set: { model.aftertouchChoice = $0 })) {
                Text(L("menu.aftertouch.off")).tag(AppModel.aftertouchOff)
                Text(L("menu.aftertouch.channel")).tag(AftertouchMode.channel.rawValue)
                Text(L("menu.aftertouch.polyphonic")).tag(AftertouchMode.polyphonic.rawValue)
            }
            .disabled(model.mpeEnabled)          // MPE sends pressure per note itself
        }
        // MPE for every layout (like on MPE hardware: a setting of the instrument).
        Toggle(L("menu.mpe"), isOn: Binding(get: { model.mpeEnabled }, set: { model.mpeEnabled = $0 }))
        Picker(L("menu.windowSize"), selection: Binding(get: { model.windowSizePercent },
                                                        set: { model.windowSizePercent = $0 })) {
            ForEach(OverlayWindow.sizeChoices, id: \.self) { p in
                Text((Double(p) / 100).formatted(.percent.locale(Localization.locale))).tag(p)   // "50 %" / "50%" per language
            }
        }
        Picker(L("menu.transparency"), selection: Binding(get: { model.transparencyPercent },
                                                          set: { model.transparencyPercent = $0 })) {
            ForEach(OverlayWindow.transparencyChoices, id: \.self) { p in
                Text((Double(p) / 100).formatted(.percent.locale(Localization.locale))).tag(p)
            }
        }
        if model.isPositioning {
            Button(L("menu.positionDone")) { model.finishPositioning() }
        } else {
            Button(L("menu.positionWindow")) { model.startPositioning() }
                .disabled(model.isActive)
        }
        Picker(L("menu.language"), selection: Binding(get: { model.language }, set: { model.language = $0 })) {
            Text(L("menu.language.system")).tag(Localization.systemChoice)
            Divider()
            ForEach(Localization.languages, id: \.self) { code in
                Text(Localization.nativeName(code)).tag(code)
            }
        }
        Divider()
        deviceMenu
        if model.forceAbsent {
            Text(L("menu.device.noForce"))
        }
        if model.canCalibrate {
            calibrationMenu
        }
        Text(model.midiReady ? L("menu.midi.ready \(AppInfo.midiSourceName)") : L("menu.midi.failed"))
        Divider()
        Button(L("menu.welcome")) { model.showWelcome() }
        Button(L("menu.about \(AppInfo.name)")) { model.showAbout() }
        Divider()
        Button(L("menu.quit \(AppInfo.name)")) {
            model.quit()
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private func shortcut(for entry: LayoutEntry) -> KeyboardShortcut? {
        guard let slot = model.library.shortcutSlot(of: entry.id),
              let digit = LayoutLibrary.digit(forSlot: slot).first else { return nil }
        // `.custom`: show ⌃1 … ⌃0 as written. With automatic localization macOS showed the
        // character of the user's keyboard layout (Czech: ⌃+, ⌃ě, ⌃š …) — owner, 2026-12-06.
        // The shortcut itself works by physical key (InputBlocker), so the digit is right.
        return KeyboardShortcut(KeyEquivalent(digit), modifiers: .control, localization: .custom)
    }

    /// Default profile or the user's own calibration; run a calibration; show the file to share.
    /// Always offered, also for devices with a shipped calibration (owner, 2026-12-06).
    private var calibrationMenu: some View {
        Menu(L("menu.calibration")) {
            Toggle(L("menu.calibration.default"),
                   isOn: Binding(get: { !model.usesCalibration }, set: { _ in model.setUseCalibration(false) }))
            if let c = model.activeCalibration {
                let date = c.date.formatted(Date.FormatStyle(date: .numeric, time: .omitted).locale(Localization.locale))
                Toggle(L("menu.calibration.custom \(date)"),
                       isOn: Binding(get: { model.usesCalibration }, set: { _ in model.setUseCalibration(true) }))
            }
            Divider()
            Button(L("menu.calibration.start")) { model.startCalibration() }
            if model.activeCalibration != nil {
                Button(L("menu.calibration.showFile")) { model.showCalibrationFile() }
            }
        }
        .disabled(model.isActive || model.isCalibrating)
    }

    /// "Connected: Magic Trackpad" — just information. Only with two or more devices
    /// connected it opens a list to pick the one that plays (owner, 2026-12-05).
    @ViewBuilder
    private var deviceMenu: some View {
        if model.touchError != nil {
            Text(L("menu.device.error"))
        } else if let active = model.activeDevice {
            if model.devices.count < 2 {
                Text(L("menu.device.connected \(model.deviceName(active))"))
            } else {
                Menu(L("menu.device.connected \(model.deviceName(active))")) {
                    ForEach(model.devices) { device in
                        Toggle(model.deviceName(device),
                               isOn: Binding(get: { model.activeDevice?.id == device.id },
                                             set: { _ in model.chooseDevice(device) }))
                    }
                }
                .disabled(model.isActive)
            }
        } else {
            Text(L("menu.device.none"))
        }
    }

}

/// Menu name of a velocity curve. Literal keys: an interpolated key ("menu.velocity.\(x)")
/// becomes the format key "menu.velocity.%@", which the String Catalog doesn't have.
func velocityName(_ curve: VelocityCurve) -> String {
    switch curve {
    case .sensitive: L("menu.velocity.sensitive")
    case .normal: L("menu.velocity.normal")
    case .firm: L("menu.velocity.firm")
    }
}
