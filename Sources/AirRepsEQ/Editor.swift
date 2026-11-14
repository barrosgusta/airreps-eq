import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct AirRepsEQApp: App {
    @State private var editor = EQEditor()

    var body: some Scene {
        Window("AirReps EQ", id: "equalizer") {
            EQWindow(editor: editor)
                .frame(minWidth: 850, minHeight: 590)
        }
        .defaultSize(width: 1_110, height: 840)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Open Preset…", action: editor.openPreset)
                    .keyboardShortcut("o")
                Button("Export Preset…", action: editor.exportPreset)
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!editor.draft.isValid)
            }
            CommandGroup(after: .toolbar) {
                Button("Bluetooth Diagnostics") { editor.showDiagnostics = true }
            }
            CommandMenu("Equalizer") {
                Button(editor.bluetooth.ready ? "Earbuds…" : "Connect Earbuds…", action: editor.showEarbuds)
                if editor.bluetooth.ready {
                    Button("Disconnect", action: editor.bluetooth.userDisconnect)
                        .disabled(editor.bluetooth.busy)
                }
                Button("Read Selected Slot", action: editor.refreshSlot)
                    .keyboardShortcut("r")
                    .disabled(!editor.canRead)
                Button("Load Saved EQ", action: editor.loadStored)
                    .disabled(editor.stored == nil || editor.bluetooth.busy)
                Button("Activate Saved EQ", action: editor.activateStored)
                    .disabled(!editor.canActivate)
                Divider()
                Button(editor.bluetooth.previewing ? "Update Realtime" : "Realtime", action: editor.preview)
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .disabled(!editor.canSend)
                Button("End Realtime", action: editor.bluetooth.endRealtime)
                    .disabled(!editor.bluetooth.previewing || editor.bluetooth.busy)
                Button("Save to \(editor.slot.name)…", action: editor.requestSave)
                    .keyboardShortcut("s")
                    .disabled(!editor.canSend)
                Divider()
                Button("Add Band", action: editor.addBand)
                    .disabled(editor.draft.bands.count >= 10)
                Button("Remove Selected Band", action: editor.removeBand)
                    .disabled(editor.selectedBand == nil || editor.draft.bands.count <= 1)
            }
        }
    }
}

@MainActor @Observable
final class EQEditor {
    struct PendingSave: Identifiable {
        let slot: CustomSlot
        let profile: EQProfile
        var id: CustomSlot { slot }
    }

    let bluetooth = Bluetooth()
    var slot: CustomSlot = .first
    var draft = EQProfile.flat
    var selectedBand: Int?
    var showingDevicePicker = false
    var showDiagnostics = false
    var pendingSave: PendingSave?
    var fileError: String?
    private(set) var fileName: String?
    private var reference: EQProfile? = .flat
    private var choseInitialSlot = true

    var stored: RACE.EQReply? { bluetooth.storedSlots[slot] }
    var canRead: Bool { bluetooth.ready && !bluetooth.busy }
    var canSend: Bool { canRead && stored != nil && draft.isValid }
    var canActivate: Bool {
        canRead && stored != nil && (bluetooth.activeGroup != slot.group || bluetooth.previewing)
    }

    var draftSummary: String {
        if let fileName { return fileName }
        if let stored { return stored.profile.bands == draft.bands.map(\.rounded) ? "Matches the saved EQ" : "Unsaved changes" }
        return "Local draft"
    }

    func connectionChanged(_ connected: Bool) {
        if connected {
            showingDevicePicker = false
        } else {
            choseInitialSlot = true
        }
    }

    func showEarbuds() {
        showingDevicePicker = true
        if !bluetooth.ready { bluetooth.scan() }
    }

    func didRead(_ readSlot: CustomSlot?) {
        guard let readSlot else { return }
        if choseInitialSlot {
            choseInitialSlot = false
            slot = readSlot
        }
        if readSlot == slot && draft == reference { loadStored() }
    }

    func selectSlot(_ selection: CustomSlot) {
        guard slot != selection, !bluetooth.busy else { return }
        slot = selection
        if let stored, draft == reference {
            setDraft(stored.profile, reference: stored.profile)
        }
        if bluetooth.ready { refreshSlot() }
    }

    func refreshSlot() {
        guard canRead else { return }
        bluetooth.readSlot(slot)
    }

    func loadStored() {
        guard let stored else { return }
        setDraft(stored.profile, reference: stored.profile)
    }

    func updateDraftReference() {
        if stored?.profile.bands == draft.bands.map(\.rounded) { reference = draft }
    }

    func activateStored() {
        guard canActivate else { return }
        bluetooth.useStoredSlot(slot)
    }

    func preview() {
        guard canSend else { return }
        bluetooth.realtime(draft)
    }

    func requestSave() {
        guard canSend else { return }
        pendingSave = PendingSave(slot: slot, profile: draft)
    }

    func save(_ pending: PendingSave) {
        guard canSend, slot == pending.slot else { return }
        bluetooth.save(pending.profile, to: pending.slot)
    }

    func addBand() {
        guard draft.bands.count < 10 else { return }
        let next = EQProfile.flat.bands.first { candidate in
            !draft.bands.contains { abs($0.frequency - candidate.frequency) < 0.01 }
        }
        draft.bands.append(next ?? EQBand(frequency: 1_000, gain: 0, q: 2))
        selectedBand = draft.bands.count - 1
    }

    func removeBand() {
        guard let selectedBand, draft.bands.indices.contains(selectedBand), draft.bands.count > 1 else { return }
        draft.bands.remove(at: selectedBand)
        self.selectedBand = min(selectedBand, draft.bands.count - 1)
    }

    func openPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let profile = try JSONDecoder().decode(EQProfile.self, from: Data(contentsOf: url))
            guard profile.isValid else { throw EQError.invalidProfile }
            setDraft(profile, reference: nil)
            fileName = url.deletingPathExtension().lastPathComponent
        } catch {
            fileError = "Couldn’t open \(url.lastPathComponent). \(error.localizedDescription)"
        }
    }

    func exportPreset() {
        guard draft.isValid else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = (fileName ?? "AirReps EQ Preset") + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(draft).write(to: url, options: .atomic)
        } catch {
            fileError = "Couldn’t export the preset. \(error.localizedDescription)"
        }
    }

    private func setDraft(_ profile: EQProfile, reference: EQProfile?) {
        draft = profile
        self.reference = reference
        selectedBand = nil
        fileName = nil
    }
}
