import XCTest
@testable import KipKit

final class ToolLabelTests: XCTestCase {
    func testToolsReadAsWhatTheyDo() {
        XCTAssertEqual(ToolLabel.describe("exeat.read"), "Reading a file")
        XCTAssertEqual(ToolLabel.describe("exeat.write"), "Editing a file")
        XCTAssertEqual(ToolLabel.describe("exeat.edit"), "Editing a file")
        XCTAssertEqual(ToolLabel.describe("fs.write"), "Editing a file")
        XCTAssertEqual(ToolLabel.describe("exeat.glob"), "Searching files")
        XCTAssertEqual(ToolLabel.describe("exeat.grep"), "Searching files")
        XCTAssertEqual(ToolLabel.describe("exeat.exec"), "Running a command")
        XCTAssertEqual(ToolLabel.describe("shell.exec"), "Running a command")
        XCTAssertEqual(ToolLabel.describe("exeat.run"), "Working on your project")
        XCTAssertEqual(ToolLabel.describe("exeat.web_fetch"), "Reading a web page")
        XCTAssertEqual(ToolLabel.describe("web.get"), "Reading a web page")
        XCTAssertEqual(ToolLabel.describe("web.post"), "Using a website")
        XCTAssertEqual(ToolLabel.describe("memory.search"), "Checking its memory")
        XCTAssertEqual(ToolLabel.describe("memory.read"), "Checking its memory")
        XCTAssertEqual(ToolLabel.describe("memory.write"), "Saving to memory")
        XCTAssertEqual(ToolLabel.describe("memory.append"), "Saving to memory")
        XCTAssertEqual(ToolLabel.describe("musterbook__memory_search"), "Checking its memory")
        XCTAssertEqual(ToolLabel.describe("user.ask"), "Asking you")
        XCTAssertEqual(ToolLabel.describe("user.notify"), "Letting you know")
        XCTAssertEqual(ToolLabel.describe("skills.find"), "Looking up a skill")
        XCTAssertEqual(ToolLabel.describe("something.new"), "Using a tool")
    }

    func testApprovalTitlesDropTheToolsName() {
        XCTAssertEqual(PlanloopApproval.plainTitle(label: "exeat.read: README.md", tool: "exeat.read"), "README.md")
        XCTAssertEqual(PlanloopApproval.plainTitle(label: "exeat.exec", tool: "exeat.exec"), "Running a command")
        XCTAssertEqual(PlanloopApproval.plainTitle(label: nil, tool: "exeat.write"), "Editing a file")
        XCTAssertEqual(PlanloopApproval.plainTitle(label: "Run a command", tool: "shell.exec"), "Run a command")
        XCTAssertEqual(PlanloopApproval.plainTitle(label: "Upgrade packages", tool: nil), "Upgrade packages")
    }

    func testNoLabelNamesAPiece() {
        for tool in ["exeat.read", "exeat.run", "exeat.sock", "memory.search", "planloop.anything", "musterbook__x"] {
            let words = ToolLabel.describe(tool).lowercased()
            for part in ["planloop", "exeat", "musterbook", "."] {
                XCTAssertFalse(words.contains(part), "\(tool): \(words)")
            }
        }
    }
}
