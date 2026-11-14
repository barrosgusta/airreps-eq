import Foundation

struct SlotSnapshot: Codable {
    let records: SlotRecords
    let group: UInt8
}

extension Bluetooth {
    func currentGroup() async throws -> UInt8 {
        let frame = try await exchange(RACE.command(RACE.activeGroup, Data([0, 0])))
        guard frame.count == 10, frame[6] == 0 else {
            throw EQError.badReply("Could not read the current EQ group.")
        }
        return frame[9]
    }

    func slotEQ(_ slot: CustomSlot) async throws -> RACE.EQReply {
        let settings = try await readNV(slot.settingsKey)
        let metadata = try await readNV(slot.metadataKey)
        let records = SlotRecords(settings: settings, metadata: metadata, coefficients: Data())
        guard let reply = records.reply else {
            throw EQError.badReply("Could not decode \(slot.name).")
        }
        return reply
    }

    func snapshot(_ slot: CustomSlot) async throws -> SlotSnapshot {
        let settings = try await readNV(slot.settingsKey)
        let metadata = try await readNV(slot.metadataKey)
        let coefficients = try await readNV(slot.coefficientKey)
        let records = SlotRecords(settings: settings, metadata: metadata, coefficients: coefficients)
        guard records.reply != nil, coefficients.starts(with: [2, 0, 0, 0]),
              metadata.uint32(0) == UInt32(slot.number), metadata.uint32(4) == UInt32(slot.group) else {
            throw EQError.badReply("The stored data for \(slot.name) does not match the supported CC Ultra format.")
        }
        return SlotSnapshot(records: records, group: try await currentGroup())
    }

    func saveRecords(_ records: SlotRecords, slot: CustomSlot, baseline: SlotSnapshot) async throws {
        let tablePath = try await readNV(0xF233)
        guard tablePath.count == 6, tablePath.uint16(0) == 1 else {
            throw EQError.badReply("Could not find the custom EQ table.")
        }
        let table = try await readNV(tablePath.uint16(4))
        guard table.count >= 2, table.count == 2 + 6 * Int(table.uint16(0)),
              stride(from: 6, to: table.count, by: 6).contains(where: { table.uint16($0) == slot.coefficientKey }) else {
            throw EQError.device("\(slot.name) is missing from the earbud EQ table. Initialize it once in Flycc before saving here.")
        }
        let peer = try await partnerRelay()
        try await expectStatus(reloadCommand(slot), relay: peer)
        do {
            try await write(records, slot: slot, relay: peer)
            let verified = try await snapshot(slot)
            guard verified.records == records else {
                throw EQError.badReply("The primary earbud did not read back the saved EQ.")
            }
            try await activate(slot.group)
            finishSave()
        } catch {
            let saveError = error
            do {
                try await write(baseline.records, slot: slot, relay: peer)
                let restored = try await snapshot(slot)
                guard restored.records == baseline.records else {
                    throw EQError.badReply("The previous EQ could not be verified.")
                }
                try await activate(baseline.group)
                finishSave()
            } catch {
                throw EQError.device("Save failed and restoration could not be verified. \(saveError.localizedDescription) \(error.localizedDescription)")
            }
            throw saveError
        }
    }

    private func readNV(_ key: UInt16) async throws -> Data {
        let frame = try await exchange(RACE.read(key))
        guard frame.count >= 8, frame.count == 8 + Int(frame.uint16(6)) else {
            throw EQError.badReply(String(format: "Could not read EQ key %04X.", key))
        }
        return Data(frame.dropFirst(8))
    }

    private func partnerRelay() async throws -> UInt16 {
        let frame = try await exchange(RACE.command(RACE.relayList))
        guard frame.count >= 10, frame.count.isMultiple(of: 2),
              let address = stride(from: 6, to: frame.count, by: 2)
                .map({ frame.uint16($0) }).first(where: { $0 & 0xFF == 0x05 && $0 >> 8 == 0x12 }) else {
            throw EQError.device("The second earbud relay is unavailable. Wake both earbuds and reconnect.")
        }
        return address
    }

    private func write(_ records: SlotRecords, slot: CustomSlot, relay: UInt16) async throws {
        for (key, value) in [(slot.settingsKey, records.settings), (slot.metadataKey, records.metadata),
                              (slot.coefficientKey, records.coefficients)] {
            var size = Data()
            size.appendLE(UInt16(value.count))
            let reclaim = RACE.command(RACE.nvReclaim, size)
            var payload = Data()
            payload.appendLE(key)
            payload.append(value)
            let store = RACE.command(RACE.nvWrite, payload)
            for target in [relay, nil] as [UInt16?] {
                let response = try await exchange(reclaim, relay: target)
                guard response.count == 7, response[6] <= 2 else {
                    throw EQError.badReply("The earbud could not prepare EQ storage.")
                }
                try await expectStatus(store, relay: target)
            }
        }
        try await expectStatus(reloadCommand(slot), relay: relay)
        try await expectStatus(reloadCommand(slot))
    }

    private func reloadCommand(_ slot: CustomSlot) -> Data {
        var payload = Data([0])
        payload.appendLE(slot.coefficientKey)
        return RACE.command(RACE.reload, payload)
    }

    func expectStatus(_ command: Data, relay: UInt16? = nil) async throws {
        let frame = try await exchange(command, relay: relay)
        guard frame.count == 7, frame[6] == 0 else {
            throw EQError.badReply(String(format: "EQ command %04X was rejected.", RACE.opcode(command)))
        }
    }
}
