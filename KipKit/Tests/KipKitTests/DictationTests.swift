import XCTest
@testable import KipKit

final class DictationTests: XCTestCase {
    func testFindsTheMacsDictationDoorOnlyThroughKip() {
        let through = AgentAddress(url: URL(string: "http://kip-studio.tail1234.ts.net")!, token: "t")
        XCTAssertEqual(DictationWire.url(for: through)?.absoluteString, "ws://kip-studio.tail1234.ts.net:81/v1/dictation")
        let byAddress = AgentAddress(url: URL(string: "http://100.101.102.103:80")!, token: "t")
        XCTAssertEqual(DictationWire.url(for: byAddress)?.absoluteString, "ws://100.101.102.103:81/v1/dictation")
        for other in ["https://studio.tail1234.ts.net", "http://kip-studio.tail1234.ts.net:7878",
                      "http://192.168.1.20", "http://127.0.0.1:7878", "https://example.com"] {
            XCTAssertNil(DictationWire.url(for: AgentAddress(url: URL(string: other)!, token: "t")), other)
        }
    }

    func testMessagesRoundTrip() {
        let hello = DictationMessage.hello(token: "abc", language: "en")
        XCTAssertEqual(hello.encoded(), #"{"language":"en","token":"abc","type":"hello"}"#)
        XCTAssertEqual(DictationMessage.decode(hello.encoded()), hello)
        XCTAssertEqual(DictationMessage.decode(#"{"type":"text","text":"Hello there","pending":"how are"}"#),
                       .text("Hello there", pending: "how are"))
        XCTAssertEqual(DictationMessage.decode(#"{"type":"unavailable","reason":"preparing"}"#)?.reason, "preparing")
        XCTAssertNil(DictationMessage.decode(#"{"type":"shout"}"#))
        XCTAssertNil(DictationMessage.decode("not json"))
    }

    func testReasonsBecomeErrors() {
        XCTAssertEqual(RemoteDictationError(reason: "off"), .off)
        XCTAssertEqual(RemoteDictationError(reason: "preparing"), .preparing)
        XCTAssertEqual(RemoteDictationError(reason: "busy"), .busy)
        XCTAssertEqual(RemoteDictationError(reason: "unpaired"), .unpaired)
        XCTAssertEqual(RemoteDictationError(reason: nil), .unreachable)
    }

    func testPCMRoundTripsWithinAQuantizationStep() {
        let samples: [Float] = [0, 0.5, -0.5, 1, -1, 0.25, 2, -3, .nan]
        let data = PCM16.encode(samples)
        XCTAssertEqual(data.count, samples.count * 2)
        let back = PCM16.decode(data)
        let expected: [Float] = [0, 0.5, -0.5, 1, -1, 0.25, 1, -1, 0]
        for (a, b) in zip(back, expected) { XCTAssertEqual(a, b, accuracy: 1.0 / 32767) }
        // Little-endian: 0.5 is 16384 = 0x4000.
        XCTAssertEqual(Array(data[2...3]), [0x00, 0x40])
        XCTAssertEqual(PCM16.decode(Data([1, 2, 3])).count, 1)
    }

    func testSettlesAllButTheLastSegment() {
        var t = LiveTranscript()
        t.update(with: [SpokenSegment(start: 0, end: 1.2, text: " Hello there.")])
        XCTAssertEqual(t.settledText, "")
        XCTAssertEqual(t.text, "Hello there.")

        t.update(with: [SpokenSegment(start: 0, end: 1.2, text: " Hello there."),
                        SpokenSegment(start: 1.2, end: 2.0, text: " How are")])
        XCTAssertEqual(t.settledText, "Hello there.")
        XCTAssertEqual(t.pendingText, "How are")
        XCTAssertEqual(t.settledUntil, 1.2)

        // The model now hears only from 1.2 s on.
        t.update(with: [SpokenSegment(start: 1.2, end: 2.6, text: " How are you doing today?")])
        XCTAssertEqual(t.text, "Hello there. How are you doing today?")

        t.finish(with: [SpokenSegment(start: 1.2, end: 2.9, text: " How are you doing today?"),
                        SpokenSegment(start: 3.0, end: 3.4, text: "[BLANK_AUDIO]")])
        XCTAssertEqual(t.settledText, "Hello there. How are you doing today?")
        XCTAssertEqual(t.pendingText, "")
    }

    func testIgnoresNoiseAndAlreadySettledSpeech() {
        var t = LiveTranscript()
        t.update(with: [SpokenSegment(start: 0, end: 1, text: "One."), SpokenSegment(start: 1, end: 2, text: "Two.")])
        t.update(with: [SpokenSegment(start: 0, end: 1, text: "One."), SpokenSegment(start: 1, end: 2, text: "(music)"),
                        SpokenSegment(start: 2, end: 3, text: "Three.")])
        XCTAssertEqual(t.settledText, "One.")
        XCTAssertEqual(t.pendingText, "Three.")
        for noise in ["[BLANK_AUDIO]", " (wind blowing) ", "*sigh*", "   ", "<|nocaptions|>"] {
            XCTAssertTrue(SpokenSegment(start: 0, end: 1, text: noise).isNoise, noise)
        }
        XCTAssertFalse(SpokenSegment(start: 0, end: 1, text: "(see above) and more").isNoise)
    }

    func testDictationFollowsWhatYouTyped() {
        XCTAssertEqual(DictationDraft(before: "").text(with: " Hello "), "Hello")
        XCTAssertEqual(DictationDraft(before: "Note:").text(with: "buy milk"), "Note: buy milk")
        XCTAssertEqual(DictationDraft(before: "Note: ").text(with: "buy milk"), "Note: buy milk")
        XCTAssertEqual(DictationDraft(before: "Line one\n").text(with: "two"), "Line one\ntwo")
        XCTAssertEqual(DictationDraft(before: "Keep").text(with: "  "), "Keep")
    }

    func testLanguageCodeIsJustTheLanguage() {
        XCTAssertEqual(DictationWire.languageCode(for: Locale(identifier: "en_US")), "en")
        XCTAssertEqual(DictationWire.languageCode(for: Locale(identifier: "pt-BR")), "pt")
    }
}
