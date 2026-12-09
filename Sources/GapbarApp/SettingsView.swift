import SwiftUI
import GapbarCore

/// Observable state for the Settings window: desired sliders, live drift
/// status, and a diagnostics readout. Actions are small synchronous calls
/// into GapbarCore (the `defaults` round-trip is milliseconds; acceptable on
/// the main actor for button-driven refreshes — the 30 s poll stays off-main).
@Observable
@MainActor
final class SettingsModel {
    var spacing: Int
    var padding: Int
    var drift: DriftDetector.DriftStatus
    var capability: BackendCapability
    var snapshot: SpacingSnapshot?
    var lastApplyMessage: String?

    private let backend: any SpacingBackend
    private let desiredStore: any DesiredStore
    private let coordinator: ApplyCoordinator
    let checkForUpdates: () -> Void

    init(backend: any SpacingBackend, desiredStore: any DesiredStore, coordinator: ApplyCoordinator,
         checkForUpdates: @escaping () -> Void) {
        self.backend = backend
        self.desiredStore = desiredStore
        self.coordinator = coordinator
        self.checkForUpdates = checkForUpdates

        let desired = desiredStore.load()
        self.spacing = desired?.spacing ?? SpacingValues.appleDefaultSpacing
        self.padding = desired?.padding ?? SpacingValues.appleDefaultPadding
        self.capability = backend.capability
        self.drift = DriftDetector(backend: backend, desiredStore: desiredStore).check()
        self.snapshot = try? backend.read()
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

                HStack {
                    ForEach([("Default 16/16", SpacingValues.appleDefault),
                             ("Compact 8/8", .compact),
                             ("Tight 4/4", .tight)], id: \.0) { preset in
                        Button(preset.0) { model.applyPreset(preset.1) }
                    }
                    Spacer()
                }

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