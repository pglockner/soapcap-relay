import AVFoundation
import os
import XCTest
@testable import SoapcapCapture

/// The Mac's clock, set by the test. It doesn't begin at zero.
final class TestClock: Sendable {
    private let time = OSAllocatedUnfairLock(initialState: 1000.0)
    var now: Double { get { time.withLock { $0 } } set { time.withLock { $0 = newValue } } }
    var session: SessionTime { SessionTime { self.now } }
}

/// A side the test feeds with what it wants heard.
final class FedSource: AudioSource, @unchecked Sendable {
    var onProblem: ((String) -> Void)?
    private var hear: ((AVAudioPCMBuffer) -> Void)?
    func start(format: AVAudioFormat, onBuffer: @escaping (AVAudioPCMBuffer) -> Void) async throws {
        let converter = BufferConverter(to: format)
        hear = { converter.convert($0).map(onBuffer) }
    }
    func stop() async { hear = nil }

    func feed(_ samples: ArraySlice<Float>, rate: Double, as format: AVAudioFormat, heard: Double?) {
        // Every second or third sample again, for a device at a higher rate.
        let times = Int(format.sampleRate / rate), frames = samples.count * times
        guard let buffer = HeardBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        for channel in 0..<Int(format.channelCount) {
            for i in 0..<frames { buffer.floatChannelData![channel][i] = samples[samples.startIndex + i / times] }
        }
        buffer.heard = heard
        hear?(buffer)
    }

    /// `words`, spoken into a file and read from it.
    static func say(_ words: String, rate: Double) throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appending(path: "relay-line-\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", url.path, words]
        try say.run()
        say.waitUntilExit()
        let file = try AVAudioFile(forReading: url)
        let whole = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: whole)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let spoken = try XCTUnwrap(BufferConverter(to: format).convert(whole))
        return Array(UnsafeBufferPointer(start: spoken.floatChannelData![0], count: Int(spoken.frameLength)))
    }
}
