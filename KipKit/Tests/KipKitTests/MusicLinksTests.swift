import XCTest
@testable import KipKit

/// The card under a music link (kip#200): which links get one, and what it's called.
final class MusicLinksTests: XCTestCase {
    private let track = "https://open.spotify.com/track/6dGnYIeXmHdcikdzNNDMm2"
    private let song = "https://music.apple.com/us/song/here-comes-the-sun-2019-mix/1474815898"

    private func link(_ text: String) -> MusicLink? { URL(string: text).flatMap(MusicLink.init) }

    func testFindsLinksThroughTheirMarkdownInOrder() {
        let replies = [
            "Try \(track), or \(song).",
            "- **[Here Comes the Sun](\(track))**\n- <\(song)>",
            "| Song | Link |\n| --- | --- |\n| One | \(track) |\n| Two | **\(song)** |",
        ]
        for reply in replies {
            XCTAssertEqual(MusicLink.find(in: reply).map(\.url.absoluteString), [track, song], reply)
        }
    }

    func testTheSameSongTwiceIsOneCard() {
        XCTAssertEqual(MusicLink.find(in: "[\(track)](\(track)?si=abc)").count, 1)
    }

    func testAtMostFiveCards() {
        let many = (0..<9).map { "https://open.spotify.com/track/6dGnYIeXmHdcikdzNNDMm\($0)" }.joined(separator: "\n")
        XCTAssertEqual(MusicLink.find(in: many).count, 5)
    }

    func testCodeAndOtherLinksGetNoCard() {
        XCTAssertEqual(MusicLink.find(in: "```\n\(track)\n```"), [])
        let others = [
            "https://open.spotify.com/", "https://open.spotify.com/search/sun", "https://open.spotify.com/track/short1",
            "https://open.spotify.com.example.com/track/6dGnYIeXmHdcikdzNNDMm2", "http://open.spotify.com/track/6dGnYIeXmHdcikdzNNDMm2",
            "https://me@open.spotify.com/track/6dGnYIeXmHdcikdzNNDMm2",
            "https://music.apple.com/us/browse", "https://music.apple.com/us/album/abbey-road", "https://example.com/music.apple.com/",
        ]
        for other in others { XCTAssertNil(link(other), other) }
    }

    func testOnlyWhatNamesTheSongIsKept() {
        XCTAssertEqual(link("https://open.spotify.com/intl-de/track/6dGnYIeXmHdcikdzNNDMm2?si=whoshared")?.url.absoluteString, track)
        XCTAssertEqual(link("https://music.apple.com/us/album/abbey-road/1441133180?i=1441133289&at=whoshared")?.url.absoluteString,
                       "https://music.apple.com/us/album/abbey-road/1441133180?i=1441133289")
        XCTAssertEqual(link("https://music.apple.com/us/album/abbey-road/1441133180?i=1441133289")?.item, "1441133289")
        XCTAssertNotNil(link("https://music.apple.com/us/playlist/the-beatles-top-100-songs/pl.c55464e6a70744c2aba3e0a281305c7e"))
    }

    func testOpensInTheServicesOwnApp() {
        XCTAssertEqual(link(track)?.appURL.absoluteString, "spotify:track:6dGnYIeXmHdcikdzNNDMm2")
        XCTAssertEqual(link(song)?.appURL.absoluteString, "music://music.apple.com/us/song/here-comes-the-sun-2019-mix/1474815898")
    }

    func testTheTitleLeavesOutTheService() throws {
        let apple = try XCTUnwrap(link(song)), spotify = try XCTUnwrap(link(track))
        XCTAssertEqual(apple.title(from: "\u{200E}Here Comes the Sun by The Beatles on Apple Music", page: apple.url), "Here Comes the Sun by The Beatles")
        XCTAssertEqual(spotify.title(from: "Here Comes The Sun - Remastered 2009", page: spotify.url), "Here Comes The Sun - Remastered 2009")
    }

    func testAPageThatIsNotTheSongsGetsNoCard() throws {
        let spotify = try XCTUnwrap(link(track))
        XCTAssertNil(spotify.title(from: "Spotify \u{2013} Web Player", page: spotify.url))
        XCTAssertNil(spotify.title(from: nil, page: spotify.url))
        XCTAssertNil(spotify.title(from: "Log in", page: URL(string: "https://accounts.spotify.com/login")))
        // An album's song can also have a page of its own.
        let onAlbum = try XCTUnwrap(link("https://music.apple.com/us/album/a-name/1441133180?i=1474815898"))
        XCTAssertEqual(onAlbum.title(from: "Here Comes the Sun", page: URL(string: song)), "Here Comes the Sun")
        XCTAssertNil(onAlbum.title(from: "A name", page: URL(string: "https://music.apple.com/us/album/a-name/1441133180")))
    }
}
