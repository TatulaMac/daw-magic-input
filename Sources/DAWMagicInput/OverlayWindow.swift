// The overlay: a native window that is a visual map of the trackpad. A finger at
// (x, y) on the device lights up (x, y) here. It never takes focus from the DAW.
import AppKit
import Engine
import LayoutModel
import SwiftUI
import TouchInput

/// What the overlay view draws. Updated by a 60 Hz timer while the window is
/// visible. (TimelineView alone did not redraw: the Canvas inputs never changed,
/// so SwiftUI skipped it — observed by the owner 2026-12-04.)
@MainActor @Observable
final class OverlayModel {
    var snapshot = PlaySnapshot()
    /// 0 = opaque black … 1 = pure glass (menu: Transparency).
    var transparency = 0.0
    /// While positioning: the instruction shown in the middle of the window.
    var hint: String?
}

/// The overlay panel. Normally it never becomes key (it must not take focus from the
/// DAW). Only while positioning it can be dragged with the mouse from anywhere and
/// moved with the arrow keys (1 pt, Shift = 10 pt); Return or Esc ends positioning.
private final class OverlayPanel: NSPanel {
    var positioning = false {
        didSet { becomesKeyOnlyIfNeeded = !positioning }   // must take keys while positioning
    }
    var onFinishPositioning: (() -> Void)?

    override var canBecomeKey: Bool { positioning }

    override func sendEvent(_ event: NSEvent) {
        if positioning, event.type == .leftMouseDown {
            performDrag(with: event)       // drag from any point of the window
            return
        }
        super.sendEvent(event)
    }

    override func keyDown(with event: NSEvent) {
        guard positioning else { return super.keyDown(with: event) }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        var origin = frame.origin
        switch event.keyCode {
        case 123: origin.x -= step           // ←
        case 124: origin.x += step           // →
        case 125: origin.y -= step           // ↓
        case 126: origin.y += step           // ↑
        case 36, 76, 53:                     // Return, Enter, Esc
            onFinishPositioning?()
            return
        default:
            return super.keyDown(with: event)
        }
        setFrameOrigin(origin)
    }
}

@MainActor
final class OverlayWindow {
    private var panel: OverlayPanel?
    private let model = OverlayModel()
    private var timer: Timer?
    /// Where the snapshot comes from (the PlayController, or a demo source).
    private var source: (@MainActor () -> PlaySnapshot)?
    private var glass: NSGlassEffectView?
    private var backdrop: NSView?

    private var aspectRatio: Double = 1.4
    static let cornerRadius = LayoutDrawing.windowCornerRadius

    /// Window size as a share of the largest size that fits on the screen
    /// (menu: Window Size; 100 % = as large as fits). Resizes a visible window at once.
    var sizeFraction: Double = 0.6 {
        didSet { if panel?.isVisible == true { applySize() } }
    }

    /// Choices offered in the menu, in percent of the largest size.
    /// (30 % and 40 % were dropped as too small — owner, 2026-12-04.)
    static let sizeChoices = [50, 60, 70, 80, 90, 100]

    /// Choices offered in the menu, in percent.
    static let transparencyChoices = Array(stride(from: 0, through: 100, by: 10))

    /// 0 = opaque black, 1 = the system glass material alone. In between, a black
    /// layer of opacity (1 − transparency) lies over the glass, so the window fades
    /// continuously from solid to glass.
    var transparency: Double = 0 {
        didSet {
            model.transparency = transparency
            applyTransparency()
        }
    }

    var isVisible: Bool { panel?.isVisible == true }

    /// Where the window's centre sits, as a share of the usable screen area
    /// (0.5, 0.5 = centred). Set by positioning; remembered by the app.
    var center = CGPoint(x: 0.5, y: 0.5)

    /// Called when positioning ends (Return / Esc in the window), with the new centre.
    var onPositioned: ((CGPoint) -> Void)?

    private(set) var isPositioning = false
    private var flashHide: DispatchWorkItem?

    /// Shows a short text in the middle of the window for a moment (e.g. the name of
    /// the layout just switched to with Control+digit).
    func flash(_ text: String) {
        guard !isPositioning else { return }
        model.hint = text
        flashHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isPositioning else { return }
            self.model.hint = nil
        }
        flashHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    /// A text that stays in the middle of the window until cleared (e.g. "preview").
    /// Ignored while positioning, which shows its own instruction.
    func setHint(_ text: String?) {
        guard !isPositioning else { return }
        flashHide?.cancel()
        model.hint = text
    }

    /// Makes the (already shown) window draggable and key, with an instruction in it.
    func startPositioning(hint: String) {
        guard let panel else { return }
        isPositioning = true
        flashHide?.cancel()
        panel.positioning = true
        model.hint = hint
        panel.makeKeyAndOrderFront(nil)
        refreshShadow()
    }

    /// Ends positioning; returns the new centre (also stored in `center`).
    @discardableResult
    func finishPositioning() -> CGPoint {
        guard let panel, isPositioning else { return center }
        isPositioning = false
        panel.positioning = false
        model.hint = nil
        if let screen = panel.screen ?? NSScreen.main {
            let v = screen.visibleFrame
            center = CGPoint(x: (panel.frame.midX - v.minX) / v.width,
                             y: (panel.frame.midY - v.minY) / v.height)
        }
        panel.resignKey()
        refreshShadow()
        return center
    }

    func show(aspectRatio: Double, source: @escaping @MainActor () -> PlaySnapshot) {
        if panel == nil { panel = makePanel() }
        self.source = source
        model.snapshot = source()
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in
                guard let self, let source = self.source else { return }
                self.model.snapshot = source()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let wasVisible = isVisible
        let aspectChanged = self.aspectRatio != aspectRatio
        self.aspectRatio = aspectRatio
        if !wasVisible || aspectChanged { applySize() }   // e.g. another device chosen
        panel?.orderFrontRegardless()         // shows without activating the app
    }

    /// Sizes and places the window. 100 % = the largest window with the device's
    /// aspect ratio that fits into 96 % × 92 % of the usable screen area. It is placed
    /// around the saved `center`, kept fully on the screen.
    private func applySize() {
        guard let panel, let screen = NSScreen.main else { return }
        let v = screen.visibleFrame
        let full = min(v.width * 0.96, v.height * 0.92 * aspectRatio)
        let width = (full * sizeFraction).rounded()
        let height = (width / aspectRatio).rounded()
        panel.contentAspectRatio = NSSize(width: aspectRatio, height: 1)
        var x = v.minX + center.x * v.width - width / 2
        var y = v.minY + center.y * v.height - height / 2
        x = min(max(x, v.minX), v.maxX - width)
        y = min(max(y, v.minY), v.maxY - height)
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height), display: true)
        refreshShadow()
    }

    /// The system computes a borderless window's shadow from the window's visible
    /// pixels. Computed while the content was not drawn yet (or at an old size) it
    /// came out as a square behind the rounded corners (owner, 2026-12-04). So
    /// recompute it after every size/key change, once now and once after the
    /// content has been redrawn.
    private func refreshShadow() {
        guard let panel else { return }
        panel.contentView?.displayIfNeeded()
        panel.invalidateShadow()
        DispatchQueue.main.async { [weak panel] in panel?.invalidateShadow() }
    }

    func hide() {
        if isPositioning { finishPositioning() }
        model.hint = nil
        timer?.invalidate()
        timer = nil
        source = nil
        panel?.orderOut(nil)
    }

    /// Diagnostics: writes what the window currently shows to a PNG file.
    /// (The glass material itself is composited by the system and does not appear.)
    func saveSnapshot(to url: URL) {
        guard let view = panel?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    private func makePanel() -> OverlayPanel {
        // Borderless, so the glass can fill the whole window like a Dock-style surface.
        let panel = OverlayPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = AppInfo.name
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false       // the app is never the active one
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false   // only while positioning (OverlayPanel)
        panel.onFinishPositioning = { [weak self] in
            guard let self else { return }
            self.onPositioned?(self.finishPositioning())
        }
        // Layers, bottom to top: system glass, black backdrop (fades it), the drawing.
        // Built once; changing the transparency only changes the backdrop's opacity
        // and hides the glass at 0 %. (Moving the hosting view in and out of a glass
        // view left the opaque window black — owner, 2026-12-04.)
        // The root clips everything to the window's rounded shape, so no corner pixel
        // outside it can be drawn (and none ends up in the shadow).
        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = Self.cornerRadius
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        panel.contentView = root
        let glass = NSGlassEffectView(frame: root.bounds)
        glass.style = .regular
        glass.cornerRadius = Self.cornerRadius
        let backdrop = NSView(frame: root.bounds)
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = NSColor.black.cgColor
        backdrop.layer?.cornerRadius = Self.cornerRadius
        backdrop.layer?.cornerCurve = .continuous
        let hosting = NSHostingView(rootView: OverlayView(model: model))
        hosting.frame = root.bounds
        hosting.wantsLayer = true
        hosting.layer?.cornerRadius = Self.cornerRadius
        hosting.layer?.cornerCurve = .continuous
        hosting.layer?.masksToBounds = true
        for v in [glass, backdrop, hosting] as [NSView] {
            v.autoresizingMask = [.width, .height]
            root.addSubview(v)
        }
        self.glass = glass
        self.backdrop = backdrop
        self.panel = panel
        applyTransparency()
        return panel
    }

    private func applyTransparency() {
        glass?.isHidden = transparency <= 0
        backdrop?.alphaValue = 1 - transparency
        refreshShadow()
    }
}

struct OverlayView: View {
    let model: OverlayModel

    var body: some View {
        let snapshot = model.snapshot   // read here so Observation tracks it
        let transparency = model.transparency
        Canvas { ctx, size in
            LayoutDrawing(transparency: transparency)
                .draw(snapshot.layout, in: &ctx, size: size, litCells: snapshot.litCells,
                      controlValues: snapshot.controlValues, touches: snapshot.touches)
        }
        .padding(LayoutDrawing.padding)
        .overlay {
            if let hint = snapshot.calibration.map(calibrationText) ?? model.hint {
                Text(hint)
                    .font(.system(size: 14, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(.black.opacity(0.75), in: .rect(cornerRadius: 12))
                    .padding(24)
                    .allowsHitTesting(false)
            }
        }
    }
}
