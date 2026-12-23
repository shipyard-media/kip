import Foundation

/// `KIP_DEMO_LONG_CHAT=40`: one more conversation in the demo, with that many requests, to see how
/// a long chat opens beside the short ones. Its history and its pictures take a moment to arrive,
/// as they do on a phone.
extension DemoAgent {
    static let long = "conv_demo_long"
    static let lastLine = "That's everything for the kitchen. The last box is the one marked tea."

    static var longChatRequests: Int? {
        ProcessInfo.processInfo.environment["KIP_DEMO_LONG_CHAT"].flatMap(Int.init).map { max($0, 1) }
    }

    /// One-line answers, long ones, pages with a picture, and a story, in turn.
    static func longHistory(requests: Int) -> ConversationHistory {
        var messages: [ChatMessage] = []
        var previews: [AgentPreview] = []
        let start = Date().addingTimeInterval(-Double(requests) * 20 * 60)
        for i in 0..<requests {
            let run = "run_demo_long_\(i)"
            let date = start.addingTimeInterval(Double(i) * 20 * 60)
            func add(_ role: ChatMessage.Role, _ text: String) {
                messages.append(ChatMessage(id: "\(long)#\(messages.count)", role: role, text: text, run: run, date: date))
            }
            if i == requests - 1 {
                add(.user, "Anything left?")
                add(.assistant, lastLine)
                continue
            }
            switch i % 5 {
            case 0:
                add(.user, "Is shelf \(i + 1) done?")
                add(.assistant, "Yes.")
            case 1:
                add(.user, "Make a page of what's on shelf \(i + 1).")
                add(.assistant, "Here's the page for shelf \(i + 1). Each thing has its place, and a note where one is missing.")
                previews.append(AgentPreview(id: "prev_\(run)", run: run, path: "shelves/shelf-\(i + 1).html", conv: long,
                                             title: "Shelf \(i + 1)", kind: .page, checked: true, loaded: true,
                                             hasPicture: true, date: date))
            case 2:
                add(.user, "What should go where on the next one, and why?")
                add(.assistant, (1...6).map { "**Row \($0).** Things you use every day go at the front, at the height of your hands. What you need once a month goes behind them, with its name facing you." }.joined(separator: "\n\n"))
            case 3 where i == requests - 2 || i % 20 == 3:
                add(.user, "Tell me a story about a teapot")
                add(.assistant, "# \u{1F4D6} The teapot on shelf \(i + 1)\n\nThere was a teapot that nobody poured from.\n\n---\n\nOne morning the kettle asked it why.\n\n---\n\nSo they made tea, and it was good.")
            default:
                add(.user, "And the cups?")
                add(.assistant, "On the left, handles out.\n\n- Six blue ones\n- Two for guests\n- One with a chip, for pens")
            }
        }
        var history = ConversationHistory(id: long, messages: messages)
        history.previews = previews
        return history
    }

    public func previewPicture(_ id: String) async throws -> Data {
        guard id.hasPrefix("prev_run_demo_long_"), let picture = Data(base64Encoded: Self.demoPicture) else {
            throw AgentError.needsUpdate
        }
        try await Task.sleep(for: .milliseconds(700))
        return picture
    }

    /// A green band over a light page, 16 by 12.
    private static let demoPicture = "iVBORw0KGgoAAAANSUhEUgAAABAAAAAMCAIAAADkharWAAAAG0lEQVR42mOQr7IlCTHQXsPrD29IQqMaBocGADOLuCAfFUHlAAAAAElFTkSuQmCC"
}
