import XCTest
@testable import KipKit

final class ToolLabelTests: XCTestCase {
    func testTheBrowserAndTheCartReadAsWhatTheyDo() {
        XCTAssertEqual(ToolLabel.describe("exeat.browser_open"), "Opening a web page")
        XCTAssertEqual(ToolLabel.describe("browser__open"), "Opening a web page")
        XCTAssertEqual(ToolLabel.describe("exeat.browser_read"), "Looking at a web page")
        XCTAssertEqual(ToolLabel.describe("exeat.browser_click"), "Using a website")
        XCTAssertEqual(ToolLabel.describe("exeat.browser_type"), "Using a website")
        XCTAssertEqual(ToolLabel.describe("exeat.browser_screenshot"), "Taking a picture of a page")
        XCTAssertEqual(ToolLabel.describe("user.show_cart"), "Showing you the cart")
        XCTAssertEqual(WorkKind(tool: "exeat.browser_open"), .webPage)
        XCTAssertEqual(WorkKind(tool: "exeat.browser_click"), .website)
        XCTAssertEqual(ToolLabel.describe("exeat.shop_search"), "Searching a store")
        XCTAssertEqual(ToolLabel.describe("shop__search"), "Searching a store")
        XCTAssertEqual(ToolLabel.describe("exeat.shop_cart"), "Filling the cart")
        XCTAssertEqual(ToolLabel.describe("shop__cart"), "Filling the cart")
        XCTAssertEqual(WorkKind(tool: "exeat.shop_cart"), .website)
        XCTAssertEqual(WorkKind(tool: "shop__search"), .website)
        XCTAssertEqual(WorkKind(tool: "user.show_cart"), .show)
    }

    func testToolsReadAsWhatTheyDo() {
        XCTAssertEqual(ToolLabel.describe("exeat.read"), "Reading a file")
        XCTAssertEqual(ToolLabel.describe("exeat.write"), "Editing a file")
        XCTAssertEqual(ToolLabel.describe("exeat.edit"), "Editing a file")
        XCTAssertEqual(ToolLabel.describe("fs.write"), "Editing a file")
        XCTAssertEqual(ToolLabel.describe("exeat.glob"), "Searching files")
        XCTAssertEqual(ToolLabel.describe("exeat.grep"), "Searching files")
        XCTAssertEqual(ToolLabel.describe("exeat.exec"), "Running a command")
        XCTAssertEqual(ToolLabel.describe("shell.exec"), "Running a command")
        XCTAssertEqual(ToolLabel.describe("exeat.install"), "Installing software")
        XCTAssertEqual(WorkKind(tool: "exeat.install"), .install)
        let install = ToolLabel.approval(tool: nil, label: "install Node packages vite, three")
        XCTAssertEqual(install.title, "Installing Node packages")
        XCTAssertEqual(install.target, "vite, three")
        XCTAssertEqual(ToolLabel.approval(tool: nil, label: "install Rust").title, "Installing Rust")
        XCTAssertNil(ToolLabel.approval(tool: nil, label: "install Rust").target)
        XCTAssertEqual(ToolLabel.approval(tool: nil, label: "install Rust crates ripgrep").title, "Installing Rust crates")
        XCTAssertEqual(ToolLabel.approval(tool: nil, label: "install System packages ffmpeg").title, "Installing system packages")
        XCTAssertEqual(ToolLabel.approval(tool: nil, label: "install the project's Node packages").title, "Installing the project's Node packages")
        XCTAssertEqual(ToolLabel.describe("exeat.run"), "Working on your project")
        XCTAssertEqual(ToolLabel.describe("exeat.run", agent: "Grok Build"), "Grok Build is working on your project")
        XCTAssertEqual(ToolLabel.describe("exeat.run", agent: ""), "Working on your project")
        XCTAssertEqual(ToolLabel.describe("exeat.read", agent: "Grok Build"), "Reading a file")
        XCTAssertEqual(ToolLabel.describe("exeat.web_fetch"), "Reading a web page")
        XCTAssertEqual(ToolLabel.describe("web.get"), "Reading a web page")
        XCTAssertEqual(ToolLabel.describe("web.post"), "Using a website")
        XCTAssertEqual(ToolLabel.describe("memory.search"), "Checking its memory")
        XCTAssertEqual(ToolLabel.describe("memory.read"), "Checking its memory")
        XCTAssertEqual(ToolLabel.describe("memory.write"), "Saving to memory")
        XCTAssertEqual(ToolLabel.describe("memory.append"), "Saving to memory")
        XCTAssertEqual(ToolLabel.describe("musterbook.memory.delete"), "Forgetting something")
        XCTAssertEqual(ToolLabel.approval(tool: "musterbook.memory.delete", label: "musterbook.memory.delete: Boat word").target, "Boat word")
        XCTAssertEqual(ToolLabel.describe("musterbook__memory_search"), "Checking its memory")
        XCTAssertEqual(ToolLabel.describe("user.ask"), "Asking you")
        XCTAssertEqual(ToolLabel.describe("user.notify"), "Letting you know")
        XCTAssertEqual(ToolLabel.describe("user.show"), "Showing you what it made")
        XCTAssertEqual(ToolLabel.describe("preview.check"), "Trying it out on your Mac")
        XCTAssertEqual(ToolLabel.describe("photos.open"), "Looking at a photo again")
        XCTAssertEqual(ToolLabel.describe("photos__open"), "Looking at a photo again")
        XCTAssertEqual(ToolLabel.describe("skills.find"), "Looking up a skill")
        XCTAssertEqual(ToolLabel.describe("something.new"), "Using a tool")
    }

    func testSkillToolsAreAboutSkillsNotMemory() {
        // Musterbook's skill tools are named musterbook.skills.*, so they used to read as memory.
        XCTAssertEqual(ToolLabel.describe("musterbook.skills.write"), "Saving a skill")
        XCTAssertEqual(ToolLabel.describe("skill.open"), "Using a skill")
        XCTAssertEqual(ToolLabel.describe("skill__open"), "Using a skill")
        XCTAssertEqual(ToolLabel.describe("skill.page"), "Making the page")
        XCTAssertEqual(ToolLabel.describe("musterbook.skills.delete"), "Deleting a skill")
        XCTAssertEqual(ToolLabel.describe("musterbook.skills.list"), "Looking up a skill")
        XCTAssertEqual(ToolLabel.describe("musterbook.skills.read"), "Looking up a skill")
        XCTAssertEqual(ToolLabel.describe("musterbook__skills_write"), "Saving a skill")
        XCTAssertEqual(ToolLabel.describe("musterbook__skills_delete"), "Deleting a skill")
        XCTAssertEqual(ToolLabel.describe("skills.find"), "Looking up a skill")
        // Memory tools still read as memory.
        XCTAssertEqual(ToolLabel.describe("musterbook.memory.write"), "Saving to memory")
        XCTAssertEqual(ToolLabel.describe("musterbook.memory.search"), "Checking its memory")

        let save = ToolLabel.approval(tool: "musterbook.skills.write", label: "musterbook.skills.write: split-check")
        XCTAssertEqual(save.title, "Saving a skill")
        XCTAssertEqual(save.target, "split-check")
        let delete = ToolLabel.approval(tool: "musterbook.skills.delete", label: "musterbook.skills.delete: split-check")
        XCTAssertEqual(delete.title, "Deleting a skill")
        XCTAssertEqual(delete.target, "split-check")
    }

    func testSkillApprovalRecordsReadAsSkills() throws {
        let json = """
        {"id":"c","messages":[{"seq":9,"run":"r","role":"user","content":"","kind":"approval","id":"tc_9",
         "tool":"musterbook.skills.write","label":"musterbook.skills.write: split-check","state":"approved"}]}
        """
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        guard case .record(let record)? = history.messages.first?.kind else { return XCTFail("expected an approval record") }
        XCTAssertEqual(record.title, "Saving a skill")
        XCTAssertEqual(record.target, "split-check")
    }

    func testNoLabelNamesAPiece() {
        for tool in ["exeat.read", "exeat.run", "exeat.sock", "memory.search", "planloop.anything", "musterbook__x"] {
            let words = ToolLabel.describe(tool).lowercased()
            for part in ["planloop", "exeat", "musterbook", "."] {
                XCTAssertFalse(words.contains(part), "\(tool): \(words)")
            }
        }
    }

    func testApprovalTitlesAreWhatItWantsToDoAndToWhat() {
        var plain = ToolLabel.approval(tool: "exeat.read", label: "exeat.read: README.md")
        XCTAssertEqual(plain.title, "Reading a file")
        XCTAssertEqual(plain.target, "README.md")

        plain = ToolLabel.approval(tool: "shell.exec", label: "shell.exec: brew upgrade")
        XCTAssertEqual(plain.title, "Running a command")
        XCTAssertEqual(plain.target, "brew upgrade")

        // No title or path in the arguments: the agent puts them all in the label.
        plain = ToolLabel.approval(tool: "mail.send", label: "mail.send: {\"to\":\"a@b.c\"}")
        XCTAssertEqual(plain.title, "Using a tool")
        XCTAssertNil(plain.target)

        plain = ToolLabel.approval(tool: "shell.exec", label: "Run the tests")
        XCTAssertEqual(plain.title, "Run the tests")
        XCTAssertNil(plain.target)

        plain = ToolLabel.approval(tool: "exeat.write", label: nil)
        XCTAssertEqual(plain.title, "Editing a file")
        XCTAssertNil(plain.target)

        // The sandbox's own labels.
        plain = ToolLabel.approval(tool: nil, label: "connect api.github.com")
        XCTAssertEqual(plain.title, "Connecting to a website")
        XCTAssertEqual(plain.target, "api.github.com")
        plain = ToolLabel.approval(tool: nil, label: "open linkedin.com")
        XCTAssertEqual(plain.title, "Opening a website")
        XCTAssertEqual(plain.target, "linkedin.com")
        plain = ToolLabel.approval(tool: nil, label: "git push --force")
        XCTAssertEqual(plain.title, "Sending changes to a code repository")
        plain = ToolLabel.approval(tool: nil, label: "exeat.read: notes.txt")
        XCTAssertEqual(plain.title, "Reading a file")
        XCTAssertEqual(plain.target, "notes.txt")
        plain = ToolLabel.approval(tool: nil, label: "Let it reach the calendar")
        XCTAssertEqual(plain.title, "Let it reach the calendar")
    }

    func testApprovalRecordsNeverShowAToolName() throws {
        let json = """
        {"id":"tc_1","kind":"tool","tool":"exeat.read","label":"exeat.read: README.md",
         "args":{"path":"README.md"},"conv":"c","run":"r","state":"pending"}
        """
        let record = try JSONDecoder().decode(PlanloopApproval.self, from: Data(json.utf8))
        let approval = record.approval
        XCTAssertEqual(approval.title, "Reading a file")
        XCTAssertEqual(approval.target, "README.md")
        for words in [approval.title, approval.target ?? ""] {
            XCTAssertFalse(words.lowercased().contains("exeat"), words)
        }
    }
}
