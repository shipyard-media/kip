// Kip Messages: the small part of Kip that reads this Mac login's Messages history.
//
// It's an app of its own so that macOS can give the history to it alone: Kip, the agent and
// everything else Kip runs stay without that access. It opens one file, read-only, answers a
// short list of questions about it (MessagesReading/Wire.swift), makes no network connections,
// sends nothing, writes nothing, and quits when it's idle. launchd starts it when Kip asks
// something; opening it by hand does nothing.
import Foundation
#if os(macOS)
import MessagesReading

MessagesReaderServer.run()
#else
FileHandle.standardError.write(Data("Kip Messages runs on a Mac.\n".utf8))
exit(2)
#endif
