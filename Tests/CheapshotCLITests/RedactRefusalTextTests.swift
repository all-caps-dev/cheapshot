// Swift. Pins the exact sentence `Output.redactRefusal` prints for every `RefusedReason` case
// (CHE-688). These are pure string assertions: no engine, no Vision, no fixture. A wording change
// here is a user-facing change and must update these strings on purpose.
//
// Every reason in `RefusedReason` is listed with its exact current sentence. The completeness test
// walks `RefusedReason.allCases`, so a new case fails until it gets words and an assertion.
import XCTest
@testable import CheapshotCLI
@testable import CheapshotCore

final class RedactRefusalTextTests: XCTestCase {
    // The exact sentences as they stand in Sources/CheapshotCLI/Output.swift. `unstableMask` names
    // the engine's round cap, which is `Redact.maxRounds` (3) today; the literal pins that number
    // too, so a cap change has to touch this test as well.
    private let expected: [RefusedReason: String] = [
        .unread: "no text found after a retry, though it looks like a screenshot; nothing was written",
        .unstableMask: "new text to paint kept turning up after 3 rounds; nothing was written",
        .verifyFailed: "the painted copy did not pass its pixel check or could not be read back; nothing was written",
        .metadataCheckFailed: "the encoded copy held metadata outside the allowed list; nothing was written",
        .noText: "no text was found and photos without text are not written; nothing was written",
    ]

    /// Every reason maps to a sentence, and the sentence is exactly the one pinned above.
    func testEveryReasonHasItsExactSentence() {
        for reason in RefusedReason.allCases {
            guard let want = expected[reason] else {
                XCTFail("RefusedReason.\(reason) has no pinned sentence; add it to `expected`")
                continue
            }
            XCTAssertEqual(Output.redactRefusal(reason), want, "sentence drifted for \(reason.rawValue)")
        }
    }

    func testUnreadSentence() {
        XCTAssertEqual(Output.redactRefusal(.unread),
                       "no text found after a retry, though it looks like a screenshot; nothing was written")
    }

    func testUnstableMaskSentence() {
        XCTAssertEqual(Output.redactRefusal(.unstableMask),
                       "new text to paint kept turning up after 3 rounds; nothing was written")
    }

    func testVerifyFailedSentence() {
        XCTAssertEqual(Output.redactRefusal(.verifyFailed),
                       "the painted copy did not pass its pixel check or could not be read back; nothing was written")
    }

    func testMetadataCheckFailedSentence() {
        XCTAssertEqual(Output.redactRefusal(.metadataCheckFailed),
                       "the encoded copy held metadata outside the allowed list; nothing was written")
    }

    func testNoTextSentence() {
        XCTAssertEqual(Output.redactRefusal(.noText),
                       "no text was found and photos without text are not written; nothing was written")
    }

    /// The pinned table covers every case and nothing more, so a case cannot slip past unasserted.
    func testPinnedTableMatchesEveryCase() {
        XCTAssertEqual(Set(expected.keys), Set(RefusedReason.allCases))
    }

    /// Rule 31: no refusal sentence claims the copy is clean or safe. Every one says nothing was
    /// written, which is the only promise a refusal makes.
    func testEverySentenceSaysNothingWasWrittenAndNeverCleanOrSafe() {
        for reason in RefusedReason.allCases {
            let sentence = Output.redactRefusal(reason)
            XCTAssertTrue(sentence.contains("nothing was written"), "\(reason.rawValue) must say nothing was written")
            XCTAssertFalse(sentence.lowercased().contains("clean"), "\(reason.rawValue) must not say clean")
            XCTAssertFalse(sentence.lowercased().contains("safe"), "\(reason.rawValue) must not say safe")
        }
    }
}
