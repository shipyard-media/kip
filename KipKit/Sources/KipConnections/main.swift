// kip-connections: Kip for Mac's helper for Apple Contacts, Notes, Reminders and Messages.
//
//   kip-connections mcp contacts|notes|reminders|messages
//                                                  an MCP server over stdio, one per connection
//   kip-connections status                         what macOS allows, as JSON; never asks
//   kip-connections route                          picks a message's route with Apple's
//                                                  on-device model: {instructions, prompt,
//                                                  routes} on stdin, {"route": name} out
//   kip-connections title                          names a chat with the same model:
//                                                  {instructions, prompt} in, {"title": text} out
//
// The agent on the Mac starts it for each connection that's on. It holds no keys, opens no
// network connections, and never asks macOS for access itself: Kip for Mac does that, in the
// foreground. Because Kip starts the agent, which starts this helper, macOS counts it as Kip.
// The Messages history is the exception: this can't open it, and asks Kip Messages, which can.
import Foundation
#if os(macOS)
import KipKit
#if canImport(FoundationModels)
import FoundationModels
#endif

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let usage = "usage: kip-connections mcp contacts|notes|reminders|messages | kip-connections status | kip-connections route | kip-connections title"

/// The route Apple's on-device model picks for a message, limited to the names it's given.
/// planloopd asks this before a message starts (its decision step) and waits only briefly;
/// nothing leaves the Mac. Exits with an error, and planloopd decides another way, when the
/// model isn't there: Apple Intelligence off, an older macOS, or a Mac without it.
func route() async {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let object = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
          let instructions = object["instructions"] as? String,
          let prompt = object["prompt"] as? String,
          let routes = object["routes"] as? [String], !routes.isEmpty
    else { fail("route: expected {instructions, prompt, routes} on stdin") }
    #if canImport(FoundationModels)
    if #available(macOS 26.0, *) {
        guard case .available = SystemLanguageModel.default.availability else { fail("route: the on-device model isn't available") }
        do {
            let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Route", anyOf: routes), dependencies: [])
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: prompt, schema: schema, options: GenerationOptions(temperature: 0))
            let picked = try response.content.value(String.self)
            guard routes.contains(picked) else { fail("route: no route in the answer") }
            let out = try JSONSerialization.data(withJSONObject: ["route": picked])
            FileHandle.standardOutput.write(out)
            FileHandle.standardOutput.write(Data("\n".utf8))
            exit(0)
        } catch {
            fail("route: \(error.localizedDescription)")
        }
    }
    #endif
    fail("route: the on-device model needs a newer macOS")
}

/// A chat's name in a few words, from Apple's on-device model. planloopd asks when a plan
/// answers the chat, so that naming it costs nothing.
func title() async {
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let object = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
          let instructions = object["instructions"] as? String,
          let prompt = object["prompt"] as? String
    else { fail("title: expected {instructions, prompt} on stdin") }
    #if canImport(FoundationModels)
    if #available(macOS 26.0, *) {
        guard case .available = SystemLanguageModel.default.availability else { fail("title: the on-device model isn't available") }
        do {
            let session = LanguageModelSession(instructions: instructions)
            let options = GenerationOptions(temperature: 0, maximumResponseTokens: 40)
            let response = try await session.respond(to: prompt, options: options)
            let out = try JSONSerialization.data(withJSONObject: ["title": response.content])
            FileHandle.standardOutput.write(out)
            FileHandle.standardOutput.write(Data("\n".utf8))
            exit(0)
        } catch {
            fail("title: \(error.localizedDescription)")
        }
    }
    #endif
    fail("title: the on-device model needs a newer macOS")
}

let args = Array(CommandLine.arguments.dropFirst())
let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"

switch args.first {
case "route":
    await route()
case "title":
    await title()
case "status":
    var report: [String: JSONValue] = [:]
    for kind in AppleConnections.Kind.allCases {
        report[kind.rawValue] = .string(AppleAccess.state(kind).rawValue)
    }
    print(JSONValue.object(report).jsonText)
case "mcp":
    guard args.count == 2, let kind = AppleConnections.Kind(rawValue: args[1]) else { fail(usage) }
    let provider: any MCPToolProvider
    switch kind {
    case .contacts: provider = ContactsTools(store: ContactsFrameworkStore())
    case .notes: provider = NotesTools(store: AppleScriptNotesStore())
    case .reminders: provider = RemindersTools(store: EventKitRemindersStore())
    case .messages: provider = MessagesTools(store: MacMessagesStore(), people: ContactsPeople())
    }
    setvbuf(stdout, nil, _IOLBF, 0)
    MCPLineServer(provider: provider, version: version).run(
        readLine: { Swift.readLine(strippingNewline: true) },
        write: { line in
            print(line)
            fflush(stdout)
        }
    )
default:
    fail(usage)
}
#else
FileHandle.standardError.write(Data("kip-connections runs on a Mac.\n".utf8))
exit(2)
#endif
