import AppKit
import Carbon

/// Drives the overflow-pusher hiding mechanism (`HidingMechanism.overflowPusher`).
///
/// Two status items: an arrow (created first, therefore rightmost, always
/// visible) and a pusher (created second, to its left). Collapsed, the pusher
/// is inflated to just under the width at which macOS drops a status item —
/// half the narrowest display width, minus a margin: the system then draws it
/// nowhere, but everything to its left disappears with it. Expanded, the
/// pusher deflates back to a small visible handle and the bar is normal.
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
        // Unique autosave names: ⌘-dragged positions persist, never colliding
        // with other hiders' tables or GapbarHideLab's.
        arrowItem?.autosaveName = "Gapbar.arrow"
        pusherItem?.autosaveName = "Gapbar.pusher"
        // ⌘-dragging an item off the bar is persisted by macOS via its
        // autosave name; both items are Gapbar's whole UI, so bring them back.
        arrowItem?.isVisible = true
        pusherItem?.isVisible = true

        arrowItem?.button?.target = self
        arrowItem?.button?.action = #selector(arrowClicked)
        arrowItem?.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        state = .expanded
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
        applyState()
        if scheduleAutoCollapse { scheduleAutoCollapseTimer() } else { cancelAutoCollapse() }
        print("[Gapbar.hiding] state=\(newState)")
    }

    private func applyState() {
        guard let pusherItem else { return }
        let collapsed = state == .collapsed
        // Never set pusherItem.isVisible = false: an item that is not in the
        // bar cannot push. Hiding the pusher means inflating it (the system
        // drops it) — and its glyph MUST go while inflated, because a status
        // item button centres its image in the item's width, so a 736 pt item
        // would paint the handle mid-bar.
        pusherItem.length = collapsed ? shoveLength : NSStatusItem.variableLength
        pusherItem.button?.image = collapsed ? nil : Self.handleImage()
        arrowItem?.button?.image = Self.symbol(
            collapsed ? "chevron.right" : "chevron.left",
            collapsed ? "Expand hidden menu bar items" : "Collapse menu bar items")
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

    /// A missing SF Symbol yields a nil image, which leaves a zero-width,
    /// invisible status item the user can neither find nor drag — so always
    /// fall back to a glyph we draw ourselves.
    private static func symbol(_ name: String, _ description: String) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: description) ?? handleImage()
    }

    /// The pusher's drag handle: a thin vertical bar. It has to stay visible
    /// while the pusher is deflated, because an invisible status item cannot
    /// be ⌘-dragged into position.
    private static func handleImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 5, height: 13), flipped: false) { rect in
            NSColor.black.setFill()
            let x = rect.midX - 1
            NSBezierPath(roundedRect: NSRect(x: x, y: rect.minY, width: 2, height: rect.height),
                         xRadius: 1, yRadius: 1).fill()
            return true
        }
        image.isTemplate = true
        return image
    }
}