import Foundation
import Testing
@testable import Swarm

/// A stand-in's bytes are checked against the field they came from, so a transcript rewritten
/// in place reads again instead of showing broken images.
struct TranscriptImageTests {
    private static let base64 = Data(repeating: 0xAB, count: 1600).base64EncodedString()

    /// A line as the host has it, and the stand-in its perl would make of the image in it.
    private static func line(opening: String) -> (text: String, ref: TranscriptImage.Ref) {
        let head = #"{"type":"user","message":{"content":[{"type":"image","source":{"#
        let text = head + opening + base64 + #""}}]}}"#
        let offset = UInt64((head + opening).utf8.count)
        return (text, TranscriptImage.Ref(path: "/t.jsonl", offset: offset, length: base64.utf8.count))
    }

    /// What `TranscriptFile.bytes` would read for the ref's window.
    private static func read(_ text: String, _ ref: TranscriptImage.Ref) throws -> String {
        let window = try #require(TranscriptImage.window(of: ref))
        let bytes = Array(text.utf8)
        let start = Int(window.offset), end = min(start + window.length, bytes.count)
        guard start < bytes.count else { return "" }
        return String(decoding: bytes[start..<end], as: UTF8.self)
    }

    @Test func anImageStillInPlaceMatches() throws {
        for opening in [#""data":""#, "data:image/png;base64,"] {
            let (text, ref) = Self.line(opening: opening)
            #expect(TranscriptImage.payload(in: try Self.read(text, ref), length: ref.length) == Self.base64)
        }
    }

    /// Compaction rewrites the file: the same offset now lands in other text.
    @Test func aRewrittenFileDoesNotMatch() throws {
        let (_, ref) = Self.line(opening: #""data":""#)
        let rewritten = String(repeating: #"{"type":"summary","summary":"Compacted the conversation so far."}"# + "\n", count: 200)
        #expect(TranscriptImage.payload(in: try Self.read(rewritten, ref), length: ref.length) == nil)
    }

    /// The file moved by a few bytes: the run is still base64, but not where the stand-in said.
    @Test func aShiftedImageDoesNotMatch() throws {
        let (text, ref) = Self.line(opening: #""data":""#)
        let shifted = TranscriptImage.Ref(path: ref.path, offset: ref.offset + 4, length: ref.length)
        #expect(TranscriptImage.payload(in: try Self.read(text, shifted), length: ref.length) == nil)
        let earlier = TranscriptImage.Ref(path: ref.path, offset: ref.offset - 4, length: ref.length)
        #expect(TranscriptImage.payload(in: try Self.read(text, earlier), length: ref.length) == nil)
    }

    /// A file now shorter than the reference reads short.
    @Test func aShortReadDoesNotMatch() throws {
        let (text, ref) = Self.line(opening: #""data":""#)
        let cut = String(text.prefix(Int(ref.offset) + 100))
        #expect(TranscriptImage.payload(in: try Self.read(cut, ref), length: ref.length) == nil)
    }

    @Test func aReferenceTooEarlyInTheFileHasNoWindow() {
        #expect(TranscriptImage.window(of: .init(path: "/t", offset: 3, length: 100)) == nil)
        #expect(TranscriptImage.window(of: .init(path: "/t", offset: 8, length: 0)) == nil)
        let window = TranscriptImage.window(of: .init(path: "/t", offset: 100, length: 2000))
        #expect(window?.offset == 92 && window?.length == 2009)
    }
}
