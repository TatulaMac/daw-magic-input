import AppKit

import Activation
import ApplicationServices
import Engine
import Foundation
import LayoutModel
import MidiOut
import Observation
import Presets
import TouchInput

/// App state shown in the menu bar. Lives on the main actor.
@MainActor @Observable
final class AppModel {
    private(set) var devices: [TouchDevice] = []
    private(set) var touchError: String?
    private(set) var midiReady = false
    private(set) var accessibilityGranted = AXIsProcessTrusted()
    private(set) var isActive = false

    /// Overlay size in percent of the largest size that fits (100 % = full);
    /// remembered between launches. Changing it shows a preview when not playing.
    var windowSizePercent: Int {
        didSet {
            UserDefaults.standard.set(windowSizePercent, forKey: Self.windowSizeKey)
            overlay.sizeFraction = Double(windowSizePercent) / 100
            showPreview()
        }
    }
    private static let windowSizeKey = "overlaySizePercent"   // (was "overlayWidthPercent": % of screen width)

    /// Window transparency in percent: 0 = opaque, 100 = system glass; remembered.
    /// Changing it shows a preview when not playing.
    var transparencyPercent: Int {
        didSet {
            UserDefaults.standard.set(transparencyPercent, forKey: Self.transparencyKey)
            overlay.transparency = Double(transparencyPercent) / 100
            showPreview()
        }
    }
    private static let transparencyKey = "overlayTransparencyPercent"
    @ObservationIgnored private var previewHide: DispatchWorkItem?

    /// True while the user places the overlay window (menu: Position Window).
    private(set) var isPositioning = false
    @ObservationIgnored private var appBeforePositioning: NSRunningApplication?
    private static let centerXKey = "overlayCenterX"
    private static let centerYKey = "overlayCenterY"
    /// Set on the first main-queue turn after init (see showPreview).
    @ObservationIgnored private var launched = false

    /// All layouts (built-in + the user's JSON files) in the user's order.
    private(set) var library: LayoutLibrary
    /// Id of the layout in use (see LayoutEntry); remembered. Can change while playing.
    private(set) var layoutID: String
    private static let layoutIDKey = "layoutID"
    private static let legacyPresetKey = "presetID"          // before user layouts: a BuiltInPreset raw value
    private static let layoutOrderKey = "layoutOrder"
    private static let hiddenLayoutsKey = "hiddenLayouts"
    @ObservationIgnored private var libraryWatcher: DispatchSourceFileSystemObject?

    /// Folder with the user's layout files: ~/Library/Application Support/<app>/Layouts.
    static var layoutsDirectory: URL { supportDirectory.appending(path: "Layouts") }

    /// ~/Library/Application Support/<app name>: layouts, device profiles, calibrations.
    static let supportDirectory = URL.applicationSupportDirectory.appending(path: AppInfo.name)

    @ObservationIgnored private var touchSource: MultitouchSource?
    @ObservationIgnored private var midi: MidiOutput?
    @ObservationIgnored private var controller: PlayController!
    @ObservationIgnored private let blocker = InputBlocker()
    @ObservationIgnored private var permissionTimer: Timer?
    @ObservationIgnored private let overlay = OverlayWindow()
    @ObservationIgnored private var termSource: DispatchSourceSignal?

    @ObservationIgnored let welcome = WelcomeWindow()

    /// Menu "Getting Started…" and the first launch.
    func showWelcome() { welcome.show(model: self) }

    /// Menu "About": the standard About panel (version from Info.plist) with licence and link.
    func showAbout() {
        let credits = NSMutableAttributedString(string: L("about.credits") + "\n",
                                                attributes: [.font: NSFont.systemFont(ofSize: 11)])
        credits.append(NSAttributedString(string: AppInfo.repositoryURL.absoluteString,
                                          attributes: [.link: AppInfo.repositoryURL, .font: NSFont.systemFont(ofSize: 11)]))
        credits.setAlignment(.center, range: NSRange(location: 0, length: credits.length))
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    // MARK: - Language

    /// "system" or a language code (menu: Language); remembered. The menus redraw
    /// because they read this property.
    var language: String {
        didSet {
            UserDefaults.standard.set(language, forKey: Self.languageKey)
            Localization.use(language)
        }
    }
    private static let languageKey = "appLanguage"

    // MARK: - Device

    /// Shipped device profiles + the user's (Devices folder; no menu item, see README).
    /// The profile of a device is chosen automatically by detection (owner, 2026-12-05:
    /// like AirPods, the user only sees what is connected).
    private(set) var profiles: [DeviceProfile] = DeviceProfile.load(userDirectory: AppModel.devicesDirectory)
    /// Id of the device the user picked when two or more are connected; nil = automatic.
    private(set) var chosenDeviceID: UInt64?
    private static let chosenDeviceKey = "chosenDevice"
    @ObservationIgnored private var deviceWatcher: DeviceWatcher?
    /// A device change seen while playing; applied after playing stops.
    @ObservationIgnored private var rescanPending = false

    static var devicesDirectory: URL { supportDirectory.appending(path: "Devices") }

    func profile(for device: TouchDevice) -> DeviceProfile? { DeviceProfile.match(device, in: profiles) }

    /// The connected device that plays: the one picked, else the first external one
    /// (Magic Trackpad / Mouse), else the built-in trackpad.
    var activeDevice: TouchDevice? {
        devices.first { $0.id == chosenDeviceID } ?? devices.first(where: { !$0.isBuiltIn }) ?? devices.first
    }

    /// The profile in use: the shipped (or Devices-folder) profile, with the user's own
    /// calibration on top when it is chosen, and without force when the device turned
    /// out to sense none.
    var activeProfile: DeviceProfile {
        var p = defaultProfile
        if usesCalibration, let f = activeCalibration?.force { p.force = f }   // force only; reach stays
        if forceAbsent { p.force = nil }
        return p
    }

    /// The active device's profile as shipped (Magic Trackpad values if nothing is connected).
    var defaultProfile: DeviceProfile {
        activeDevice.flatMap(profile(for:)) ?? profiles.first
            ?? DeviceProfile(id: "fallback", name: "Magic Trackpad", kind: .trackpad, familyIDs: [],
                             surfaceWidth: 156.0, surfaceHeight: 110.4,
                             reach: .init(left: 0.065, right: 0.065, bottom: 0.09, top: 0.09))
    }

    /// Name shown in the menu; "Magic Trackpad 2" etc. if several share a name.
    func deviceName(_ device: TouchDevice) -> String {
        let name = profile(for: device)?.name ?? "?"
        let same = devices.filter { profile(for: $0)?.name == name }
        guard same.count > 1, let n = same.firstIndex(of: device) else { return name }
        return n == 0 ? name : "\(name) \(n + 1)"
    }

    /// Width / height of the touch surface: as the device reports it, else its profile.
    var surfaceAspectRatio: Double {
        activeDevice?.sensorSize?.aspectRatio ?? activeProfile.aspectRatio
    }

    /// Menu (only with two or more devices connected): which one plays.
    func chooseDevice(_ device: TouchDevice) {
        guard !isActive else { return }
        chosenDeviceID = device.id
        UserDefaults.standard.set(String(device.id), forKey: Self.chosenDeviceKey)
        applyDevice()
        showPreview()
    }

    /// Re-reads the connected devices (called by DeviceWatcher). While playing, a change
    /// that keeps the playing device waits until playing stops; if the playing device
    /// is gone, playing stops first (all notes off).
    func rescanDevices() {
        guard let fresh = try? MultitouchSource() else { return }
        guard fresh.devices.map(\.id) != devices.map(\.id) else { return }
        if isActive {
            if let playing = activeDevice, fresh.devices.contains(where: { $0.id == playing.id }) {
                rescanPending = true
                return
            }
            deactivate()
        }
        if isCalibrating { cancelCalibration() }
        rescanPending = false
        touchSource?.stop()
        touchSource = fresh
        devices = fresh.devices
        let controller = self.controller!
        fresh.start { device, touches in controller.handle(device, touches) }
        applyDevice()
        if overlay.isVisible, !isActive { showPreview() }   // new aspect ratio
    }

    /// Tells the controller which device plays and that device's edge reserve.
    // MARK: - Velocity

    /// Menu "Velocity": "fixed" (the layout's velocity) or a `VelocityCurve` raw value;
    /// remembered. Default: normal.
    var velocityChoice: String {
        didSet {
            UserDefaults.standard.set(velocityChoice, forKey: Self.velocityKey)
            applyDevice()
        }
    }
    static let fixedVelocity = "fixed"
    private static let velocityKey = "velocityCurve"

    // MARK: - Aftertouch

    /// Menu "Aftertouch": "off" or an `AftertouchMode` raw value; remembered. Default: channel.
    var aftertouchChoice: String {
        didSet {
            UserDefaults.standard.set(aftertouchChoice, forKey: Self.aftertouchKey)
            applyDevice()
        }
    }
    static let aftertouchOff = "off"
    private static let aftertouchKey = "aftertouchMode"

    private var aftertouch: Aftertouch? {
        guard let mode = AftertouchMode(rawValue: aftertouchChoice), let range = activeProfile.force else { return nil }
        return Aftertouch(mode: mode, start: range.aftertouchStart, full: range.aftertouchFull)
    }

    // MARK: - MPE

    /// Menu "MPE": every layout plays MPE. Off by default: plain MIDI works with every synth
    /// (an MPE stream bends whole chords in a synth without MPE, or loses notes in one that
    /// listens to a single channel).
    var mpeEnabled: Bool {
        didSet {
            UserDefaults.standard.set(mpeEnabled, forKey: Self.mpeKey)
            controller.setMPE(mpeEnabled)
        }
    }
    private static let mpeKey = "mpeEnabled"

    /// The device's profile knows its force range (else the menu item is disabled).
    var deviceSensesForce: Bool { activeProfile.force != nil }

    /// Velocity from force when a curve is chosen and the device profile knows its force range.
    private var dynamics: Dynamics? {
        guard let curve = VelocityCurve(rawValue: velocityChoice), let range = activeProfile.force else { return nil }
        return Dynamics(curve: curve, softForce: range.soft, hardForce: range.hard)
    }

    // MARK: - Force sensing (automatic) and calibration

    /// Per device type (CalibrationStore.key): does it sense force? Decided from ordinary
    /// touches (ForceSensing) or a calibration run; remembered. Missing = not known yet.
    @ObservationIgnored private var forceVerdicts: [String: Bool] =
        UserDefaults.standard.dictionary(forKey: AppModel.forceVerdictsKey) as? [String: Bool] ?? [:]
    private static let forceVerdictsKey = "forceSensing"

    /// Per device type: use its calibration (true, the default once one exists) or the default profile.
    private var calibrationChoices: [String: Bool] =
        UserDefaults.standard.dictionary(forKey: AppModel.calibrationChoicesKey) as? [String: Bool] ?? [:]
    private static let calibrationChoicesKey = "useCalibration"

    /// The saved calibration of the active device type (nil = none yet).
    private(set) var activeCalibration: CalibrationRecord?
    private(set) var isCalibrating = false

    private var activeDeviceKey: String? { activeDevice.map(CalibrationStore.key(for:)) }

    /// The device's default profile knows force, but the device itself reports none
    /// (e.g. a MacBook with a mechanical trackpad): no Sensitivity / Aftertouch, fixed velocity.
    var forceAbsent: Bool {
        defaultProfile.force != nil && activeDeviceKey.flatMap { forceVerdicts[$0] } == false
    }

    var usesCalibration: Bool {
        activeCalibration != nil && (activeDeviceKey.flatMap { calibrationChoices[$0] } ?? true)
    }

    /// Menu "Calibration": default profile (false) or the user's own calibration (true).
    func setUseCalibration(_ on: Bool) {
        guard let key = activeDeviceKey, !isActive else { return }
        calibrationChoices[key] = on
        UserDefaults.standard.set(calibrationChoices, forKey: Self.calibrationChoicesKey)
        applyDevice()
    }

    /// Force detection decided (touch thread → main).
    func forceDetected(deviceID: UInt64, senses: Bool) {
        guard let device = devices.first(where: { $0.id == deviceID }) else { return }
        let key = CalibrationStore.key(for: device)
        guard forceVerdicts[key] != senses else { return }
        forceVerdicts[key] = senses
        UserDefaults.standard.set(forceVerdicts, forKey: Self.forceVerdictsKey)
        applyDevice()
    }

    /// Menu "Calibrate…": a guided run in the overlay window. Like playing it blocks the
    /// cursor and clicks (a hard tap would click in the app below), so it needs
    /// Accessibility; Esc cancels.
    /// Calibration measures force only, so it is offered only for devices that sense force.
    var canCalibrate: Bool { activeDevice != nil && defaultProfile.force != nil && !forceAbsent }

    func startCalibration() {
        guard !isActive, !isCalibrating, launched, canCalibrate else { return }
        finishPositioning()
        refreshPermission()
        guard accessibilityGranted, blocker.start(onEscape: { [weak self] in self?.cancelCalibration() }) else {
            requestAccessibility()
            return
        }
        previewHide?.cancel()
        overlay.setHint(nil)
        isCalibrating = true
        controller.startCalibration()
        let controller = self.controller!
        overlay.show(aspectRatio: surfaceAspectRatio) { controller.snapshot() }
    }

    func cancelCalibration() {
        guard isCalibrating else { return }
        blocker.stop()
        controller.stopCalibration()
        isCalibrating = false
        overlay.hide()
    }

    /// A run has collected everything (touch thread → main): evaluate, save, tell the user.
    func calibrationFinished(_ samples: CalibrationSamples) {
        guard isCalibrating else { return }
        blocker.stop()
        controller.stopCalibration()
        isCalibrating = false
        let message: String
        switch Calibration.evaluate(samples) {
        case .success(let force):
            if let device = activeDevice, let key = activeDeviceKey {
                let record = CalibrationRecord(
                    date: Date(),
                    appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
                    device: .init(profileName: defaultProfile.name, builtIn: device.isBuiltIn, familyID: device.familyID,
                                  macModel: MacModel.identifier, sensorWidth: device.sensorSize?.width,
                                  sensorHeight: device.sensorSize?.height),
                    force: force, samples: samples)
                do {
                    try CalibrationStore.save(record, key: key)
                    calibrationChoices[key] = true
                    UserDefaults.standard.set(calibrationChoices, forKey: Self.calibrationChoicesKey)
                    message = L("calibration.done")
                } catch {
                    message = L("calibration.saveFailed")
                }
            } else {
                message = L("calibration.saveFailed")
            }
            applyDevice()
        case .failure(.noForce):
            // Not a single soft tap showed force: this trackpad has no force sensor.
            if let key = activeDeviceKey {
                forceVerdicts[key] = false
                UserDefaults.standard.set(forceVerdicts, forKey: Self.forceVerdictsKey)
            }
            applyDevice()
            message = L("calibration.noForce")
        case .failure(let problem):
            message = L("calibration.failed \(calibrationProblemText(problem))")
        }
        overlay.show(aspectRatio: surfaceAspectRatio) { PlaySnapshot() }
        overlay.setHint(message)
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isActive, !self.isCalibrating else { return }
            self.overlay.hide()
        }
        previewHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 7, execute: work)
    }

    /// Menu: reveals the calibration file in Finder, to send it in (see README).
    func showCalibrationFile() {
        guard let key = activeDeviceKey else { return }
        let url = CalibrationStore.url(forKey: key)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func applyDevice() {
        activeCalibration = activeDeviceKey.flatMap(CalibrationStore.load(key:))
        let known = activeDeviceKey.flatMap { forceVerdicts[$0] }
        controller.setActiveDevice(activeDevice?.id, knownForce: known.map { $0 ? .present : .absent })
        controller.setDynamics(dynamics)
        controller.setAftertouch(aftertouch)
        controller.setMPEPressure(activeProfile.force.map {
            Aftertouch(mode: .channel, start: $0.aftertouchStart, full: $0.aftertouchFull) })
        let r = activeProfile.reach
        controller.setReach(ZoneFrame(x: r.left, y: r.bottom,
                                      width: max(0.1, 1 - r.left - r.right), height: max(0.1, 1 - r.bottom - r.top)))
    }

    init() {
        let saved = UserDefaults.standard.integer(forKey: Self.windowSizeKey)
        windowSizePercent = OverlayWindow.sizeChoices.contains(saved) ? saved : 60
        let savedT = UserDefaults.standard.integer(forKey: Self.transparencyKey)   // 0 if never set
        transparencyPercent = OverlayWindow.transparencyChoices.contains(savedT) ? savedT : 0
        let savedVelocity = UserDefaults.standard.string(forKey: Self.velocityKey) ?? ""
        velocityChoice = VelocityCurve(rawValue: savedVelocity) != nil || savedVelocity == Self.fixedVelocity
            ? savedVelocity : VelocityCurve.normal.rawValue
        let savedAftertouch = UserDefaults.standard.string(forKey: Self.aftertouchKey) ?? ""
        aftertouchChoice = AftertouchMode(rawValue: savedAftertouch) != nil || savedAftertouch == Self.aftertouchOff
            ? savedAftertouch : AftertouchMode.channel.rawValue
        mpeEnabled = UserDefaults.standard.bool(forKey: Self.mpeKey)
        let defaults0 = UserDefaults.standard
        let savedLanguage = defaults0.string(forKey: Self.languageKey) ?? Localization.systemChoice
        language = savedLanguage
        Localization.use(savedLanguage)
        chosenDeviceID = defaults0.string(forKey: Self.chosenDeviceKey).flatMap { UInt64($0) }
        try? FileManager.default.createDirectory(at: Self.layoutsDirectory, withIntermediateDirectories: true)
        library = LayoutLibrary(directory: Self.layoutsDirectory,
                                order: defaults0.stringArray(forKey: Self.layoutOrderKey) ?? [],
                                hidden: Set(defaults0.stringArray(forKey: Self.hiddenLayoutsKey) ?? []))
        layoutID = defaults0.string(forKey: Self.layoutIDKey)
            ?? defaults0.string(forKey: Self.legacyPresetKey).flatMap(BuiltInPreset.init).map(LayoutEntry.builtInID)
            ?? LayoutEntry.builtInID(.noteGrid)
        if library.entry(id: layoutID)?.layout == nil { layoutID = LayoutEntry.builtInID(.noteGrid) }
        overlay.sizeFraction = Double(windowSizePercent) / 100
        overlay.transparency = Double(transparencyPercent) / 100
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.centerXKey) != nil {
            overlay.center = CGPoint(x: defaults.double(forKey: Self.centerXKey),
                                     y: defaults.double(forKey: Self.centerYKey))
        }
        overlay.onPositioned = { center in
            MainActor.assumeIsolated { AppModel.shared?.positioningEnded(center) }
        }
        do {
            midi = try MidiOutput(name: AppInfo.midiSourceName)
            midiReady = true
        } catch {
            midiReady = false
        }
        controller = PlayController(layout: currentLayout, midi: midi) {
            // Touch thread → main actor.
            DispatchQueue.main.async { MainActor.assumeIsolated { AppModel.shared?.activate() } }
        } onForceVerdict: { id, senses in
            DispatchQueue.main.async { MainActor.assumeIsolated { AppModel.shared?.forceDetected(deviceID: id, senses: senses) } }
        } onCalibrationDone: { samples in
            DispatchQueue.main.async { MainActor.assumeIsolated { AppModel.shared?.calibrationFinished(samples) } }
        }
        controller.setMPE(mpeEnabled)
        do {
            let source = try MultitouchSource()
            touchSource = source
            devices = source.devices
            let controller = self.controller!
            // Touch input needs no permission (M0); it runs all the time to see the activation tap.
            source.start { device, touches in controller.handle(device, touches) }
        } catch {
            touchError = "\(error)"
        }
        applyDevice()
        deviceWatcher = DeviceWatcher { AppModel.shared?.rescanDevices() }
        // The user may grant Accessibility at any time in System Settings.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { AppModel.shared?.refreshPermission() }
        }
        // `kill` / build.sh reinstall sends SIGTERM: silence notes before exiting.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler {
            MainActor.assumeIsolated { AppModel.shared?.quit() }
            exit(0)
        }
        term.resume()
        termSource = term
        // The screen saver (it can start while playing with no touch) and display sleep
        // show the cursor again when they end; hide it again (owner, 2026-12-06).
        let reassert: @Sendable (Notification) -> Void = { _ in
            for delay in [0.0, 0.5, 1.5] {   // the system may show the cursor a moment later
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    MainActor.assumeIsolated { AppModel.shared?.reassertBlocking() }
                }
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screensaver.didstop"),
                                                            object: nil, queue: .main, using: reassert)
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main, using: reassert)
        }
        AppModel.shared = self
        if let i = CommandLine.arguments.firstIndex(of: "--demo-size"), i + 1 < CommandLine.arguments.count,
           let p = Int(CommandLine.arguments[i + 1]) {
            windowSizePercent = p          // diagnostics only; also saved
        }
        if let i = CommandLine.arguments.firstIndex(of: "--demo-preset"), i + 1 < CommandLine.arguments.count,
           let p = BuiltInPreset(rawValue: CommandLine.arguments[i + 1]) {
            selectLayout(LayoutEntry.builtInID(p))   // diagnostics only; also saved
        }
        watchLibrary()
        if let i = CommandLine.arguments.firstIndex(of: "--demo-transparency"), i + 1 < CommandLine.arguments.count,
           let t = Int(CommandLine.arguments[i + 1]) {
            transparencyPercent = t        // diagnostics only; also saved
        }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let app = AppModel.shared else { return }
                app.launched = true
                // First launch: the guide (also `--demo-welcome DIR` saves a picture of it).
                let args = CommandLine.arguments
                if let i = args.firstIndex(of: "--demo-welcome"), i + 1 < args.count {
                    app.showWelcome()
                    let url = URL(fileURLWithPath: args[i + 1]).appendingPathComponent("welcome.png")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        MainActor.assumeIsolated {
                            guard let view = app.welcome.view,
                                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                            view.cacheDisplay(in: view.bounds, to: rep)
                            try? rep.representation(using: .png, properties: [:])?.write(to: url)
                        }
                    }
                } else if !UserDefaults.standard.bool(forKey: WelcomeWindow.shownKey) {
                    // Marked only here: diagnostics runs must not use up the first launch.
                    UserDefaults.standard.set(true, forKey: WelcomeWindow.shownKey)
                    app.showWelcome()
                }
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--demo-manage"), i + 1 < CommandLine.arguments.count {
            // Diagnostics: render the Manage Layouts window into DIR/manage.png.
            let dir = URL(fileURLWithPath: CommandLine.arguments[i + 1])
            DispatchQueue.main.async { MainActor.assumeIsolated { AppModel.shared?.saveManageSnapshot(to: dir) } }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--demo-editor"), i + 2 < CommandLine.arguments.count {
            // Diagnostics: `--demo-editor LAYOUT_ID DIR` renders the editor (zone 0 selected,
            // nothing saved) into DIR/editor.png.
            let id = CommandLine.arguments[i + 1], dir = URL(fileURLWithPath: CommandLine.arguments[i + 2])
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let app = AppModel.shared else { return }
                    app.openEditor(id)
                    app.editor?.selection = 0
                    app.saveViewSnapshot(LayoutEditorView.hostingView(app: app), size: NSSize(width: 1040, height: 600),
                                         to: dir.appendingPathComponent("editor.png"))
                }
            }
        }
        if CommandLine.arguments.contains("--demo-overlay") {
            // Not during init: AppModel is created inside SwiftUI's App update, and
            // building a hosting view then aborts in AttributeGraph.
            DispatchQueue.main.async { MainActor.assumeIsolated { AppModel.shared?.showDemoOverlay() } }
        }
    }

    /// Diagnostics: shows the overlay with synthetic moving fingers, without
    /// activating (no event tap, no MIDI). Start with `open "DAW Magic Input.app" --args --demo-overlay`.
    func showDemoOverlay() {
        let start = Date()
        let layout = controller.layout
        var engine = Engine(layout: layout)
        // `--demo-calibration STEP`: the calibration instruction of that step instead of the layout.
        let args0 = CommandLine.arguments
        let demoStep = args0.firstIndex(of: "--demo-calibration").flatMap {
            $0 + 1 < args0.count ? CalibrationStep(rawValue: args0[$0 + 1]) : nil }
        overlay.show(aspectRatio: surfaceAspectRatio) {
            let t = Date().timeIntervalSince(start)
            if let demoStep {
                return PlaySnapshot(layout: .empty, touches: [Touch(id: 2, x: 0.5 + 0.3 * sin(t), y: 0.3)],
                                    calibration: CalibrationProgress(step: demoStep, stepNumber: 2, stepCount: 5, done: 3,
                                                                     waitingForLift: false))
            }
            let touches = [Touch(id: 1, x: 0.04, y: 0.1),
                           Touch(id: 2, x: 0.5 + 0.4 * sin(t), y: 0.5 + 0.4 * cos(t)),
                           Touch(id: 3, x: 0.9, y: 0.9)]
            _ = engine.process(touches)
            return PlaySnapshot(layout: layout, touches: touches,
                                litCells: engine.litCells, controlValues: engine.controlValues)
        }
        // `--demo-snapshot DIR`: save two frames 0.5 s apart, to check that it redraws.
        let args = CommandLine.arguments
        if args.contains("--demo-preview") {   // with --demo-overlay: the settings preview + banner
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { AppModel.shared?.showPreview() }
            }
        }
        if let i = args.firstIndex(of: "--demo-snapshot"), i + 1 < args.count {
            let dir = URL(fileURLWithPath: args[i + 1])
            for (n, delay) in [(1, 1.0), (2, 1.5)] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    MainActor.assumeIsolated {
                        AppModel.shared?.overlay.saveSnapshot(to: dir.appendingPathComponent("overlay-\(n).png"))
                    }
                }
            }
        }
    }

    @ObservationIgnored private var demoWindow: NSWindow?

    func saveViewSnapshot(_ view: NSView, size: NSSize, to url: URL) {
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: 100, y: 100), size: size),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFrontRegardless()
        demoWindow = window
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                guard let view = window.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: url)
            }
        }
    }

    func saveManageSnapshot(to dir: URL) {
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 520, height: 460),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = ManageLayoutsView.hostingView(model: self)
        window.orderFrontRegardless()
        demoWindow = window
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated {
                guard let view = window.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("manage.png"))
            }
        }
    }

    /// Settings preview: while not playing, a change of window size or style shows
    /// the window with the current layout for a few seconds (no MIDI, no input
    /// blocking), so the user sees the effect. Further changes restart the timer.
    /// How long a settings / layout preview stays (also said in the preview's banner).
    static let previewSeconds = 4

    func showPreview() {
        // Not during init: AppModel is created inside SwiftUI's App update, and
        // building or laying out a hosting view then aborts in AttributeGraph.
        guard !isActive, launched else { return }
        let layout = controller.layout
        overlay.show(aspectRatio: surfaceAspectRatio) { PlaySnapshot(layout: layout) }
        previewHide?.cancel()
        if isPositioning { return }   // stays until positioning ends
        // Same banner as positioning, so nobody takes the preview for playing (owner, 2026-12-05).
        overlay.setHint(L("overlay.preview \(Self.previewSeconds)"))
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isActive else { return }
            self.overlay.hide()
        }
        previewHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(Self.previewSeconds), execute: work)
    }

    /// Shows the window with the current layout; the user drags it (or moves it with
    /// the arrow keys) and ends with Return / Esc or the menu. the app becomes the
    /// active app for that time (keys must reach the window); the previous app gets
    /// the focus back afterwards.
    func startPositioning() {
        guard !isActive, !isPositioning, launched else { return }
        let front = NSWorkspace.shared.frontmostApplication
        appBeforePositioning = front == NSRunningApplication.current ? nil : front
        isPositioning = true
        showPreview()
        NSApp.activate()
        overlay.startPositioning(hint: L("overlay.positionHint"))
    }

    /// Menu: "Done Positioning".
    func finishPositioning() {
        guard isPositioning else { return }
        positioningEnded(overlay.finishPositioning())
    }

    private func positioningEnded(_ center: CGPoint) {
        guard isPositioning else { return }
        isPositioning = false
        UserDefaults.standard.set(center.x, forKey: Self.centerXKey)
        UserDefaults.standard.set(center.y, forKey: Self.centerYKey)
        if !isActive { overlay.hide() }
        appBeforePositioning?.activate()
        appBeforePositioning = nil
    }

    // MARK: - Layouts

    /// The layout for `layoutID` (Note Grid if it is gone or unreadable).
    var currentLayout: Layout {
        library.entry(id: layoutID)?.layout ?? BuiltInPreset.noteGrid.layout
    }

    /// Name shown to people: built-ins are localized, user layouts use their own name.
    func displayName(_ entry: LayoutEntry) -> String {
        switch entry.source {
        case .builtIn(let p): Self.builtInName(p)
        case .user(let file): entry.layout?.name ?? (file as NSString).deletingPathExtension
        }
    }

    static func builtInName(_ p: BuiltInPreset) -> String {
        switch p {
        case .noteGrid: L("preset.noteGrid")
        case .noteGridAndXYPad: L("preset.noteGridAndXYPad")
        case .keyboard: L("preset.keyboard")
        case .keyboardAndSliders: L("preset.keyboardAndSliders")
        case .twoKeyboards: L("preset.twoKeyboards")
        case .sliders: L("preset.sliders")
        }
    }

    /// Switches the layout (menu, Manage Layouts, Control+digit while playing).
    func selectLayout(_ id: String) {
        guard library.entry(id: id)?.layout != nil else { return }
        layoutID = id
        UserDefaults.standard.set(id, forKey: Self.layoutIDKey)
        controller.setLayout(currentLayout)
        if isActive {
            if let e = library.entry(id: id) { overlay.flash(displayName(e)) }   // which layout is now on
        } else {
            showPreview()
        }
    }

    /// Control+1 … 9, 0 while playing (slot 0 … 9).
    func selectLayout(slot: Int) {
        if let e = library.entry(forSlot: slot) { selectLayout(e.id) }
    }

    func moveLayouts(fromOffsets source: IndexSet, toOffset destination: Int) {
        library.move(fromOffsets: source, toOffset: destination)
        libraryChanged()
    }

    func setLayoutHidden(_ id: String, _ hidden: Bool) {
        library.setHidden(id, hidden)
        libraryChanged()
    }

    /// Returns the new layout's id.
    @discardableResult
    func duplicateLayout(_ id: String) throws -> String {
        guard let e = library.entry(id: id) else { return id }
        let newID = try library.duplicate(id, name: L("manage.copyName \(displayName(e))"))
        libraryChanged()
        return newID
    }

    @discardableResult
    func renameLayout(_ id: String, to name: String) throws -> String {
        let newID = try library.rename(id, to: name)
        if layoutID == id {
            layoutID = newID
            UserDefaults.standard.set(newID, forKey: Self.layoutIDKey)
        }
        libraryChanged()
        return newID
    }

    func deleteLayout(_ id: String) throws {
        try library.delete(id)
        libraryChanged()
    }

    // MARK: - Editor

    /// The layout open in the editor window (nil before the first "Edit").
    private(set) var editor: LayoutEditorModel?

    /// Prepares the editor for a layout; the caller opens the window.
    func openEditor(_ id: String) {
        guard let entry = library.entry(id: id), var layout = entry.layout else { return }
        if entry.isBuiltIn { layout.name = displayName(entry) }
        editor = LayoutEditorModel(app: self, entryID: id, isBuiltIn: entry.isBuiltIn, layout: layout)
    }

    /// A new, empty layout at the end of the list; returns its id.
    func newLayout() throws -> String {
        let id = try library.create(Layout(name: L("manage.newName"), zones: []))
        libraryChanged()
        return id
    }

    /// Saves the editor's layout. A built-in becomes the user's copy first (and stays
    /// the layout in use if it was); a new name renames the file. Returns the id and
    /// the name it was saved under.
    func saveEditedLayout(_ id: String, _ layout: Layout) throws -> (id: String, name: String) {
        guard let entry = library.entry(id: id) else { throw CocoaError(.fileNoSuchFile) }
        var targetID = id
        var toSave = layout
        if entry.isBuiltIn {
            let name = L("manage.copyName \(displayName(entry))")
            targetID = try library.duplicate(id, name: name)
            toSave.name = name
            if layoutID == id { layoutID = targetID; UserDefaults.standard.set(targetID, forKey: Self.layoutIDKey) }
        } else if entry.layout?.name != layout.name {
            targetID = try renameLayout(id, to: layout.name)
        }
        try library.update(targetID, layout: toSave)
        libraryChanged()
        return (targetID, toSave.name)
    }

    func showLayoutsFolder() {
        NSWorkspace.shared.open(Self.layoutsDirectory)
    }

    /// Re-reads the folder (files added, edited or removed in Finder / a text editor).
    func reloadLibrary() {
        library.reload()
        libraryChanged()
    }

    /// Saves order + hidden set; keeps the layout in use valid and up to date.
    private func libraryChanged() {
        let defaults = UserDefaults.standard
        defaults.set(library.order, forKey: Self.layoutOrderKey)
        defaults.set(Array(library.hidden).sorted(), forKey: Self.hiddenLayoutsKey)
        if library.entry(id: layoutID)?.layout == nil {
            layoutID = library.visible.first?.id ?? LayoutEntry.builtInID(.noteGrid)
            defaults.set(layoutID, forKey: Self.layoutIDKey)
        }
        if controller.layout != currentLayout { controller.setLayout(currentLayout) }
    }

    /// Reloads the library when something changes in its folder.
    private func watchLibrary() {
        let fd = open(Self.layoutsDirectory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete],
                                                               queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { AppModel.shared?.reloadLibrary() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        libraryWatcher = source
    }

    /// The single app model, for callbacks that cannot capture it.
    static weak var shared: AppModel?

    func refreshPermission() {
        let now = AXIsProcessTrusted()
        if now != accessibilityGranted { accessibilityGranted = now }
    }

    /// Rule (owner, 2026-12-04): no Accessibility → no MIDI. Without the permission
    /// we only show the system prompt and stay inactive.
    func activate() {
        guard !isActive, !isCalibrating else { return }
        finishPositioning()
        refreshPermission()
        guard accessibilityGranted, blocker.start(onEscape: { [weak self] in self?.deactivate() },
                                                  onShortcut: { [weak self] slot in self?.selectLayout(slot: slot) }) else {
            requestAccessibility()
            return
        }
        previewHide?.cancel()
        overlay.setHint(nil)          // a preview's banner must not stay while playing
        controller.activate()
        let controller = self.controller!
        overlay.show(aspectRatio: surfaceAspectRatio) { controller.snapshot() }
        isActive = true
    }

    /// While playing or calibrating: hide the cursor and block it again (see init).
    func reassertBlocking() {
        guard isActive || isCalibrating else { return }
        blocker.reassert()
    }

    func deactivate() {
        guard isActive else { return }
        blocker.stop()
        controller.deactivate()
        overlay.hide()
        isActive = false
        if rescanPending { rescanDevices() }
    }

    /// The welcome window's "Start Playing": close it, give the focus back to the app
    /// that had it, and play (without Accessibility this shows the prompt instead).
    func startFromWelcome() {
        welcome.close()
        NSApp.deactivate()
        activate()
    }

    /// Shows the system prompt that leads to System Settings → Accessibility.
    func requestAccessibility() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func quit() {
        cancelCalibration()
        deactivate()
        midi?.allNotesOff()
        touchSource?.stop()
    }
}
