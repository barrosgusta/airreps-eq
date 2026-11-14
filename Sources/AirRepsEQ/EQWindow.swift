import Accessibility
import AppKit
import SwiftUI

struct EQWindow: View {
    @Bindable var editor: EQEditor
    @Environment(\.accessibilityShowBorders) private var showBorders
    @FocusState private var focusedField: Field?

    private var bluetooth: Bluetooth { editor.bluetooth }
    private let number = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...2))

    private enum Field: Hashable {
        case frequency(Int), gain(Int), q(Int)
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 260)
        } detail: {
            detail
                .navigationTitle(editor.slot.name)
                .toolbar { toolbar }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: bluetooth.ready) { _, ready in
            editor.connectionChanged(ready)
        }
        .onChange(of: bluetooth.lastReading) { _, reading in editor.didRead(reading?.slot) }
        .onChange(of: bluetooth.storedSlots) { _, _ in editor.updateDraftReference() }
        .onChange(of: bluetooth.failure) { _, failure in
            if let failure { AccessibilityNotification.Announcement(failure).post() }
        }
        .onChange(of: editor.slot) { _, _ in focusedField = nil }
        .sheet(isPresented: $editor.showingDevicePicker) { devicePicker }
        .sheet(isPresented: $editor.showDiagnostics) {
            DiagnosticsView(bluetooth: bluetooth)
        }
        .modifier(SaveConfirmation(editor: editor))
        .alert("Preset file error", isPresented: Binding(
            get: { editor.fileError != nil },
            set: { if !$0 { editor.fileError = nil } }
        )) {
            Button("OK", role: .cancel) { editor.fileError = nil }
        } message: {
            Text(editor.fileError ?? "")
        }
    }

    private var sidebar: some View {
        List(selection: Binding<CustomSlot?>(
            get: { editor.slot },
            set: { if let selection = $0 { editor.selectSlot(selection) } }
        )) {
            Section {
                ForEach(CustomSlot.allCases) { slot in
                    HStack {
                        Label {
                            Text(slot.name)
                                .foregroundStyle(editor.slot == slot
                                                 ? Color(nsColor: .alternateSelectedControlTextColor)
                                                 : Color(nsColor: .labelColor))
                        } icon: {
                            Image(systemName: "slider.horizontal.3")
                                .foregroundStyle(editor.slot == slot
                                                 ? Color(nsColor: .alternateSelectedControlTextColor)
                                                 : Color(nsColor: .secondaryLabelColor))
                        }
                        Spacer()
                        if bluetooth.activeGroup == slot.group {
                            Image(systemName: bluetooth.previewing ? "waveform" : "checkmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .help(bluetooth.previewing ? "Realtime preview playing" : "Active preset")
                                .accessibilityHidden(true)
                        }
                    }
                    .tag(slot)
                    .accessibilityValue(bluetooth.activeGroup == slot.group
                                        ? (bluetooth.previewing ? "Realtime preview playing" : "Active") : "")
                }
            } header: {
                Text("Earbud Presets")
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: editor.showEarbuds) {
                HStack(spacing: 9) {
                    Image(systemName: bluetooth.ready ? "earbuds" : "antenna.radiowaves.left.and.right")
                        .font(.system(size: 19))
                        .frame(width: 25)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(bluetooth.connected?.name ?? "Connect Earbuds")
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        Text(bluetooth.ready ? "Bluetooth LE connected" : "Bluetooth LE")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay {
                if showBorders { RoundedRectangle(cornerRadius: 8).strokeBorder(.secondary) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .accessibilityHint("Opens the earbud connection controls")
        }
    }

    private var detail: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 23) {
                    heading
                    ResponseChart(draft: editor.draft,
                                  stored: editor.stored?.enabled == true ? editor.stored?.profile : nil,
                                  selected: $editor.selectedBand)
                        .frame(height: 270)
                    bandEditor
                }
                .frame(maxWidth: 1_080)
                .padding(.horizontal, 26)
                .padding(.top, 20)
                .padding(.bottom, 26)
                .frame(maxWidth: .infinity)
            }
            Divider()
            actionBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var heading: some View {
        HStack(alignment: .lastTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(editor.slot.name)
                    .font(.system(.largeTitle, design: .default, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(editor.draftSummary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if editor.stored != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Button("Load Saved EQ", action: loadStored)
                            .disabled(bluetooth.busy || editor.draft == editor.stored?.profile)
                            .help("Replace the draft with the EQ saved in this slot.")
                        Button("Activate Saved EQ", action: editor.activateStored)
                            .disabled(!editor.canActivate)
                            .help("Switch the earbuds to this slot’s saved curve.")
                    }
                    Menu {
                        Button("Load Saved EQ", action: loadStored)
                            .disabled(bluetooth.busy || editor.draft == editor.stored?.profile)
                        Button("Activate Saved EQ", action: editor.activateStored)
                            .disabled(!editor.canActivate)
                    } label: {
                        Text("Saved EQ")
                    }
                    .fixedSize()
                }
            }
        }
    }

    private var bandEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Bands")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("\(editor.draft.bands.count) of 10")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    editor.addBand()
                } label: {
                    Label("Add Band", systemImage: "plus")
                }
                .disabled(editor.draft.bands.count >= 10)
                Button {
                    focusedField = nil
                    editor.removeBand()
                } label: {
                    Label("Remove Selected Band", systemImage: "minus")
                        .labelStyle(.iconOnly)
                }
                .disabled(editor.selectedBand == nil || editor.draft.bands.count <= 1)
                .help("Remove the selected band")
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                GridRow {
                    Text("Band")
                        .frame(width: 40, alignment: .leading)
                    Text("Frequency (Hz)").frame(width: 102, alignment: .leading)
                    Text("Gain (dB)").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Q").frame(width: 65, alignment: .leading)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

                ForEach(editor.draft.bands.indices, id: \.self) { index in
                    let band = $editor.draft.bands[index]
                    GridRow {
                        Button {
                            editor.selectedBand = index
                        } label: {
                            Text(index + 1, format: .number)
                                .monospacedDigit()
                                .frame(width: 25)
                        }
                        .buttonStyle(.borderless)
                        .font(.callout.weight(editor.selectedBand == index ? .semibold : .regular))
                        .foregroundStyle(editor.selectedBand == index ? Color.accentColor : .secondary)
                        .frame(width: 40, alignment: .leading)
                        .accessibilityLabel("Select band \(index + 1)")
                        .accessibilityAddTraits(editor.selectedBand == index ? .isSelected : [])

                        field("Band \(index + 1) frequency in hertz", value: band.frequency,
                              width: 102, focus: .frequency(index))

                        HStack(spacing: 12) {
                            Slider(value: band.gain, in: -12...12, step: 0.1,
                                   onEditingChanged: { if $0 { editor.selectedBand = index } }) {
                                Text("Band \(index + 1) gain slider")
                            }
                            .labelsHidden()
                            .accessibilityValue("\(band.wrappedValue.gain.formatted(number)) decibels")
                            field("Band \(index + 1) gain in decibels", value: band.gain,
                                  width: 66, focus: .gain(index))
                        }

                        field("Band \(index + 1) Q", value: band.q, width: 65, focus: .q(index))
                    }
                    .padding(.vertical, 1)
                }
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color(nsColor: .separatorColor))
                    .allowsHitTesting(false)
            }
            .onChange(of: focusedField) { _, field in
                switch field {
                case let .frequency(index), let .gain(index), let .q(index):
                    editor.selectedBand = index
                case nil: break
                }
            }
            if !editor.draft.isValid {
                Label("Use 20–20,000 Hz, −12 to +12 dB, and Q from 0.1 to 10.",
                      systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
        }
    }

    private func field(_ label: String, value: Binding<Double>, width: CGFloat, focus: Field) -> some View {
        TextField(label, value: value, format: number)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: width)
            .focused($focusedField, equals: focus)
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            if bluetooth.busy || bluetooth.connecting {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: statusSymbol)
                    .font(.callout)
                    .accessibilityHidden(true)
                    .foregroundStyle(bluetooth.failure == nil ? Color.secondary : .red)
            }
            Text(bluetooth.failure ?? bluetooth.status)
                .font(.callout)
                .foregroundStyle(bluetooth.failure == nil ? Color.secondary : .primary)
                .lineLimit(2)
                .help(bluetooth.failure ?? bluetooth.status)
            Spacer(minLength: 12)
            if bluetooth.previewing {
                Button("End Realtime", action: bluetooth.endRealtime)
                    .disabled(bluetooth.busy)
            }
            Button(bluetooth.previewing ? "Update Realtime" : "Realtime") {
                focusedField = nil
                editor.preview()
            }
            .help("Audition the draft through the earbuds.")
            .disabled(!editor.canSend)
            saveButton
        }
        .controlSize(.regular)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var statusSymbol: String {
        if bluetooth.failure != nil { return "exclamationmark.circle" }
        if bluetooth.previewing { return "waveform" }
        return bluetooth.ready ? "checkmark.circle" : "earbuds"
    }

    private var saveButton: some View {
        Button("Save to \(editor.slot.name)…") {
            focusedField = nil
            editor.requestSave()
        }
        .buttonStyle(.borderedProminent)
        .disabled(!editor.canSend)
        .help("Overwrite and activate this slot on both earbuds.")
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if #available(macOS 26.1, *) {
            ToolbarItemGroup(placement: .primaryAction) {
                connectionButton
                refreshButton
            }
            .visibilityPriority(.high)
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                connectionButton
                refreshButton
            }
        }
        ToolbarItem(placement: .secondaryAction) {
            Menu("More Actions", systemImage: "ellipsis.circle") {
                Button("Open Preset…", action: editor.openPreset)
                Button("Export Preset…", action: editor.exportPreset)
                    .disabled(!editor.draft.isValid)
                Divider()
                Button("Bluetooth Diagnostics") { editor.showDiagnostics = true }
                if bluetooth.ready {
                    Button("Disconnect", action: bluetooth.userDisconnect)
                        .disabled(bluetooth.busy)
                }
            }
            .help("Preset files and diagnostics")
        }
    }

    private var connectionButton: some View {
        Button(action: editor.showEarbuds) {
            Label(bluetooth.ready ? "Earbuds" : "Connect Earbuds", systemImage: "earbuds")
        }
        .help(bluetooth.ready ? "Manage the earbud connection" : "Scan for and connect to earbuds")
    }

    private var refreshButton: some View {
        Button(action: editor.refreshSlot) {
            Label("Read Selected Slot", systemImage: "arrow.clockwise")
        }
        .disabled(!editor.canRead)
        .help("Read \(editor.slot.name) from the earbuds")
    }

    private var devicePicker: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Earbuds", systemImage: "earbuds")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if let device = bluetooth.connected {
                LabeledContent("Connected", value: device.name)
                if let group = bluetooth.activeGroup {
                    LabeledContent("Active preset", value: CustomSlot.allCases.first { $0.group == group }?.name
                                   ?? "Factory preset \(group)")
                }
                if let firmware = bluetooth.firmware {
                    LabeledContent("Firmware", value: firmware)
                }
                Button("Disconnect", action: bluetooth.userDisconnect)
                    .disabled(bluetooth.busy)
            } else if !bluetooth.devices.isEmpty {
                ForEach(bluetooth.devices) { device in
                    Button {
                        bluetooth.connect(device.id)
                    } label: {
                        Label("Connect to \(device.name)", systemImage: "earbuds")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(bluetooth.connecting)
                }
            }
            if bluetooth.scanning || bluetooth.connecting {
                ProgressView().controlSize(.small)
            }
            Text(bluetooth.status)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if !bluetooth.ready {
                    Button("Scan Again", action: bluetooth.scan)
                        .disabled(bluetooth.scanning || bluetooth.connecting)
                }
                Spacer()
                Button(bluetooth.ready ? "Done" : "Close") { editor.showingDevicePicker = false }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 380)
    }

    private func loadStored() {
        focusedField = nil
        editor.loadStored()
    }
}

private struct SaveConfirmation: ViewModifier {
    @Bindable var editor: EQEditor

    func body(content: Content) -> some View {
        if #available(macOS 27, *) {
            content.confirmationDialog("Replace saved EQ?", item: $editor.pendingSave, titleVisibility: .visible) { pending in
                Button("Save to \(pending.slot.name)") { editor.save(pending) }
            } message: { pending in
                Text("Both earbuds will store this curve and switch to \(pending.slot.name).")
            }
        } else {
            content.confirmationDialog("Replace saved EQ?", isPresented: Binding(
                get: { editor.pendingSave != nil },
                set: { if !$0 { editor.pendingSave = nil } }
            ), titleVisibility: .visible, presenting: editor.pendingSave) { pending in
                Button("Save to \(pending.slot.name)") { editor.save(pending) }
            } message: { pending in
                Text("Both earbuds will store this curve and switch to \(pending.slot.name).")
            }
        }
    }
}

private struct DiagnosticsView: View {
    let bluetooth: Bluetooth
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Bluetooth Diagnostics").font(.title2.weight(.semibold))
            if let firmware = bluetooth.firmware {
                LabeledContent("Firmware", value: firmware)
            }
            ScrollView {
                Text(bluetooth.diagnostics.isEmpty ? "Connect to record Bluetooth requests and replies."
                     : bluetooth.diagnostics.joined(separator: "\n"))
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Copy Diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(bluetooth.diagnostics.joined(separator: "\n"), forType: .string)
                }
                .disabled(bluetooth.diagnostics.isEmpty)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600, height: 385)
    }
}
