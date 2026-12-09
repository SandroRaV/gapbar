import AppKit
import Carbon

/// Drives the overflow-pusher hiding mechanism (`HidingMechanism.overflowPusher`).
///
/// Two status items: an arrow (created first, therefore rightmost, always
/// visible) and a pusher (created second, to its left). Collapsed, the pusher
/// is inflated to just under the width at which macOS drops a status item —
/// half the narrowest display width, minus a margin: the system then draws it
/// nowhere, but everything to its left disappears with it. Expanded, the
/// pusher deflates back to nothing visible — it never carries a glyph (an
/// inflated button would centre any image mid-bar, and a visible handle when
/// deflated was bar noise) — and the arrow is the hiding UI's whole face.
///
/// Ported from the on-device-verified GapbarHideLab spike (M3/v2 step 3) and
/// adds what a product needs on top: hot key, hover-to-expand with dwell,
/// auto-collapse, settings persistence, screen-change re-application.
/// Mechanism notes and measurements: docs/RESEARCH.md (cliff measured at
/// 756 pt on a 1512 pt display; 730–736 pt reliably "not drawn but pushes").
///
/// Nothing here is enabled unless `HidingCapability` says the OS supports it
/// AND the user turned hiding on — it is off by default.
@MainActor
public final class HidingController: NSObject {
    public enum State: Equatable { case disabled, expanded, collapsed }
    public private(set) var state: State = .disabled

    public let capability: HidingCapability
    public var settings: HidingSettings {
        didSet { settings.save() }
    }

    private var arrowItem: NSStatusItem?
    private var pusherItem: NSStatusItem?
    private var hoverMonitor: Any?
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?
    private var dwellTimer: Timer?
    private var autoCollapseTimer: Timer?

    /// Half-width drop cliff, measured: an item at narrowest/2 reaches it.
    /// Stay a clear 20 pt under — the spike measured 10000 dropped without
    /// pushing, 730 not-drawn-but-pushing, 500 drawn with a weak push.
    nonisolated public static func shoveLength(narrowestDisplayWidth: CGFloat) -> CGFloat {
        (narrowestDisplayWidth / 2) - 20
    }

    private var shoveLength: CGFloat {
        Self.shoveLength(narrowestDisplayWidth:
            NSScreen.screens.map(\.frame.width).min() ?? 1512)
    }

    /// The Carbon callback cannot capture; it hops through this weak link.
    private static weak var shared: HidingController?

    public init(capability: HidingCapability, settings: HidingSettings = .load()) {
        self.capability = capability
        self.settings = settings
        super.init()
        Self.shared = self
    }

    // MARK: - Lifecycle

    /// Creates the status items and installs the monitors. No-op unless the
    /// capability is supported and hiding is enabled in settings.
    public func start() {
        guard capability.supported, settings.enabled, arrowItem == nil else { return }
        let bar = NSStatusBar.system
        // Created right-to-left: arrow first (rightmost), pusher second.
        arrowItem = bar.statusItem(withLength: NSStatusItem.variableLength)
        pusherItem = bar.statusItem(withLength: NSStatusItem.variableLength)
        // The arrow keeps a unique autosave name so a ⌘-dragged position
        // persists, never colliding with other hiders' tables or
        // GapbarHideLab's. The pusher carries no glyph and cannot be grabbed,
        // so it needs neither a name nor a saved position — the wall sits
        // wherever item creation puts it, right next to the arrow.
        arrowItem?.autosaveName = "Gapbar.arrow"
        arrowItem?.isVisible = true
        pusherItem?.isVisible = true

        arrowItem?.button?.target = self
        arrowItem?.button?.action = #selector(arrowClicked)
        arrowItem?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        // Restore how the user left the bar: the pusher only exists while the
        // app runs, so this is the only sense in which hiding "remembers".
        state = settings.collapsed ? .collapsed : .expanded
        applyState()
        installHoverMonitor()
        registerHotKey()
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        print("[Gapbar.hiding] started (shoveLength=\(Int(shoveLength)))")
    }

    /// Tears everything down: items leave the bar, monitors and hot key go.
    public func stop() {
        guard arrowItem != nil else { return }
        cancelAutoCollapse()
        dwellTimer?.invalidate(); dwellTimer = nil
        if let hoverMonitor { NSEvent.removeMonitor(hoverMonitor) }
        hoverMonitor = nil
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        if let hotKeyHandlerRef { RemoveEventHandler(hotKeyHandlerRef) }
        hotKeyHandlerRef = nil
        NotificationCenter.default.removeObserver(self)
        if let arrowItem { NSStatusBar.system.removeStatusItem(arrowItem) }
        if let pusherItem { NSStatusBar.system.removeStatusItem(pusherItem) }
        arrowItem = nil
        pusherItem = nil
        state = .disabled
        print("[Gapbar.hiding] stopped")
    }

    /// Master switch from the settings UI.
    public func setEnabled(_ enabled: Bool) {
        settings.enabled = enabled
        if enabled { start() } else { stop() }
    }

    // MARK: - State

    public func toggle() {
        guard state != .disabled else { return }
        setState(state == .collapsed ? .expanded : .collapsed, scheduleAutoCollapse: true)
    }

    private func setState(_ newState: State, scheduleAutoCollapse: Bool) {
        guard newState != state else { return }
        state = newState
        // Persist every transition (the settings struct saves itself via the
        // controller's didSet): whatever the bar looks like when the app is
        // quit, crashed, or the machine reboots is what start() restores.
        settings.collapsed = newState == .collapsed
        applyState()
        if scheduleAutoCollapse { scheduleAutoCollapseTimer() } else { cancelAutoCollapse() }
        print("[Gapbar.hiding] state=\(newState)")
    }

    private func applyState() {
        guard let pusherItem else { return }
        let collapsed = state == .collapsed
        // Never set pusherItem.isVisible = false: an item that is not in the
        // bar cannot push. Hiding the pusher means inflating it (the system
        // drops it). The pusher's button never carries an image in either
        // state: a status item button centres its image in the item's width,
        // so an inflated 736 pt button would paint any glyph mid-bar — and a
        // visible handle while deflated was just a stray "|" on the menu bar.
        pusherItem.length = collapsed ? shoveLength : NSStatusItem.variableLength
        arrowItem?.button?.image = Self.chevron(pointsRight: collapsed)
    }

    private func scheduleAutoCollapseTimer() {
        cancelAutoCollapse()
        guard state == .expanded, settings.autoCollapseDelay > 0 else { return }
        autoCollapseTimer = Timer.scheduledTimer(
            withTimeInterval: settings.autoCollapseDelay, repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                self?.setState(.collapsed, scheduleAutoCollapse: false)
            }
        }
    }

    private func cancelAutoCollapse() {
        autoCollapseTimer?.invalidate()
        autoCollapseTimer = nil
    }

    // MARK: - Input

    @objc private func arrowClicked() {
        guard let event = NSApp.currentEvent else { toggle(); return }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            popUpMenu()
        } else {
            toggle()
        }
    }

    /// Attaching the menu makes the next click open it; detach right
    /// afterwards so a plain left click keeps toggling.
    private func popUpMenu() {
        guard let arrowItem else { return }
        let menu = NSMenu()
        let toggleItem = NSMenuItem(
            title: state == .collapsed ? "Show hidden items" : "Hide menu bar items",
            action: #selector(menuToggle), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)
        arrowItem.menu = menu
        arrowItem.button?.performClick(nil)
        arrowItem.menu = nil
    }

    @objc private func menuToggle() { toggle() }

    private func installHoverMonitor() {
        hoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMouseMoved() }
        }
    }

    private func handleMouseMoved() {
        guard settings.hoverToExpand, state == .collapsed,
              let button = arrowItem?.button, let window = button.window else { return }
        let mouse = NSEvent.mouseLocation
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        // Generous zone: the arrow plus 80 pt to its left — that is where the
        // hidden icons used to be, so the hand goes there naturally.
        let zone = NSRect(x: rect.minX - 80, y: rect.minY - 6,
                          width: rect.width + 80, height: rect.height + 12)
        if zone.contains(mouse) { startDwell() } else { cancelDwell() }
    }

    private func startDwell() {
        guard dwellTimer == nil else { return }
        dwellTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) {
            [weak self] _ in
            Task { @MainActor in
                guard let self, self.state == .collapsed else { return }
                self.dwellTimer = nil
                self.setState(.expanded, scheduleAutoCollapse: true)
            }
        }
    }

    private func cancelDwell() {
        dwellTimer?.invalidate()
        dwellTimer = nil
    }

    private func registerHotKey() {
        // ⌃⌥⌘C: no Accessibility permission needed (Carbon hot keys are
        // system-routed), sandbox-safe.
        let hotKeyID = EventHotKeyID(signature: OSType(0x47415043), id: 1) // 'GAPC'
        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        RegisterEventHotKey(UInt32(kVK_ANSI_C), modifiers, hotKeyID,
                            GetApplicationEventTarget(), 0, &hotKeyRef)
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        // Non-capturing closure → C function pointer. Carbon calls it on the
        // main thread; hop to the MainActor via the weak shared link.
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            MainActor.assumeIsolated {
                HidingController.shared?.toggle()
            }
            return noErr
        }, 1, &spec, nil, &hotKeyHandlerRef)
    }

    @objc private func screenParametersChanged() {
        // Display layout changed, so the drop threshold moved with it.
        applyState()
    }

    // MARK: - Glyphs

    /// The arrow's glyph: the SF Symbol when the system provides it, else a
    /// hand-drawn chevron. A nil image would leave the item zero-width —
    /// invisible, un-clickable, and impossible to find — so there is always
    /// a fallback. (The old fallback was the pusher's thin-bar handle; that
    /// glyph is gone from the bar entirely, so nothing may fall back to it.)
    private static func chevron(pointsRight: Bool) -> NSImage {
        let name = pointsRight ? "chevron.right" : "chevron.left"
        let description = pointsRight
            ? "Expand hidden menu bar items"
            : "Collapse menu bar items"
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: description) {
            return image
        }
        return drawnChevron(pointsRight: pointsRight)
    }

    /// A minimal "<" / ">" stroke, drawn rather than looked up, as the
    /// always-present arrow fallback.
    private static func drawnChevron(pointsRight: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 13, height: 13), flipped: false) { rect in
            NSColor.black.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 2
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            let tipX = pointsRight ? rect.maxX - 4 : rect.minX + 4
            let baseX = pointsRight ? rect.minX + 4 : rect.maxX - 4
            path.move(to: NSPoint(x: baseX, y: rect.maxY - 3))
            path.line(to: NSPoint(x: tipX, y: rect.midY))
            path.line(to: NSPoint(x: baseX, y: rect.minY + 3))
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}