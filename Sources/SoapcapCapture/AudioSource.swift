import AVFoundation

/// Somewhere audio comes from. Buffers arrive already converted to `format`,
/// on whatever thread the source uses, each a `HeardBuffer` where macOS says
/// when it was heard.
protocol AudioSource: AnyObject {
    /// Called with a short message if the source stops working mid-session,
    /// and again if it comes back.
    var onProblem: ((String) -> Void)? { get set }
    func start(format: AVAudioFormat, onBuffer: @escaping (AVAudioPCMBuffer) -> Void) async throws
    func stop() async
}

/// Converts buffers to one target format, rebuilding its converter when the
/// incoming format changes (a different microphone, a new stream).
final class BufferConverter {
    private let target: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to target: AVAudioFormat) { self.target = target }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: target) }
        guard let converter else { return nil }
        // Channels with no names, as a microphone array's are, map to none
        // and come out silent. The first ones are taken instead.
        if converter.channelMap.contains(-1) {
            let last = Int(buffer.format.channelCount) - 1
            converter.channelMap = (0..<Int(target.channelCount)).map { NSNumber(value: min($0, last)) }
        }
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * target.sampleRate / buffer.format.sampleRate).rounded(.up))
        guard capacity > 0, let out = HeardBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        out.heard = (buffer as? HeardBuffer)?.heard
        var error: NSError?
        var consumed = false
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }
}
