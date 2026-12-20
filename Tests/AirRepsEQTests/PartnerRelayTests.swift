import Foundation
import Testing
@testable import AirRepsEQ

struct PartnerRelayTests {
    @Test func discoversAWSRelayWithDifferentIdentifiers() {
        let original = Data([0x05, 0x5B, 0x0A, 0, 0, 0x0D, 0, 0, 5, 0x12, 2, 0x0F, 3, 5])
        let reconnected = Data([0x05, 0x5B, 8, 0, 0, 0x0D, 0, 0, 5, 0x0B, 3, 5])

        #expect(RACE.partnerRelayAddress(in: original) == 0x1205)
        #expect(RACE.partnerRelayAddress(in: reconnected) == 0x0B05)
    }

    @Test func rejectsMissingAmbiguousAndIncompletePeerLists() {
        let missing = Data([0x05, 0x5B, 6, 0, 0, 0x0D, 0, 0, 3, 5])
        let ambiguous = Data([0x05, 0x5B, 8, 0, 0, 0x0D, 0, 0, 5, 0x12, 5, 0x0B])
        let incomplete = Data([0x05, 0x5B, 8, 0, 0, 0x0D, 0, 0, 5, 0x0B])

        #expect(RACE.partnerRelayAddress(in: missing) == nil)
        #expect(RACE.partnerRelayAddress(in: ambiguous) == nil)
        #expect(RACE.partnerRelayAddress(in: incomplete) == nil)
    }
}
