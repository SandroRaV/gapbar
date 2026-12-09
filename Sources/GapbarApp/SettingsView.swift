import SwiftUI
import AppKit
import GapbarCore

/// One row of the relaunch picker: a running third-party app the user may
/// quit + relaunch so its menu bar icon re-reads the spacing keys.
struct RelaunchCandidate: Identifiable, Hashable {
    let bundleID: String
    let displayName: String
    var id: String { bundleID }
}

/// Observable state for the Settings window: desired sliders, live drift
/// status, the relaunch picker, and a diagnostics readout. Actions are small
/// synchronous calls into GapbarCore (the `defaults` round-trip is
/// milliseconds; acceptable on the main actor for button-driven refreshes —
/// the 30 s poll stays off-main). The relaunch itself (which waits up to 5 s
/// per app for a graceful exit) hops off-main via `Task.detached`.
@Observable
@MainActor
final class SettingsModel {
    var spacing: Int
    var padding: Int
    var drift: DriftDetector.DriftStatus
    var capability: BackendCapability
    var snapshot: SpacingSnapshot?
    var lastApplyMessage: String?

    // Relaunch picker state (the guidance text promises "Gapbar can relaunch
    // third-party apps for you" — this is the UI that makes it true).
    var relaunchSheetPresented = false
    var relaunchRunning = false
    var relaunchCandidates: [RelaunchCandidate] = []
    var relaunchSelection: Set<String> = []

    private let backend: any SpacingBackend
    private let desiredStore: any DesiredStore
    private let coordinator: ApplyCoordinator
    private let restarter: ProcessRestarter
    let hiding: HidingController
    let checkForUpdates: () -> Void

    // MARK: Menu bar hiding (overflow pusher, M3/v2)

    var hidingEnabled: Bool {
        didSet { hiding.setEnabled(hidingEnabled) }
    }
    var hoverToExpand: Bool {
        didSet { hiding.settings.hoverToExpand = hoverToExpand }
    }
    var autoCollapseDelay: TimeInterval {
        didSet { hiding.settings.autoCollapseDelay = autoCollapseDelay }
    }
    var hidingSupported: Bool { hiding.capability.supported }
    var hidingNote: String? { hiding.capability.note }

    init(backend: any SpacingBackend, desiredStore: any DesiredStore, coordinator: ApplyCoordinator,
         hiding: HidingController,
         restarter: ProcessRestarter = ProcessRestarter(),
         checkForUpdates: @escaping () -> Void) {
        self.backend = backend
        self.desiredStore = desiredStore
        self.coordinator = coordinator
        self.restarter = restarter
        self.hiding = hiding
        self.checkForUpdates = checkForUpdates

        let desired = desiredStore.load()
        self.spacing = desired?.spacing ?? SpacingValues.appleDefaultSpacing
        self.padding = desired?.padding ?? SpacingValues.appleDefaultPadding
        self.capability = backend.capability
        self.drift = DriftDetector(backend: backend, desiredStore: desiredStore).check()
        self.snapshot = try? backend.read()
        self.hidingEnabled = hiding.settings.enabled
        self.hoverToExpand = hiding.settings.hoverToExpand
        self.autoCollapseDelay = hiding.settings.autoCollapseDelay
    }

    var desired: SpacingValues? { desiredStore.load() }

    var renderedSpacing: Int? { snapshot?.effectiveSpacing }
    var renderedPadding: Int? { snapshot?.effectivePadding }

    func apply() {
        do {
            let report = try coordinator.apply(SpacingValues(spacing: spacing, padding: padding))
            switch report.result {
            case .appliedVerified:
                lastApplyMessage = "Written and verified. \(report.guidance.first ?? "")"
            case .writtenUnverified(let reason):
                lastApplyMessage = "Written but NOT verified: \(reason)"
            case .failed(let reason):
                lastApplyMessage = "Write failed: \(reason)"
            }
        } catch {
            lastApplyMessage = "Apply failed: \(error)"
        }
        refresh()
    }

    func reset() {
        do {
            try backend.resetToDefaults()
            desiredStore.clear()
            lastApplyMessage = "Reset to Apple defaults (16 / 16). Relaunch affected apps or log out to re-space."
        } catch {
            lastApplyMessage = "Reset failed: \(error)"
        }
        refresh()
    }

    func applyPreset(_ values: SpacingValues) {
        spacing = values.spacing
        padding = values.padding
    }

    func refresh() {
        drift = DriftDetector(backend: backend, desiredStore: desiredStore).check()
        snapshot = try? backend.read()
    }

    // MARK: - Relaunch picker

    /// Snapshot the running third-party apps for the sheet. Gapbar excludes
    /// itself; Gapbar cannot know which apps own status items without
    /// Accessibility permission (deliberately none in v1), so the list is
    /// "all third-party apps" and the user picks.
    func openRelaunchSheet() {
        let own = Bundle.main.bundleIdentifier
        relaunchCandidates = restarter.thirdPartyRunningBundleIdentifiers()
            .filter { $0 != own }
            .map { id in
                RelaunchCandidate(
                    bundleID: id,
                    displayName: NSRunningApplication.runningApplications(withBundleIdentifier: id)
                        .first?.localizedName ?? id
                )
            }
        relaunchSelection = []
        relaunchRunning = false
        relaunchSheetPresented = true
    }

    /// Quit + relaunch the selected apps. Runs off-main (each app gets up to
    /// 5 s to exit gracefully); nothing is ever relaunched automatically —
    /// the user picks, per `ApplyCoordinator`'s rule.
    func relaunchSelected() async {
        let ids = Array(relaunchSelection)
        guard !ids.isEmpty, !relaunchRunning else { return }
        let restarter = self.restarter
        relaunchRunning = true
        let outcomes = await Task.detached(priority: .userInitiated) {
            restarter.relaunch(ids)
        }.value
        relaunchRunning = false
        relaunchSheetPresented = false
        lastApplyMessage = Self.relaunchMessage(for: outcomes)
        refresh()
    }

    private static func relaunchMessage(for outcomes: [String: ProcessRestarter.RelaunchOutcome]) -> String {
        var relaunched = 0
        var problems: [String] = []
        for (bundleID, outcome) in outcomes {
            switch outcome {
            case .relaunched:
                relaunched += 1
            case .notRunning:
                problems.append("\(bundleID) quit in the meantime")
            case .refusedSystemApp:
                problems.append("\(bundleID) is a system app (refused)")
            case .failed(let reason):
                problems.append("\(bundleID): \(reason)")
            }
        }
        var message = "Relaunched \(relaunched) app\(relaunched == 1 ? "" : "s") — "
            + "their menu bar icons re-read the spacing keys at launch."
        if !problems.isEmpty {
            message += " Not relaunched: " + problems.joined(separator: "; ") + "."
        }
        return message
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.capability.supported {
                    Label(model.capability.note ?? "Not supported on this OS yet", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }

                firstRunBanner

                GroupBox("Spacing") {
                    sliderRow(
                        title: "Icon spacing",
                        value: $model.spacing,
                        range: SpacingValues.spacingRange,
                        rendered: model.renderedSpacing
                    )
                    sliderRow(
                        title: "Selection padding",
                        value: $model.padding,
                        range: SpacingValues.paddingRange,
                        rendered: model.renderedPadding
                    )
                }

                GroupBox("Presets") {
                    HStack {
                        ForEach([("Default 16/16", SpacingValues.appleDefault),
                                 ("Compact 8/8", .compact),
                                 ("Tight 4/4", .tight)], id: \.0) { preset in
                            Button(preset.0) { model.applyPreset(preset.1) }
                        }
                        Spacer()
                    }
                }

                hidingSection

                driftSection

                if let message = model.lastApplyMessage {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button("Reset to Apple Defaults", role: .destructive) { model.reset() }
                    Spacer()
                    Button("Check for Updates…") { model.checkForUpdates() }
                    Button("Relaunch apps…") { model.openRelaunchSheet() }
                    Button("Apply") { model.apply() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!model.capability.supported)
                }

                diagnostics

                Text("No permissions required — Gapbar writes two documented-by-behaviour preference keys and nothing else.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .sheet(isPresented: $model.relaunchSheetPresented) {
            RelaunchSheet(model: model)
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var firstRunBanner: some View {
        if model.desired == nil {
            Label {
                Text("Gapbar hasn't applied anything yet. Your menu bar currently renders spacing \(model.renderedSpacing ?? 16) — Apple's default is 16.")
            } icon: {
                Image(systemName: "sparkles")
            }
            .font(.callout)
        }
    }

    @ViewBuilder
    private var hidingSection: some View {
        GroupBox("Menu bar hiding") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Hide menu bar items (a small arrow stays visible)", isOn: $model.hidingEnabled)
                    .disabled(!model.hidingSupported)
                Toggle("Expand when the mouse rests near the arrow", isOn: $model.hoverToExpand)
                    .disabled(!model.hidingSupported)
                Picker("Collapse again after", selection: $model.autoCollapseDelay) {
                    ForEach([TimeInterval(5), 10, 30, 60], id: \.self) { secs in
                        Text(secs == 60 ? "1 minute" : "\(Int(secs)) seconds").tag(secs)
                    }
                }
                .disabled(!model.hidingSupported)
                Text("Toggle any time with ⌃⌥⌘C; right-click the arrow for a menu. Drag the arrow with ⌘ to position it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if model.hidingSupported {
                    Text("Hiding moves the whole menu bar through undocumented overflow behaviour — it may change or stop working with a macOS update.")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else if let note = model.hidingNote {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func sliderRow(title: String, value: Binding<Int>, range: ClosedRange<Int>, rendered: Int?) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value.wrappedValue)")
                    .monospacedDigit()
                    .frame(width: 28, alignment: .trailing)
                if let rendered {
                    Text("(system: \(rendered))")
                        .font(.caption)
                        .foregroundStyle(rendered == value.wrappedValue ? Color.secondary : Color.orange)
                }
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }), in: Double(range.lowerBound)...Double(range.upperBound))
        }
    }

    @ViewBuilder
    private var driftSection: some View {
        GroupBox("Status") {
            switch model.drift {
            case .notYetApplied:
                Text("Nothing applied by Gapbar yet.")
                    .foregroundStyle(.secondary)
            case .inSync(let desired):
                Label("In sync — desired \(desired.spacing) / \(desired.padding).", systemImage: "checkmark.circle")
                    .foregroundStyle(.green)
            case .externallyChanged(let actual, let desired):
                VStack(alignment: .leading) {
                    Label {
                        Text("Spacing was changed externally (system: \(actual.effectiveSpacing ?? 16) / \(actual.effectivePadding ?? 16); Gapbar wants \(desired.spacing) / \(desired.padding)). Re-apply?")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .foregroundStyle(.orange)
                    Button("Re-apply Gapbar's values") { model.apply() }
                }
            case .unreadable(let reason):
                Label("Could not read system keys: \(reason)", systemImage: "xmark.octagon")
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private var diagnostics: some View {
        DisclosureGroup("Diagnostics") {
            VStack(alignment: .leading, spacing: 4) {
                let os = OSInfo.current()
                Text("macOS \(os.shortString) — capability: \(model.capability.supported ? "supported" : "unsupported")")
                if let note = model.capability.note { Text(note).foregroundStyle(.secondary) }
                if let snapshot = model.snapshot {
                    ForEach(PrefDomain.allCases, id: \.self) { domain in
                        Text("\(domain.rawValue): spacing \(Self.fmt(snapshot.spacing, domain)), padding \(Self.fmt(snapshot.padding, domain))")
                            .font(.caption)
                            .monospacedDigit()
                    }
                }
                Text("Run `gapbar doctor` for the full bug-report artifact.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }

    /// `Int??` (dictionary subscript of `Int?`) → display string, flattening
    /// "key absent in this domain" explicitly.
    private static func fmt(_ values: [PrefDomain: Int?], _ domain: PrefDomain) -> String {
        if let value = values[domain] ?? nil { return String(value) }
        return "absent"
    }
}

/// The relaunch picker: each app's own AppKit re-reads the spacing keys at
/// launch (M0 verdict — restarting MenuBarAgent/ControlCenter/SystemUIServer
/// never re-spaces running items), so quitting + relaunching an app is the
/// verified "re-space now" path. Destructive by nature: the user picks the
/// apps, nothing is automatic.
private struct RelaunchSheet: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Relaunching an app makes its menu bar icon re-read the spacing keys. Pick the running apps whose icons should move — Gapbar quits each one (gracefully) and relaunches it.")
                .font(.callout)
                .foregroundStyle(.secondary)

            List {
                ForEach(model.relaunchCandidates) { candidate in
                    Toggle(isOn: isOn(candidate.bundleID)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.displayName)
                            Text(candidate.bundleID)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(minWidth: 400, minHeight: 220)

            HStack {
                Button("Select all") { model.relaunchSelection = Set(model.relaunchCandidates.map(\.bundleID)) }
                Button("Clear") { model.relaunchSelection = [] }
                Spacer()
                Button("Cancel") { model.relaunchSheetPresented = false }
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.relaunchRunning)
                Button {
                    Task { await model.relaunchSelected() }
                } label: {
                    if model.relaunchRunning {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Relaunch selected")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.relaunchSelection.isEmpty || model.relaunchRunning)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func isOn(_ bundleID: String) -> Binding<Bool> {
        Binding(
            get: { model.relaunchSelection.contains(bundleID) },
            set: { on in
                if on { model.relaunchSelection.insert(bundleID) } else { model.relaunchSelection.remove(bundleID) }
            }
        )
    }
}