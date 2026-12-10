import Testing
@testable import RFB

@Suite struct RFBTests {
    @Test func protocolVersionIsWellFormed() {
        #expect(RFB.protocolVersion.utf8.count == 12)
    }
}
