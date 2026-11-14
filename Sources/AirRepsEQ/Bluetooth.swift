import CoreBluetooth
import Foundation
import Observation

@MainActor @Observable
final class Bluetooth: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    struct Device: Identifiable, Sendable {
        let id: UUID
        let name: String
    }

    private(set) var devices: [Device] = []
    private(set) var connected: Device?
    private(set) var ready = false
    private(set) var busy = false
    private(set) var previewing = false
    private(set) var activeGroup: UInt8?
    private(set) var connecting = false
    private(set) var status = "Connect your earbuds to the Mac, then scan."
    private(set) var firmware: String?
    private(set) var storedSlots: [CustomSlot: RACE.EQReply] = [:]
    struct SlotReading: Equatable {
        let slot: CustomSlot
        let id = UUID()
    }

    private(set) var lastReading: SlotReading?
    private(set) var scanning = false
    private(set) var failure: String?
    private(set) var diagnostics: [String] = []

    private let serviceID = CBUUID(string: "5052494D-2DAB-0341-6972-6F6861424C45")
    private let writeID = CBUUID(string: "43484152-2DAB-3241-6972-6F6861424C45")
    private let notifyID = CBUUID(string: "43484152-2DAB-3141-6972-6F6861424C45")
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripherals = [UUID: CBPeripheral]()
    @ObservationIgnored private var active: CBPeripheral?
    @ObservationIgnored private var writeCharacteristic: CBCharacteristic?
    @ObservationIgnored private var replyBuffer = ReplyBuffer()
    @ObservationIgnored private var operationTimeout: DispatchWorkItem?
    @ObservationIgnored private var scanTimeout: DispatchWorkItem?
    @ObservationIgnored private var pending: Request?
    @ObservationIgnored private var previousGroup: UInt8?
    @ObservationIgnored var autoRead = true

    private final class Request {
        let continuation: CheckedContinuation<Data, Error>
        let opcode: UInt16
        let relay: UInt16?
        var remaining: Data
        var reply: Data?
        var writing = true

        init(_ continuation: CheckedContinuation<Data, Error>, opcode: UInt16, relay: UInt16?, data: Data) {
            self.continuation = continuation
            self.opcode = opcode
            self.relay = relay
            self.remaining = data
        }
    }

    func scan() {
        guard active == nil, !busy, !scanning else { return }
        failure = nil
        if central == nil {
            scanning = true
            status = "Starting Bluetooth…"
            central = CBCentralManager(delegate: self, queue: .main,
                                       options: [CBCentralManagerOptionShowPowerAlertKey: false])
        } else if let central {
            centralManagerDidUpdateState(central)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            guard active == nil else { return }
            scanTimeout?.cancel()
            scanning = true
            devices = []
            peripherals.removeAll()
            for peripheral in central.retrieveConnectedPeripherals(withServices: [serviceID]) {
                remember(peripheral, name: peripheral.name)
            }
            status = devices.isEmpty ? "Looking for the Airoha Bluetooth service…" : "Select your earbuds and connect."
            central.scanForPeripherals(withServices: nil)
            let timeout = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.stopScan()
                self.status = self.devices.isEmpty
                    ? "No Airoha device found. Wake the earbuds and connect them in Bluetooth settings, then retry."
                    : "Select your earbuds and connect."
            }
            scanTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timeout)
        case .unauthorized: status = "Allow AirReps EQ under System Settings → Privacy & Security → Bluetooth."
        case .poweredOff: status = "Turn on Bluetooth in System Settings."
        case .unsupported: status = "Bluetooth Low Energy is unavailable on this Mac."
        default: status = "Waiting for Bluetooth…"
        }
        if central.state != .poweredOn {
            stopScan()
            clearConnection()
            devices = []
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        // Also accept the CC Ultra name when the advertisement omits the service UUID.
        guard services.contains(serviceID) || name?.caseInsensitiveCompare("cc ultra") == .orderedSame else {
            return
        }
        remember(peripheral, name: name)
        if active == nil { status = "Select your earbuds and connect." }
    }

    private func remember(_ peripheral: CBPeripheral, name: String?) {
        peripherals[peripheral.identifier] = peripheral
        guard !devices.contains(where: { $0.id == peripheral.identifier }) else { return }
        devices.append(Device(id: peripheral.identifier, name: name ?? "Unnamed Airoha device"))
    }

    func connect(_ id: UUID) {
        guard active == nil, let central, let peripheral = peripherals[id] else { return }
        stopScan()
        failure = nil
        active = peripheral
        connecting = true
        peripheral.delegate = self
        status = "Connecting to \(peripheral.name ?? "earbuds")…"
        let timeout = DispatchWorkItem { [weak self] in
            self?.disconnect()
            self?.status = "Connection timed out."
            self?.failure = "Connection timed out."
        }
        operationTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
        if peripheral.state == .connected {
            peripheral.discoverServices([serviceID])
        } else {
            central.connect(peripheral, options: nil)
        }
    }

    #if AIRREPS_HARDWARE_TEST
    func reconnectForTest(_ id: UUID?) async throws {
        guard let id else { throw EQError.device("No earbud was selected for reconnection.") }
        disconnect()
        try await Task.sleep(nanoseconds: 700_000_000)
        connect(id)
        for _ in 0..<110 {
            if ready { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw EQError.device("Could not reconnect to the earbud for readback.")
    }

    #endif

    func userDisconnect() {
        if previewing {
            run("Ending Realtime before disconnecting…") {
                try await self.restorePreview()
                self.disconnect()
            }
        } else {
            disconnect()
        }
    }

    func disconnect() {
        if let active { central?.cancelPeripheralConnection(active) }
        clearConnection()
        failure = nil
        status = "Bluetooth control disconnected."
    }

    private func stopScan() {
        scanTimeout?.cancel()
        scanning = false
        central?.stopScan()
    }

    private func clearConnection() {
        finish(.failure(EQError.device("Bluetooth control disconnected.")))
        active = nil
        connecting = false
        writeCharacteristic = nil
        connected = nil
        ready = false
        previousGroup = nil
        previewing = false
        activeGroup = nil
        firmware = nil
        storedSlots = [:]
        lastReading = nil
        replyBuffer = ReplyBuffer()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard active === peripheral else { return }
        peripheral.discoverServices([serviceID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connectionEnded(peripheral, message: error?.localizedDescription ?? "Couldn’t connect to the earbuds.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connectionEnded(peripheral, message: error?.localizedDescription ?? "Earbuds disconnected.")
    }

    private func connectionEnded(_ peripheral: CBPeripheral, message: String) {
        guard active === peripheral else { return }
        clearConnection()
        status = message
        failure = message
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard active === peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == serviceID }) else {
            disconnect()
            status = error?.localizedDescription ?? "This device did not expose the Airoha EQ service."
            return
        }
        peripheral.discoverCharacteristics([writeID, notifyID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard active === peripheral else { return }
        guard error == nil, let characteristics = service.characteristics,
              let tx = characteristics.first(where: { $0.uuid == writeID && $0.properties.contains(.write) }),
              let rx = characteristics.first(where: { $0.uuid == notifyID && $0.properties.contains(.notify) }) else {
            disconnect()
            status = error?.localizedDescription ?? "This device did not expose the expected EQ characteristics."
            return
        }
        writeCharacteristic = tx
        peripheral.setNotifyValue(true, for: rx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard active === peripheral, characteristic.uuid == notifyID else { return }
        guard error == nil, characteristic.isNotifying else {
            disconnect()
            status = error?.localizedDescription ?? "Couldn’t subscribe to EQ replies."
            return
        }
        operationTimeout?.cancel()
        connecting = false
        connected = devices.first { $0.id == peripheral.identifier }
        ready = true
        status = "Bluetooth LE connected."
        if autoRead { readSlot() }
    }

    func readSlot(_ requested: CustomSlot? = nil) {
        run(requested.map { "Reading \($0.name)…" } ?? "Reading the active preset…") {
            let group = try await self.currentGroup()
            self.activeGroup = group
            let slot = requested ?? CustomSlot.allCases.first { $0.group == group } ?? .first
            self.storedSlots[slot] = try await self.slotEQ(slot)
            self.lastReading = SlotReading(slot: slot)
            self.status = "Read \(slot.name) from the earbuds."
        }
    }

    func useStoredSlot(_ slot: CustomSlot) {
        run("Activating \(slot.name)…") {
            try await self.activate(slot.group)
            self.finishSave()
            self.status = "\(slot.name) is active."
        }
    }

    func realtime(_ profile: EQProfile) {
        run("Applying Realtime EQ…") {
            let records = try SlotRecords(profile, slot: .first)
            try await self.preview(records.coefficients)
            self.status = "Realtime preview is playing."
        }
    }

    func endRealtime() {
        run("Restoring the active preset…") {
            try await self.restorePreview()
            self.status = "Restored the active preset."
        }
    }

    func save(_ profile: EQProfile, to slot: CustomSlot) {
        run("Saving \(slot.name) to both earbuds…") {
            let records = try SlotRecords(profile, slot: slot)
            let baseline = try await self.snapshot(slot)
            try await self.saveRecords(records, slot: slot, baseline: baseline)
            self.storedSlots[slot] = records.reply
            self.status = "Saved and activated \(slot.name)."
        }
    }

    private func run(_ message: String, operation: @escaping @MainActor () async throws -> Void) {
        guard ready, !busy else { return }
        busy = true
        failure = nil
        status = message
        Task { @MainActor in
            defer { busy = false }
            do {
                try await operation()
                if firmware == nil, let response = try? await exchange(RACE.command(RACE.build)) {
                    firmware = RACE.buildName(response)
                }
            } catch {
                status = error.localizedDescription
                failure = status
            }
        }
    }

    func preview(_ coefficients: Data) async throws {
        if previousGroup == nil { previousGroup = try await currentGroup() }
        do {
            try await expectStatus(RACE.command(RACE.realtime, Data([0]) + coefficients))
            previewing = true
        } catch {
            let previewError = error
            do {
                try await restorePreview()
            } catch {
                throw EQError.device("Realtime failed and the active preset could not be restored. \(error.localizedDescription)")
            }
            throw previewError
        }
    }

    func restorePreview() async throws {
        guard let group = previousGroup else { return }
        try await activate(group)
        previousGroup = nil
        previewing = false
    }

    func activate(_ group: UInt8) async throws {
        let reply = try await exchange(RACE.command(RACE.selectGroup, Data([0, 0, group])))
        guard reply.count == 9, reply[8] == 0 else {
            throw EQError.badReply("The preset selection failed.")
        }
        guard try await currentGroup() == group else {
            throw EQError.badReply("The active preset did not match the requested preset.")
        }
        activeGroup = group
    }

    func finishSave() {
        previousGroup = nil
        previewing = false
    }

    func exchange(_ command: Data, relay: UInt16? = nil) async throws -> Data {
        guard let active, let writeCharacteristic, ready, pending == nil else {
            throw EQError.device("The Bluetooth control connection is unavailable.")
        }
        let data: Data
        if let relay {
            var payload = Data()
            payload.appendLE(relay)
            payload.append(command)
            data = RACE.command(RACE.relayCommand, payload)
        } else {
            data = command
        }
        return try await withCheckedThrowingContinuation { continuation in
            pending = Request(continuation, opcode: RACE.opcode(command), relay: relay, data: data)
            let timeout = DispatchWorkItem { [weak self] in
                let label = String(format: "%04X", RACE.opcode(command))
                self?.replyBuffer = ReplyBuffer()
                self?.finish(.failure(EQError.device("No reply for EQ command \(label)\(relay == nil ? "" : " from the second earbud").")))
            }
            operationTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: timeout)
            record("TX \(hex(data))")
            writeChunk(active, writeCharacteristic)
        }
    }

    private func writeChunk(_ peripheral: CBPeripheral, _ characteristic: CBCharacteristic) {
        guard let pending else { return }
        // This firmware rejects a full 431-byte ATT write despite advertising a larger MTU.
        let count = min(200, peripheral.maximumWriteValueLength(for: .withResponse))
        let chunk = Data(pending.remaining.prefix(count))
        pending.remaining.removeFirst(chunk.count)
        peripheral.writeValue(chunk, for: characteristic, type: .withResponse)
    }

    private func finish(_ result: Result<Data, Error>) {
        operationTimeout?.cancel()
        operationTimeout = nil
        let request = pending
        pending = nil
        request?.continuation.resume(with: result)
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard active === peripheral, characteristic.uuid == writeID, let pending else { return }
        if let error {
            finish(.failure(error))
        } else if !pending.remaining.isEmpty {
            writeChunk(peripheral, characteristic)
        } else {
            pending.writing = false
            if let reply = pending.reply { finish(.success(reply)) }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard active === peripheral, characteristic.uuid == notifyID else { return }
        if let error {
            finish(.failure(error))
            return
        }
        guard let data = characteristic.value else { return }
        record("RX \(hex(data))")
        for frame in replyBuffer.append(data) {
            guard let pending else { continue }
            let reply: Data
            if let relay = pending.relay {
                guard RACE.opcode(frame) == RACE.relayCommand else { continue }
                if frame[1] == 0x5B {
                    if frame.count == 7, frame[6] != 0 {
                        finish(.failure(EQError.device("The primary earbud declined the second-earbud relay.")))
                    }
                    continue
                }
                guard frame.count >= 14, frame.uint16(6) == relay else { continue }
                reply = Data(frame.dropFirst(8))
            } else {
                reply = frame
            }
            guard reply[1] == 0x5B, RACE.opcode(reply) == pending.opcode else { continue }
            if pending.writing {
                pending.reply = reply
            } else {
                finish(.success(reply))
            }
        }
    }

    private func record(_ message: String) {
        diagnostics.append(message)
        if diagnostics.count > 80 { diagnostics.removeFirst() }
    }

    private func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
