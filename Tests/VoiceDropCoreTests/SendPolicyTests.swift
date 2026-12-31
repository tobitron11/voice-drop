import Testing
@testable import VoiceDropCore

@Suite struct SendPolicyTests {
    @Test func shortHoldCancelsEvenWithText() {
        #expect(SendPolicy.decide(holdSeconds: 0.29, text: "Hallo") == .cancel)
        #expect(SendPolicy.decide(holdSeconds: 0, text: nil) == .cancel)
    }

    @Test func thresholdIsInclusive() {
        #expect(SendPolicy.decide(holdSeconds: 0.3, text: "Hallo") == .send("Hallo"))
    }

    @Test(arguments: [nil, "", "   ", "\n\t "])
    func emptyTextIsNothingUnderstood(text: String?) {
        #expect(SendPolicy.decide(holdSeconds: 2, text: text) == .empty)
    }

    @Test func textIsTrimmed() {
        #expect(SendPolicy.decide(holdSeconds: 2, text: "  Ruf Anna an.\n") == .send("Ruf Anna an."))
    }
}
