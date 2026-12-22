import XCTest
@testable import KipKit

final class ConnectionsTests: XCTestCase {
    func testConnectedGitHubStatus() throws {
        let json = #"{"provider":"github","name":"GitHub","configured":true,"state":"connected","install_url":"https://github.com/apps/kip-by-shipyard/installations/new","account":"toddw","account_name":"Todd","repositories":["shipyard-media/kip","shipyard-media/exeat"],"repositories_checked":"2026-12-18T04:10:00Z"}"#
        let github = try JSONDecoder().decode(GitHubConnection.self, from: Data(json.utf8))
        XCTAssertTrue(github.isConnected)
        XCTAssertEqual(github.account, "toddw")
        XCTAssertEqual(github.accountName, "Todd")
        XCTAssertEqual(github.repositories, ["shipyard-media/kip", "shipyard-media/exeat"])
        XCTAssertNotNil(github.repositoriesChecked)
        XCTAssertEqual(github.chooseRepositoriesURL?.host, "github.com")
        XCTAssertNil(github.signIn)
    }

    func testSigningInCarriesTheCode() throws {
        let json = #"{"configured":true,"state":"signing_in","install_url":null,"sign_in":{"code":"WDJB-MJHT","url":"https://github.com/login/device","expires":"2026-12-18T04:25:00Z"}}"#
        let github = try JSONDecoder().decode(GitHubConnection.self, from: Data(json.utf8))
        XCTAssertEqual(github.state, .signingIn)
        XCTAssertEqual(github.signIn?.code, "WDJB-MJHT")
        XCTAssertEqual(github.signIn?.url.absoluteString, "https://github.com/login/device")
        XCTAssertNotNil(github.signIn?.expires)
    }

    func testOnlyGitHubPagesAreOpened() throws {
        let json = #"{"configured":true,"state":"signing_in","install_url":"https://evil.example/apps/x","sign_in":{"code":"AAAA-BBBB","url":"http://github.com/login/device"}}"#
        let github = try JSONDecoder().decode(GitHubConnection.self, from: Data(json.utf8))
        XCTAssertNil(github.chooseRepositoriesURL)
        XCTAssertNil(github.signIn)
    }

    func testNotSetUpAndUnknownStates() throws {
        let notSetUp = try JSONDecoder().decode(GitHubConnection.self, from: Data(#"{"configured":false,"state":"not_set_up","install_url":null}"#.utf8))
        XCTAssertEqual(notSetUp.state, .notSetUp)
        XCTAssertFalse(notSetUp.configured)
        let later = try JSONDecoder().decode(GitHubConnection.self, from: Data(#"{"state":"something_new"}"#.utf8))
        XCTAssertEqual(later.state, .unknown)
    }

    func testPullRequestLinksInAMessage() {
        let text = "Opened https://github.com/shipyard-media/kip/pull/20 and (https://github.com/shipyard-media/exeat/pull/33). Same one again: https://github.com/shipyard-media/kip/pull/20/files"
        let refs = PullRequestRef.find(in: text)
        XCTAssertEqual(refs.map(\.id), ["shipyard-media/kip#20", "shipyard-media/exeat#33"])
        XCTAssertEqual(refs.first?.url.absoluteString, "https://github.com/shipyard-media/kip/pull/20")
    }

    func testNotPullRequestLinksAreIgnored() {
        XCTAssertTrue(PullRequestRef.find(in: "https://github.com/shipyard-media/kip/issues/4").isEmpty)
        XCTAssertTrue(PullRequestRef.find(in: "https://github.com/../kip/pull/4").isEmpty)
        XCTAssertTrue(PullRequestRef.find(in: "https://github.com/a/b/pull/x").isEmpty)
        XCTAssertTrue(PullRequestRef.find(in: "https://gitlab.com/a/b/pull/4").isEmpty)
        XCTAssertNil(PullRequestRef(owner: "a b", repo: "kip", number: 1))
    }

    func testPullRequestStatusAndMerge() throws {
        let json = #"{"repo":"shipyard-media/kip","number":20,"title":"Connections","state":"open","merged":false,"draft":false,"mergeable":true,"mergeable_state":"clean","url":"https://github.com/shipyard-media/kip/pull/20","head":"claude/x","head_sha":"0123456789abcdef0123456789abcdef01234567","base":"main","checks":{"total":3,"passed":3,"failed":0,"running":0}}"#
        let status = try JSONDecoder().decode(PullRequestStatus.self, from: Data(json.utf8))
        XCTAssertTrue(status.isOpen)
        XCTAssertTrue(status.canMerge)
        XCTAssertEqual(status.checks.passed, 3)

        var waiting = status
        waiting.checks = .init(total: 3, passed: 1, failed: 0, running: 2)
        XCTAssertFalse(waiting.canMerge)
        var conflicted = status
        conflicted.mergeable = false
        XCTAssertFalse(conflicted.canMerge)
        var unknown = status
        unknown.mergeable = nil
        XCTAssertTrue(unknown.canMerge)
        var merged = status
        merged.merged = true
        XCTAssertFalse(merged.isOpen)
    }

    func testMergePinsTheReviewedCommitAndRequiresConfirmation() async throws {
        let sha = "0123456789abcdef0123456789abcdef01234567"
        let ref = try XCTUnwrap(PullRequestRef(owner: "owner", repo: "repo", number: 1))
        for reply in [#"{"merged":true}"#, #"{"merged":false}"#, "{}"] {
            StubProtocol.reset(reply: reply)
            do {
                try await StubProtocol.agent().merge(ref, sha: sha)
                XCTAssertEqual(reply, #"{"merged":true}"#)
            } catch {
                XCTAssertNotEqual(reply, #"{"merged":true}"#)
                XCTAssertEqual(error as? AgentError, .mergeNotConfirmed)
            }
            let seen = StubProtocol.seen()
            XCTAssertEqual(seen.count, 1)
            let request = try XCTUnwrap(seen.first)
            XCTAssertEqual(request.method, "POST")
            XCTAssertTrue(request.url.hasSuffix("/v1/connections/github/pulls/owner/repo/1/merge"))
            XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: Data(request.body.utf8)),
                           ["method": "merge", "sha": sha])
        }
    }

    func testMergeRefusesMissingOrInvalidCommits() async throws {
        let ref = try XCTUnwrap(PullRequestRef(owner: "owner", repo: "repo", number: 1))
        let old = try JSONDecoder().decode(PullRequestStatus.self, from: Data(#"{"state":"open","head":"claude/x"}"#.utf8))
        XCTAssertNil(old.headSHA)
        XCTAssertFalse(old.canMerge)
        for value in ["", "claude/x", "abc123", String(repeating: "x", count: 40)] {
            StubProtocol.reset()
            XCTAssertFalse(PullRequestStatus(title: "PR", headSHA: value).canMerge)
            do {
                try await StubProtocol.agent().merge(ref, sha: value)
                XCTFail("sent an unpinned merge")
            } catch {
                XCTAssertEqual(error as? AgentError, .missingHeadCommit)
            }
            XCTAssertTrue(StubProtocol.seen().isEmpty)
        }
    }

    func testPullRequestApprovalShowsWhatItWouldOpen() {
        let json = #"{"type":"approval","approval":{"id":"ap_9","label":"open a pull request in shipyard-media/kip","detail":"POST /repos/shipyard-media/kip/pulls","created":"2026-12-18T04:10:00Z","state":"pending","host":"api.github.com","expires":"2026-12-18T04:20:00Z","pull_request":{"repo":"shipyard-media/kip","title":"Add Connections","body":"Before: …","head":"claude/x","base":"main","draft":false}},"conv":"conv_1","run":"run_1"}"#
        guard case .approval(let a)? = AgentEvent.decode(json) else { return XCTFail("not an approval") }
        XCTAssertEqual(a.title, "Opening a pull request")
        XCTAssertEqual(a.target, "shipyard-media/kip")
        XCTAssertEqual(a.pullRequest?.title, "Add Connections")
        XCTAssertEqual(a.pullRequest?.base, "main")
    }

    @MainActor
    func testStoreWithoutAnAgentRefuses() async {
        let store = ChatStore()
        do {
            _ = try await store.gitHub()
            XCTFail("should throw")
        } catch {
            XCTAssertEqual(error as? AgentError, .notConnected)
        }
    }

    // MARK: Google

    func testConnectedGoogleStatus() throws {
        let json = #"{"provider":"google","name":"Google","configured":true,"state":"connected","account":"todd@example.com","mail":true,"calendar":false}"#
        let google = try JSONDecoder().decode(GoogleConnection.self, from: Data(json.utf8))
        XCTAssertTrue(google.isConnected)
        XCTAssertEqual(google.account, "todd@example.com")
        XCTAssertTrue(google.mail)
        XCTAssertFalse(google.calendar)
        XCTAssertNil(google.signIn)
    }

    func testGoogleSignInOpensOnlyGooglesPage() throws {
        let good = #"{"configured":true,"state":"signing_in","sign_in":{"auth_url":"https://accounts.google.com/o/oauth2/v2/auth?client_id=1-a.apps.googleusercontent.com&state=x","callback_scheme":"com.googleusercontent.apps.1-a"}}"#
        let google = try JSONDecoder().decode(GoogleConnection.self, from: Data(good.utf8))
        XCTAssertEqual(google.state, .signingIn)
        XCTAssertEqual(google.signIn?.url.host, "accounts.google.com")
        XCTAssertEqual(google.signIn?.callbackScheme, "com.googleusercontent.apps.1-a")
        for bad in [
            #"{"state":"signing_in","sign_in":{"auth_url":"https://evil.example/o/oauth2/v2/auth","callback_scheme":"com.googleusercontent.apps.1-a"}}"#,
            #"{"state":"signing_in","sign_in":{"auth_url":"http://accounts.google.com/o/oauth2/v2/auth","callback_scheme":"com.googleusercontent.apps.1-a"}}"#,
            #"{"state":"signing_in","sign_in":{"auth_url":"https://accounts.google.com/o/oauth2/v2/auth","callback_scheme":"https"}}"#,
            #"{"state":"signing_in","sign_in":{"auth_url":"https://accounts.google.com/o/oauth2/v2/auth","callback_scheme":"com.googleusercontent.apps.A B"}}"#,
        ] {
            let decoded = try JSONDecoder().decode(GoogleConnection.self, from: Data(bad.utf8))
            XCTAssertNil(decoded.signIn, bad)
        }
    }

    func testGoogleStatesAndSharedServices() throws {
        let notSetUp = try JSONDecoder().decode(GoogleConnection.self, from: Data(#"{"configured":false,"state":"not_set_up"}"#.utf8))
        XCTAssertEqual(notSetUp.state, .notSetUp)
        let again = try JSONDecoder().decode(GoogleConnection.self, from: Data(#"{"configured":true,"state":"needs_sign_in","account":"a@b.co","mail":true,"calendar":true}"#.utf8))
        XCTAssertEqual(again.state, .needsSignIn)
        XCTAssertEqual(again.sharedServices, "Mail and Calendar")
        XCTAssertEqual(GoogleConnection(state: .connected, calendar: true).sharedServices, "Calendar only")
    }
}
