import CryptoKit
import Foundation
import os

/// The transcripts that are kept: a file each, sealed with a key from
/// `keys`, in one folder that is left out of backups.
///
/// Sealing and opening are here, beside de-identifying, so that what is
/// opened counts as de-identified: only a `DeidentifiedTranscript` can be
/// sealed, and only what was sealed can be opened.
///
/// A file is a line that says what it is, with the format's number, and then
/// AES-GCM over the rest. It is bound to that line and to its own name, so
/// one session's file can't pass for another's.
@MainActor public final class SealedFiles {
    /// Whether the files can be read and written.
    public enum Lock: Equatable, Sendable {
        /// Nothing has needed the key yet.
        case closed
        case open
        /// The key can't be had just now, and why. It may be fine.
        case refused(String)
        /// There are files, and the key to them is gone or doesn't work.
        case keyGone
    }

    /// What a file held. Only this module makes one.
    public struct Opened<Details> {
        public let id: UUID
        public let details: Details
        public let transcript: DeidentifiedTranscript
    }

    /// Why a file can't be used.
    public enum Problem: Error, Equatable {
        /// Its key isn't at hand; see `lock`.
        case locked
        case damaged
        /// A newer Relay made it, and may still want it.
        case newer
        /// The folder can't be kept out of backups, so nothing goes in it.
        case notLeftOutOfBackups
    }

    public private(set) var lock = Lock.closed
    private let folder: URL
    private let keys: any KeyStore
    private var key: SymmetricKey?
    /// The question to the key store in hand, for whoever else asks meanwhile.
    private var asking: Task<Void, Never>?
    /// Read where the key store is asked, away from the main thread.
    private let hasEnded = OSAllocatedUnfairLock(initialState: false)

    private static let title = "Soapcap Relay transcript ", format = 1
    private static let ending = "sealed"

    public init(folder: URL, keys: any KeyStore) {
        self.folder = folder
        self.keys = keys
    }

    // MARK: the key

    /// Gets the key, away from the main thread: macOS may stop to ask the
    /// person. Refused once, it isn't asked again but by the person's wish:
    /// `again`. Whoever comes while it is being asked takes the same answer.
    /// With no files there is nothing to open, so the key store is
    /// only asked when something is to be written. A new key is made only
    /// where the folder was looked into and has no files that would need the
    /// old one: while it can't be, nothing changes. A newer Relay's file
    /// doesn't count, since no key here would open it.
    public func unlock(toWrite: Bool, again: Bool = false) async {
        var hasWaited = false
        while let asking { await asking.value; hasWaited = true }
        guard key == nil, !hasEnded.withLock({ $0 }) else { return }
        if case .refused = lock, hasWaited || !again { return }
        guard let hasFiles = all?.contains(where: { !isNewer($0) }) else { return }
        guard hasFiles || toWrite else { return lock = .closed }
        let work = Task {
            (key, lock) = await Self.ask(keys, hasFiles: hasFiles, hasEnded: hasEnded)
            asking = nil
        }
        asking = work
        await work.value
    }

    /// Before Uninstall deletes the key: none is made from here on, whatever
    /// is still being asked.
    public func end() { hasEnded.withLock { $0 = true } }

    private nonisolated static func ask(_ keys: any KeyStore, hasFiles: Bool, hasEnded: OSAllocatedUnfairLock<Bool>) async -> (SymmetricKey?, Lock) {
        await Task.detached {
            do {
                let there: SymmetricKey?
                do { there = try keys.key() } catch KeyStoreError.useless { there = nil }
                if let there { return (there, .open) }
                if hasFiles { return (nil, .keyGone) }
                guard !hasEnded.withLock({ $0 }) else { return (nil, .closed) }
                let new = try keys.makeKey()
                // Ended meanwhile: whoever deleted the key came too early for this one.
                guard !hasEnded.withLock({ $0 }) else { try keys.deleteKey(); return (nil, .closed) }
                return (new, .open)
            } catch KeyStoreError.refused(let why) {
                return (nil, .refused(why))
            } catch {
                return (nil, .refused(error.localizedDescription))
            }
        }.value
    }

    // MARK: the files

    /// Every file there is, whether it can be opened or not. Nil when the
    /// folder can't be looked into, which doesn't mean that it is empty.
    public var all: [UUID]? {
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile { files = [] } catch { return nil }
        return files.filter { $0.pathExtension == Self.ending }.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }

    /// Whether there is a file. Nil when that can't be told, since the folder
    /// can't be read just now.
    public func isThere(_ id: UUID) -> Bool? {
        do { _ = try FileManager.default.attributesOfItem(atPath: file(id).path) } catch CocoaError.fileReadNoSuchFile { return false } catch { return nil }
        return true
    }

    /// When a file was last written.
    public func lastWritten(_ id: UUID) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: file(id).path)[.modificationDate] as? Date
    }

    /// Whether a newer Relay made it, which can be told without the key.
    public func isNewer(_ id: UUID) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: file(id)) else { return false }
        defer { try? file.close() }
        guard let start = try? file.read(upToCount: Self.longestLine), let line = Self.firstLine(of: start) else { return false }
        return Self.number(in: line).map { $0 > Self.format } ?? false
    }

    public func open<Details: Decodable>(_ id: UUID, as _: Details.Type) throws -> Opened<Details> {
        guard let key else { throw Problem.locked }
        guard let data = try? Data(contentsOf: file(id)), let line = Self.firstLine(of: data) else { throw Problem.damaged }
        guard line == Self.line else { throw Self.number(in: line).map { $0 > Self.format } == true ? Problem.newer : Problem.damaged }
        do {
            let box = try AES.GCM.SealedBox(combined: data.dropFirst(line.count))
            let contents = try JSONDecoder().decode(Contents<Details>.self, from: AES.GCM.open(box, using: key, authenticating: Self.bound(line, id)))
            return Opened(id: id, details: contents.details, transcript: contents.transcript.made)
        } catch {
            throw Problem.damaged
        }
    }

    /// Seals a transcript, over an earlier one of the same name.
    public func save(_ transcript: DeidentifiedTranscript, _ details: some Encodable, as id: UUID) throws {
        guard let key else { throw Problem.locked }
        try leaveOutOfBackups()
        let contents = try JSONEncoder().encode(Contents(transcript: Words(transcript), details: details))
        guard let sealed = try AES.GCM.seal(contents, using: key, authenticating: Self.bound(Self.line, id)).combined else { throw Problem.damaged }
        try (Self.line + sealed).write(to: file(id), options: .atomic)
    }

    /// Deletes a file. One that is gone already is no failure.
    public func delete(_ id: UUID) throws {
        do { try FileManager.default.removeItem(at: file(id)) } catch CocoaError.fileNoSuchFile {}
    }

    /// Marks the folder each time something is written: whatever made it
    /// anew, or cleared the mark, nothing goes in without it.
    private func leaveOutOfBackups() throws {
        // The files are sealed; nobody else need even see how many there are.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var place = folder, wanted = URLResourceValues()
        wanted.isExcludedFromBackup = true
        try place.setResourceValues(wanted)
        place.removeAllCachedResourceValues()
        guard try place.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true else { throw Problem.notLeftOutOfBackups }
    }

    // MARK: the format

    private func file(_ id: UUID) -> URL { folder.appending(path: "\(id.uuidString).\(Self.ending)") }

    private static var line: Data { Data("\(title)\(format)\n".utf8) }

    /// What a file's seal vouches for besides its contents.
    private static func bound(_ line: Data, _ id: UUID) -> Data { line + Data(id.uuidString.utf8) }

    private static let longestLine = 64

    /// The line a file begins with, and its end.
    private static func firstLine(of data: Data) -> Data? {
        data.prefix(longestLine).firstIndex(of: UInt8(ascii: "\n")).map { Data(data[data.startIndex...$0]) }
    }

    /// The number of the format a first line names; nil when it isn't Relay's,
    /// to the letter.
    private static func number(in line: Data) -> Int? {
        guard line.starts(with: Data(title.utf8)) else { return nil }
        let number = Int(String(decoding: line.dropFirst(title.utf8.count).dropLast(), as: UTF8.self))
        return number.flatMap { line == Data("\(title)\($0)\n".utf8) ? $0 : nil }
    }

    fileprivate struct Contents<Details> {
        let transcript: Words
        let details: Details
    }

    /// A transcript as it is written down. `DeidentifiedTranscript` itself
    /// can't be decoded, or anything could be made into one.
    fileprivate struct Words: Codable {
        struct Line: Codable {
            let speaker: SpeakerRole?
            let words: String
        }
        let lines: [Line]
        let summary: String
        let namesFound: Bool

        init(_ transcript: DeidentifiedTranscript) {
            lines = transcript.lines.map { Line(speaker: $0.speaker, words: $0.words) }
            summary = transcript.summary
            namesFound = transcript.namesFound
        }

        var made: DeidentifiedTranscript {
            DeidentifiedTranscript(lines: lines.map { .init(speaker: $0.speaker, words: $0.words) }, summary: summary, namesFound: namesFound)
        }
    }
}

extension SealedFiles.Contents: Encodable where Details: Encodable {}
extension SealedFiles.Contents: Decodable where Details: Decodable {}
