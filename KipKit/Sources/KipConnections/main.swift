// kip-connections: Kip for Mac's helper for Apple Contacts, Apple Notes and Apple Reminders.
//
//   kip-connections mcp contacts|notes|reminders   an MCP server over stdio, one per connection
//   kip-connections status                         what macOS allows, as JSON; never asks
//
// The agent on the Mac starts it for each connection that's on. It holds no keys, opens no
// network connections, and never asks macOS for access itself: Kip for Mac does that, in the
// foreground. Because Kip starts the agent, which starts this helper, macOS counts it as Kip.
import Foundation
#if os(macOS)
import KipKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let usage = "usage: kip-connections mcp contacts|notes|reminders | kip-connections status"
let args = Array(CommandLine.arguments.dropFirst())
let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1"

switch args.first {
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
