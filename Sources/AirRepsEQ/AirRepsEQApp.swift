import AppKit
import SwiftUI

@main @MainActor
enum AirRepsEQMain {
    static func main() {
        let arguments = CommandLine.arguments
        if (3...4).contains(arguments.count), arguments[1] == "--read" {
            let number = arguments.count == 4 ? Int(arguments[3]) : 101
            guard let slot = CustomSlot.allCases.first(where: { $0.number == number }) else {
                FileHandle.standardError.write(Data("Choose Custom 101 through 104.\n".utf8))
                exit(EXIT_FAILURE)
            }
            runCLI(named: arguments[2]) { try printJSON(await $0.slotEQ(slot)) }
            return
        }
        #if AIRREPS_HARDWARE_TEST
        if arguments.count == 5 && arguments[1] == "--test-slot" {
            guard let slot = CustomSlot.allCases.first(where: { $0.number == Int(arguments[3]) }) else {
                FileHandle.standardError.write(Data("Choose Custom 101 through 104.\n".utf8))
                exit(EXIT_FAILURE)
            }
            let backup = URL(fileURLWithPath: arguments[4])
            runCLI(named: arguments[2]) { try await testSlot(slot, with: $0, backup: backup) }
            return
        }
        #endif
        AirRepsEQApp.main()
    }

    private static func runCLI(named name: String, operation: @escaping @MainActor (Bluetooth) async throws -> Void) {
        Task { @MainActor in
            let bluetooth = Bluetooth()
            bluetooth.autoRead = false
            bluetooth.scan()
            do {
                var attempted = false
                for _ in 0..<180 {
                    if bluetooth.ready {
                        try await operation(bluetooth)
                        bluetooth.disconnect()
                        exit(EXIT_SUCCESS)
                    }
                    if !attempted, let device = bluetooth.devices.first(where: {
                        $0.name.caseInsensitiveCompare(name) == .orderedSame
                    }) {
                        attempted = true
                        bluetooth.connect(device.id)
                    }
                    if let failure = bluetooth.failure { throw EQError.device(failure) }
                    try await Task.sleep(for: .milliseconds(100))
                }
                throw EQError.device(bluetooth.status)
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n" +
                    bluetooth.diagnostics.joined(separator: "\n") + "\n").utf8))
                bluetooth.disconnect()
                exit(EXIT_FAILURE)
            }
        }
        RunLoop.main.run()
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
