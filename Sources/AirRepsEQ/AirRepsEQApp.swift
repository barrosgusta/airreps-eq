import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@main
enum AirRepsEQMain {
    static func main() {
        let arguments = CommandLine.arguments
        if (3...4).contains(arguments.count), arguments[1] == "--read" {
            let number = arguments.count == 4 ? Int(arguments[3]) : 101
            guard let slot = CustomSlot.allCases.first(where: { $0.number == number }) else {
                fputs("Choose Custom 101 through 104.\n", stderr)
                exit(EXIT_FAILURE)
            }
            runCLI(named: arguments[2]) { try printJSON(await $0.slotEQ(slot)) }
            return
        }
        #if AIRREPS_HARDWARE_TEST
        if arguments.count == 5 && arguments[1] == "--test-slot" {
            guard let slot = CustomSlot.allCases.first(where: { $0.number == Int(arguments[3]) }) else {
                fputs("Choose Custom 101 through 104.\n", stderr)
                exit(EXIT_FAILURE)
            }
            let backup = URL(fileURLWithPath: arguments[4])
            runCLI(named: arguments[2]) { try await testSlot(slot, with: $0, backup: backup) }
            return
        }
        #endif
        AirRepsEQApp.main()
    }

    private static func runCLI(named name: String, operation: @escaping (Bluetooth) async throws -> Void) {
        let bluetooth = Bluetooth()
        bluetooth.autoRead = false
        var started = false
        var connectionAttempted = false
        let devices = bluetooth.$devices.sink { devices in
            guard !connectionAttempted, let match = devices.first(where: {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
            }) else { return }
            connectionAttempted = true
            DispatchQueue.main.async { bluetooth.connect(match.id) }
        }
        let ready = bluetooth.$ready.sink { ready in
            guard ready, !started else { return }
            started = true
            Task { @MainActor in
                do {
                    try await operation(bluetooth)
                    bluetooth.disconnect()
                    exit(EXIT_SUCCESS)
                } catch {
                    fputs(error.localizedDescription + "\n", stderr)
                    fputs(bluetooth.diagnostics.joined(separator: "\n") + "\n", stderr)
                    bluetooth.disconnect()
                    exit(EXIT_FAILURE)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 18) {
            guard !started else { return }
            fputs(bluetooth.status + "\n", stderr)
            exit(EXIT_FAILURE)
        }
        bluetooth.scan()
        withExtendedLifetime((devices, ready)) { RunLoop.main.run() }
    }

    private static func printJSON(_ reply: RACE.EQReply) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        print(String(decoding: try encoder.encode(reply), as: UTF8.self))
    }

    #if AIRREPS_HARDWARE_TEST
    private static func testSlot(_ slot: CustomSlot, with bluetooth: Bluetooth, backup: URL) async throws {
        let baseline = try await bluetooth.snapshot(slot)
        try JSONEncoder().encode(baseline).write(to: backup, options: .withoutOverwriting)
        var profile = slot == .third ? EQProfile.flat : EQProfile(bands: [EQBand(frequency: 1000, gain: 0, q: 2)])
        profile.bands[slot == .third ? 5 : 0].gain = -1
        let candidate = try SlotRecords(profile, slot: slot)
        guard baseline.records != candidate else { throw EQError.device("Test EQ matches the original slot.") }
        try await bluetooth.preview(candidate.coefficients)
        do {
            let afterPreview = try await bluetooth.snapshot(slot)
            guard afterPreview.records == baseline.records else {
                throw EQError.device("Realtime changed saved data.")
            }
        } catch {
            try await bluetooth.restorePreview()
            throw error
        }
        try await bluetooth.restorePreview()
        print("Realtime acknowledged. Saved records stayed byte-for-byte identical.")
        try await bluetooth.saveRecords(candidate, slot: slot, baseline: baseline)
        print("Both earbuds acknowledged Save. Primary saved records matched.")
        let originalDevice = bluetooth.connected?.id
        do {
            try await bluetooth.reconnectForTest(originalDevice)
            let reopened = try await bluetooth.snapshot(slot)
            guard reopened.records == candidate, reopened.group == slot.group else {
                throw EQError.device("The test EQ did not persist across the control reconnection.")
            }
            print("Reconnected. The test EQ and active group persisted.")
        } catch {
            let verificationError = error
            try await restoreAfterTest(bluetooth, baseline: baseline, candidate: candidate, slot: slot)
            throw verificationError
        }
        try await restoreAfterTest(bluetooth, baseline: baseline, candidate: candidate, slot: slot)
        print("Restored the original EQ records and active group.")
    }

    private static func restoreAfterTest(_ bluetooth: Bluetooth, baseline: SlotSnapshot,
                                         candidate: SlotRecords, slot: CustomSlot) async throws {
        try await bluetooth.saveRecords(baseline.records, slot: slot,
                                        baseline: SlotSnapshot(records: candidate, group: slot.group))
        try await bluetooth.activate(baseline.group)
        let restored = try await bluetooth.snapshot(slot)
        guard restored.records == baseline.records, restored.group == baseline.group else {
            throw EQError.device("The original saved slot could not be verified.")
        }
    }
    #endif
}

private struct AirRepsEQApp: App {
    var body: some Scene {
        Window("AirReps EQ", id: "equalizer") {
            EQView()
                .frame(minWidth: 710, idealWidth: 780, minHeight: 600, idealHeight: 700)
        }
        .windowResizability(.contentMinSize)
    }
}

private struct EQView: View {
    @StateObject private var bluetooth = Bluetooth()
    @State private var selected: UUID?
    @State private var draft = EQProfile.flat
    @State private var slot: CustomSlot = .first
    @State private var confirmingSave = false
    @State private var draftStatus: String?
    @State private var showDiagnostics = false

    private let number = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let hardware = bluetooth.hardwareEQ {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text("Stored EQ").font(.headline)
                                Spacer()
                                Text(hardware.enabled ? "Enabled" : "Disabled")
                                    .foregroundStyle(.secondary)
                                Button("Copy to editor") {
                                    draft = hardware.profile
                                    draftStatus = nil
                                }
                            }
                            HStack(spacing: 12) {
                                ForEach(hardware.profile.bands.indices, id: \.self) { index in
                                    let band = hardware.profile.bands[index]
                                    VStack(alignment: .leading) {
                                        Text(band.frequency.formatted(number) + " Hz")
                                            .font(.caption).foregroundStyle(.secondary)
                                        Text(band.gain.formatted(number) + " dB").monospacedDigit()
                                        Text("Q " + band.q.formatted(number))
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .accessibilityElement(children: .contain)
                        }
                    }
                    editor
                    if showDiagnostics { diagnostics }
                }
                .padding(.trailing, 4)
            }
        }
        .padding(22)
        .onChange(of: bluetooth.connected == nil) { disconnected in
            if disconnected { slot = .first }
        }
        .confirmationDialog("Overwrite \(slot.name) on both earbuds?", isPresented: $confirmingSave, titleVisibility: .visible) {
            Button("Save \(slot.name)") { bluetooth.save(draft, to: slot) }
        } message: {
            Text("This replaces the stored EQ and activates this slot.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("AirReps EQ").font(.title2.weight(.semibold))
                Spacer()
                Button {
                    showDiagnostics.toggle()
                } label: {
                    Label("Diagnostics", systemImage: "waveform.path")
                }
            }
            HStack {
                if let device = bluetooth.connected {
                    Label(device.name, systemImage: "earbuds")
                    if let firmware = bluetooth.firmware {
                        Text(firmware).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Slot", selection: $slot) {
                        ForEach(CustomSlot.allCases) { Text($0.name).tag($0) }
                    }
                    .fixedSize()
                    .onChange(of: slot) { bluetooth.readSlot($0) }
                    .disabled(bluetooth.busy)
                    Button("Read") { bluetooth.readSlot(slot) }
                        .disabled(bluetooth.busy)
                    Button("Disconnect", action: bluetooth.userDisconnect)
                        .disabled(bluetooth.busy)
                } else {
                    Picker("Device", selection: $selected) {
                        Text("Select earbuds").tag(UUID?.none)
                        ForEach(bluetooth.devices) { device in
                            Text(device.name).tag(Optional(device.id))
                        }
                    }
                    .onChange(of: bluetooth.devices.map(\.id)) { ids in
                        if let selected, ids.contains(selected) { return }
                        self.selected = ids.count == 1 ? ids.first : nil
                    }
                    Button("Scan", action: bluetooth.scan).disabled(bluetooth.connecting)
                    Button("Connect") {
                        if let selected { bluetooth.connect(selected) }
                    }
                    .disabled(selected == nil || bluetooth.connecting)
                }
            }
            if let group = bluetooth.activeGroup {
                let active = CustomSlot.allCases.first { $0.group == group }?.name ?? "Factory preset \(group)"
                Text("Active preset · \(active)").font(.caption).foregroundStyle(.secondary)
            }
            Text(bluetooth.status).font(.callout).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private var editor: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text("Band").frame(width: 42, alignment: .leading)
                    Text("Frequency (Hz)").frame(width: 106, alignment: .leading)
                    Text("Gain (dB)").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Q").frame(width: 72, alignment: .leading)
                }
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                ForEach(draft.bands.indices, id: \.self) { index in
                    let band = $draft.bands[index]
                    HStack(spacing: 12) {
                        Text(String(index + 1)).monospacedDigit()
                            .frame(width: 42, alignment: .leading)
                        TextField("Frequency", value: band.frequency, format: number)
                            .frame(width: 106)
                            .accessibilityLabel("Band \(index + 1) frequency in hertz")
                        Slider(value: band.gain, in: -12...12, step: 0.1) { Text("Gain") }
                            .labelsHidden()
                            .accessibilityLabel("Band \(index + 1) gain")
                        TextField("Gain", value: band.gain, format: number)
                            .frame(width: 68)
                            .accessibilityLabel("Band \(index + 1) gain in decibels")
                        TextField("Q", value: band.q, format: number)
                            .frame(width: 72)
                            .accessibilityLabel("Band \(index + 1) Q")
                    }
                }
                HStack {
                    Button {
                        draft.bands.append(EQProfile.flat.bands[draft.bands.count])
                    } label: {
                        Label("Add Band", systemImage: "plus")
                    }
                    .disabled(draft.bands.count >= 10)
                    Button {
                        draft.bands.removeLast()
                    } label: {
                        Label("Remove Last Band", systemImage: "minus")
                    }
                    .disabled(draft.bands.count <= 1)
                    Spacer()
                    Button("Open Preset…", action: openPreset)
                    Button("Export Preset…", action: exportPreset).disabled(!draft.isValid)
                }
                Divider()
                HStack {
                    Button("Realtime") { bluetooth.realtime(draft) }
                        .disabled(bluetooth.hardwareEQ == nil || bluetooth.busy || !draft.isValid)
                    if bluetooth.previewing {
                        Button("End Realtime", action: bluetooth.endRealtime)
                            .disabled(bluetooth.busy)
                    }
                    Spacer()
                    Button("Save to \(slot.name)…") { confirmingSave = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(bluetooth.hardwareEQ == nil || bluetooth.busy || !draft.isValid)
                }
                if !draft.isValid {
                    Text("Use 20–20,000 Hz, −12 to +12 dB, and Q from 0.1 to 10.")
                        .foregroundStyle(.red)
                }
                if let draftStatus { Text(draftStatus).foregroundStyle(.secondary) }
            }
            .padding(4)
        } label: {
            Text("Preset editor")
                .font(.headline)
        }
    }

    private var diagnostics: some View {
        GroupBox("Bluetooth diagnostics") {
            VStack(alignment: .leading, spacing: 8) {
                Text(bluetooth.diagnostics.isEmpty ? "Connect to record EQ requests and replies."
                     : bluetooth.diagnostics.joined(separator: "\n"))
                    .font(.caption.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Copy Diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(bluetooth.diagnostics.joined(separator: "\n"), forType: .string)
                }
                .disabled(bluetooth.diagnostics.isEmpty)
            }
            .padding(4)
        }
    }

    private func openPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let preset = try JSONDecoder().decode(EQProfile.self, from: Data(contentsOf: url))
            guard preset.isValid else {
                draftStatus = "The preset has bands outside the editor’s supported range."
                return
            }
            draft = preset
            draftStatus = "Opened \(url.lastPathComponent)."
        } catch {
            draftStatus = "Couldn’t open the preset. \(error.localizedDescription)"
        }
    }

    private func exportPreset() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "AirReps EQ Preset.json"
        guard draft.isValid, panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(draft).write(to: url, options: .atomic)
            draftStatus = "Exported \(url.lastPathComponent)."
        } catch {
            draftStatus = "Couldn’t export the preset. \(error.localizedDescription)"
        }
    }
}
