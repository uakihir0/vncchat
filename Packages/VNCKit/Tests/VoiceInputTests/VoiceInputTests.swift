import Foundation
import Testing
@testable import VoiceInput

@Suite struct TranscriptTests {
    @Test func appendsFinalSegmentsWithSpaces() {
        var t = Transcript()
        t.apply("Open", isFinal: false)
        #expect(t.text == "Open")
        t.apply("Open Notes", isFinal: true)
        t.apply("and", isFinal: false)
        #expect(t.text == "Open Notes and")
        t.apply("and type hello", isFinal: true)
        #expect(t.text == "Open Notes and type hello")
        #expect(t.volatile.isEmpty)
    }

    @Test func joinsJapaneseWithoutSpaces() {
        var t = Transcript()
        t.apply("メモを", isFinal: true)
        t.apply("開いて", isFinal: true)
        #expect(t.text == "メモを開いて")
    }

    @Test func mergesIntoExistingDraft() {
        let t = Transcript(finalized: "with alice@example.com")
        #expect(t.merged(into: "Sign up") == "Sign up with alice@example.com")
        #expect(t.merged(into: "") == "with alice@example.com")
        #expect(Transcript().merged(into: "keep") == "keep")
        #expect(Transcript(finalized: "開いて").merged(into: "メモを") == "メモを開いて")
        #expect(Transcript(finalized: "open notes").merged(into: "Step 1\n") == "Step 1\nopen notes")
        #expect(Transcript(finalized: "โน้ต").merged(into: "เปิด") == "เปิดโน้ต")
    }
}

/// Real on-device speech recognition. Run with `VNCCHAT_LIVE_SPEECH=1 swift test --filter LiveSpeech`.
@Suite(.timeLimit(.minutes(5)), .enabled(if: ProcessInfo.processInfo.environment["VNCCHAT_LIVE_SPEECH"] == "1"))
struct LiveSpeechTests {
    func speak(_ text: String, voice: String, to url: URL) throws {
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", url.path, "--data-format=LEF32@16000", text]
        try say.run()
        say.waitUntilExit()
        #expect(say.terminationStatus == 0)
    }

    @Test func transcribesEnglish() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vncchat-en.wav")
        try speak("Open the Notes app and create a new note.", voice: "Samantha", to: url)
        let text = try await DictationController.transcribe(fileURL: url, locale: Locale(identifier: "en-US"))
        print("en: \(text)")
        #expect(text.localizedCaseInsensitiveContains("notes"))
        #expect(text.localizedCaseInsensitiveContains("new note"))
    }

    @Test func transcribesJapanese() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vncchat-ja.wav")
        try speak("メモアプリを開いてください。", voice: "Kyoko", to: url)
        let text = try await DictationController.transcribe(fileURL: url, locale: Locale(identifier: "ja-JP"))
        print("ja: \(text)")
        #expect(text.contains("メモ"))
    }

    @Test func streamsLikeLiveDictation() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vncchat-stream.wav")
        try speak("Click the Create Account button.", voice: "Samantha", to: url)
        let text = try await DictationController.transcribeStreaming(fileURL: url, locale: Locale(identifier: "en-US"))
        print("stream: \(text)")
        #expect(text.localizedCaseInsensitiveContains("click"))
        #expect(text.localizedCaseInsensitiveContains("button"))
    }
}
