import Foundation
import SoapcapCapture
import SoapcapCore

/// What the session needs from audio capture; `CaptureSession` in the app,
/// a scripted stand-in in tests and previews.
protocol Capturing: AnyObject {
    var live: AsyncStream<LiveLine> { get }
    /// Brings both sides up. Nothing is taken in until `begin()`.
    func start(micLabel: String, systemLabel: String, locale: Locale, echoCancellation: Bool) async throws
    /// What a start is waiting for, as that changes.
    var waits: AsyncStream<CaptureWait> { get }
    func begin()
    func pause()
    func resume()
    func stop() async -> [Segment]
    /// Once stopped, the speakers of whom not all could be transcribed.
    var unfinished: [String] { get }
}

/// A stand-in has nothing to wait for, and nothing it hears before its time.
extension Capturing {
    var waits: AsyncStream<CaptureWait> { AsyncStream { $0.finish() } }
    func begin() {}
    var unfinished: [String] { [] }
}

extension CaptureSession: Capturing {}
