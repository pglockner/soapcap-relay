import AppKit
import Combine
import SoapcapDeidentify

/// The sessions that have stopped, newest first: removing their names in the
/// background, keeping them on the disk, and deleting them when their time is
/// up. One of them can be open.
///
/// The folder, the key store and the clock are given to it. Given no folder it
/// keeps everything in memory.
@MainActor final class RecentSessions: ObservableObject {
    /// Something about keeping transcripts that the person should know.
    struct Notice: Equatable {
        enum Kind: Equatable { case unreadable, refused, keyGone, notWritten, damaged, newer }
        let kind: Kind
        let text: String
        /// The button that does something about it, if one can; see `fix`.
        let fix: String?
    }

    /// Every transcript goes this long after its session stopped.
    nonisolated static let longest: TimeInterval = 7 * 86_400
    /// With the setting on, one goes this long after its hand-off.
    nonisolated static let afterHandOff: TimeInterval = 86_400
    /// Over this many, saving a new one takes the oldest handed off.
    nonisolated static let limit = 15
    nonisolated static let tagLength = 24
    /// How many tags are offered to complete what is typed.
    nonisolated static let mostMatches = 4

    @Published private(set) var sessions: [KeptSession] = []
    @Published private(set) var notices: [Notice] = []
    @Published private(set) var openID: UUID?
    /// How many went at seven days without ever being handed off, until that
    /// has been read or another one is kept. It outlasts quitting: Relay may
    /// be opened again before anyone looks at the list.
    @Published private(set) var missed: Int { didSet { if missed != oldValue { settings.missed = missed } } }

    /// Told of a session whose names have just come out.
    var namesAreOut: (UUID) -> Void = { _ in }
    /// Told of a session that has just been deleted, by hand or by a limit.
    var wasDeleted: (UUID) -> Void = { _ in }

    private let files: SealedFiles?
    private let queue: DeidentifyQueue
    private let settings: SessionSettings
    private let now: () -> Date
    private var loading: Task<Void, Never>?
    private var wakes: AnyCancellable?
    private var hasEnded = false
    /// Whether the folder has been looked into since it last couldn't be.
    private var hasLooked = false
    /// Those whose file isn't as they are now, and why the last try failed.
    private var unwritten: [UUID] { sessions.filter { $0.transcript != nil && !$0.isStored }.map(\.id) }
    private var writeError = ""
    /// Files that should be gone and wouldn't go.
    private var undeleted: Set<UUID> = []
    /// Files that can't be opened, with the key at hand.
    private var damaged: Set<UUID> = [], newer: Set<UUID> = []

    init(files: SealedFiles?, deidentifying: Deidentifying, settings: SessionSettings, now: @escaping () -> Date, lookEvery: TimeInterval) {
        self.files = files
        self.settings = settings
        self.now = now
        missed = settings.missed
        queue = DeidentifyQueue(deidentifying)
        queue.words = { [weak self] in self?[$0]?.heard }
        queue.done = { [weak self] in self?.finish($0, $1) }
        queue.changed = { [weak self] in self?.objectWillChange.send() }
        Timer.scheduledTimer(withTimeInterval: lookEvery, repeats: true) { [weak self] timer in
            guard self != nil else { return timer.invalidate() }
            Task { @MainActor in self?.sweep() }
        }
        // The timer stands still while the Mac sleeps.
        wakes = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.sweep() }
        }
        if files != nil { Task { await load() } }
    }

    subscript(id: UUID) -> KeptSession? { sessions.first { $0.id == id } }

    /// The one that is open.
    var open: KeptSession? { openID.flatMap { self[$0] } }

    // MARK: what the screens ask

    func state(of session: KeptSession) -> KeptSession.State {
        if session.transcript != nil { return session.details.handedOff.map { .handedOff($0) } ?? .toHandOff }
        return queue.waiting.contains(session.id) && queue.availability == .ready ? .removingNames : .namesLeft
    }

    /// Whether de-identifying can be done, as of the last look.
    var availability: ModelAvailability { queue.availability }

    /// Why a session's names are still in it, and the button that puts it
    /// right if one can. Nil when they are out or being removed.
    func blocked(_ session: KeptSession) -> (why: String, fix: String?)? {
        guard state(of: session) == .namesLeft else { return nil }
        let (why, fix) = switch availability {
        case .ready: (session.problem ?? "", Optional("Try again"))
        case .unready(let why, let fix): (why, fix)
        }
        return ("Not de-identified, so it can't be handed off. \(why)", fix)
    }

    /// When a session goes, if it isn't open then.
    func goes(_ session: KeptSession) -> Date {
        let last = session.details.stopped + Self.longest
        guard settings.deletesHandedOff, let handedOff = session.details.handedOff else { return last }
        return min(last, handedOff + Self.afterHandOff)
    }

    /// Those that turning the setting on would delete there and then.
    var dueUnderSetting: [KeptSession] {
        sessions.filter { $0.id != openID && ($0.details.handedOff.map { $0 + Self.afterHandOff <= now() } ?? false) }
    }

    /// Those that saving another transcript would delete, the oldest first.
    var nextToGo: [KeptSession] { excess(with: 1) }

    /// Those that quitting now would lose.
    var unsaved: [KeptSession] { sessions.filter { !$0.isStored } }

    /// Whether there is word that saving doesn't work just now. Without any,
    /// one that isn't stored is still being saved.
    var cannotSave: Bool { notices.contains { [.unreadable, .refused, .keyGone, .notWritten].contains($0.kind) } }

    /// Whether quitting now would lose only what was last changed in it: its
    /// older file is there to be seen. If that can't be told, it doesn't count.
    func isKeptAsBefore(_ session: KeptSession) -> Bool {
        !session.isStored && files?.isThere(session.id) == true
    }

    // MARK: sessions come and go

    /// Takes in a session that has stopped. One with its names in it is
    /// de-identified as soon as it can be.
    func add(_ session: KeptSession) {
        insert(session)
        if session.transcript == nil { queue.add(session.id) } else { write(session.id) }
    }

    private func insert(_ session: KeptSession) {
        let place = sessions.firstIndex { $0.details.stopped <= session.details.stopped } ?? sessions.endIndex
        sessions.insert(session, at: place)
    }

    /// Looks at the model again, and goes on with what waits for it.
    func lookAtModel() { queue.look() }

    /// Has another go at the names of a session.
    func tryAgain(_ id: UUID) {
        guard let session = self[id], session.transcript == nil else { return }
        change(id) { $0.problem = nil }
        queue.add(id)
    }

    private func finish(_ id: UUID, _ result: Result<DeidentifiedTranscript, any Error>) {
        switch result {
        case .success(let transcript):
            change(id) { $0.transcript = transcript; $0.heard = ""; $0.problem = nil }
            write(id)
            namesAreOut(id)
        case .failure(let error):
            change(id) { $0.problem = "The de-identification model couldn't be run. \(error.localizedDescription)" }
        }
    }

    func open(_ id: UUID) { if self[id] != nil { openID = id } }

    /// Leaves the open one. If its time was up meanwhile, it goes now.
    func close() {
        guard openID != nil else { return }
        openID = nil
        sweep()
    }

    /// It has been read how many were missed.
    func dismissMissed() { missed = 0 }

    func delete(_ id: UUID) {
        guard self[id] != nil else { return }
        queue.drop(id)
        if openID == id { openID = nil }
        sessions.removeAll { $0.id == id }
        deleteFile(id)
        wasDeleted(id)
        tell()
    }

    /// Ends everything, for good: nothing is written or asked for from here
    /// on, whatever was still being done.
    func end() {
        hasEnded = true
        files?.end()
        queue.dropAll()
        openID = nil
        sessions = []; notices = []
    }

    // MARK: changes to one of them

    private func change(_ id: UUID, _ work: (inout KeptSession) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        work(&sessions[i])
    }

    /// Something more was taken out of it, or put back: what was handed off
    /// is another text now, and so is what is on the disk.
    func change(_ id: UUID, to transcript: DeidentifiedTranscript, takingOut: Bool) {
        change(id) { $0.transcript = transcript; $0.details.handedOff = nil }
        rewrite(id, takingOut: takingOut)
    }

    func wasHandedOff(_ id: UUID) {
        let date = now()
        change(id) { $0.details.handedOff = date }
        rewrite(id)
    }

    /// Adds a tag as it was typed or completed. One that is in use already, in
    /// whatever capitals, is used as it is written there.
    func addTag(_ typed: String, to id: UUID) {
        let short = String(Self.tidy(typed).prefix(Self.tagLength)).trimmingCharacters(in: .whitespaces)
        guard !short.isEmpty, let session = self[id], !session.details.tags.contains(where: { Self.same($0, short) }) else { return }
        let tag = tagsInUse.first { Self.same($0, short) } ?? short
        change(id) { $0.details.tags.append(tag) }
        rewrite(id)
    }

    /// Takes a tag off. Like a word that was removed, it mustn't stay in a
    /// file that can't be written again.
    func removeTag(_ tag: String, from id: UUID) {
        guard self[id]?.details.tags.contains(where: { Self.same($0, tag) }) == true else { return }
        change(id) { $0.details.tags.removeAll { Self.same($0, tag) } }
        rewrite(id, takingOut: true)
    }

    /// What the letters typed so far may be going to be: the tags of
    /// transcripts still kept that start with them, then those in which a
    /// later word does, the most used first. Its own are left out. Worked out
    /// each time, so that a tag is forgotten with the last transcript that has it.
    func tagMatches(_ typed: String, for id: UUID) -> [String] {
        let typed = Self.tidy(typed), own = self[id]?.details.tags ?? []
        guard !typed.isEmpty else { return [] }
        var found: [(tag: String, atStart: Bool, uses: Int)] = []
        for tag in tagsInUse where !own.contains(where: { Self.same($0, tag) }) {
            if let i = found.firstIndex(where: { Self.same($0.tag, tag) }) {
                found[i].uses += 1
            } else if let place = Self.wordStarts(tag).first(where: { Self.starts(tag[$0...], with: typed) }) {
                found.append((tag, place == tag.startIndex, 1))
            }
        }
        return found.sorted {
            if $0.atStart != $1.atStart { return $0.atStart }
            return $0.uses != $1.uses ? $0.uses > $1.uses : $0.tag.localizedStandardCompare($1.tag) == .orderedAscending
        }.prefix(Self.mostMatches).map(\.tag)
    }

    /// Where each word begins, also one after a hyphen.
    private static func wordStarts(_ tag: String) -> [String.Index] {
        tag.indices.filter { $0 == tag.startIndex || (tag[$0].isLetter || tag[$0].isNumber) && " -/".contains(tag[tag.index(before: $0)]) }
    }

    private static func starts(_ text: Substring, with typed: String) -> Bool {
        text.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// Without spaces around it, and one between words.
    private static func tidy(_ typed: String) -> String { typed.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    private var tagsInUse: [String] { sessions.flatMap(\.details.tags) }

    private static func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: .caseInsensitive) == .orderedSame }

    // MARK: limits

    /// Deletes what is due, and tries again what couldn't be written or
    /// deleted. Nothing happens to the open one until it is left.
    func sweep() {
        guard !hasEnded else { return }
        for session in sessions where session.id != openID {
            if goes(session) <= now() {
                delete(session.id)
                // One whose file wouldn't go counts when that does, at a later launch.
                if session.details.handedOff == nil, !undeleted.contains(session.id) { missed += 1 }
            } else if session.isStored, files?.isThere(session.id) == false {
                // Its file was deleted from outside.
                delete(session.id)
            }
        }
        if let files {
            undeleted.forEach(deleteFile)
            damaged = damaged.filter { files.isThere($0) != false }
            if let all = files.all {
                newer = Set(all.filter(files.isNewer))
                // One that can't be opened doesn't say when its session stopped.
                let known = Set(sessions.map(\.id)).union(newer)
                for id in all where !known.contains(id) {
                    if let written = files.lastWritten(id), written + Self.longest <= now() { deleteFile(id) }
                }
                if !hasLooked || goneKeyIsMissedByNone { Task { await read() } }
            } else {
                hasLooked = false
            }
            if files.lock == .open { unwritten.forEach(write) }
        }
        tell()
    }

    /// The oldest that were handed off, as many as there would be too many
    /// with so many more. One whose names are still in it doesn't count.
    private func excess(with more: Int) -> [KeptSession] {
        let over = sessions.count { $0.transcript != nil } + more - Self.limit
        return Array(sessions.reversed().filter { $0.details.handedOff != nil && $0.id != openID }.prefix(max(over, 0)))
    }

    // MARK: the disk

    /// The files that can't be opened without the key that is gone. A newer
    /// Relay's aren't this one's to remove. Nil when nobody can tell.
    private var needingOldKey: [UUID]? { files?.all?.filter { files?.isNewer($0) == false } }

    /// The key is gone and so are the files that needed it: a new one will do.
    private var goneKeyIsMissedByNone: Bool { files?.lock == .keyGone && needingOldKey == [] }

    /// Opens what was kept. Done once, as Relay opens.
    func load() async {
        if loading == nil { loading = Task { await read() } }
        await loading?.value
    }

    private func read(again: Bool = false) async {
        guard !hasEnded, let files else { return }
        await files.unlock(toWrite: !unwritten.isEmpty, again: again)
        guard !hasEnded else { return }
        let all = files.all
        hasLooked = all != nil
        if files.lock == .open, let all {
            damaged = []; newer = []
            // One that was to be deleted, and wouldn't go, doesn't come back.
            for id in all where self[id] == nil && !undeleted.contains(id) {
                do {
                    let kept = try files.open(id, as: KeptSession.Details.self)
                    insert(KeptSession(id: id, details: kept.details, transcript: kept.transcript, onDisk: .asItStands))
                } catch SealedFiles.Problem.newer {
                    newer.insert(id)
                } catch {
                    damaged.insert(id)
                }
            }
        }
        sweep()
    }

    /// Writes a session down after a change. Until that is done the disk has
    /// it as it was before.
    private func rewrite(_ id: UUID, takingOut: Bool = false) {
        change(id) { $0.onDisk.fallBehind(takingOut: takingOut) }
        write(id)
    }

    /// Writes a session down as it stands, once its names are out. If its
    /// file can't be written, an older one that still has a word or a tag
    /// removed since mustn't stay in its place. Any other is still good.
    private func write(_ id: UUID) {
        guard !hasEnded, let files, let session = self[id], let transcript = session.transcript else { return }
        guard files.lock == .open else {
            // Refused once, macOS isn't asked again until the person wants it to be.
            if files.lock == .closed || goneKeyIsMissedByNone { Task { await read() } }
            return tell()
        }
        do {
            try files.save(transcript, session.details, as: id)
            change(id) { $0.onDisk = .asItStands }
            if session.onDisk == .nothingYet {
                missed = 0
                excess(with: 0).forEach { delete($0.id) }
            }
        } catch {
            writeError = Self.reason(error)
            if session.onDisk == .tooMuch, (try? files.delete(id)) != nil { change(id) { $0.onDisk = .deleted } }
        }
        tell()
    }

    private func deleteFile(_ id: UUID) {
        guard !hasEnded, let files else { return }
        do {
            try files.delete(id)
            undeleted.remove(id); damaged.remove(id); newer.remove(id)
        } catch {
            undeleted.insert(id)
            writeError = Self.reason(error)
        }
    }

    /// Why something couldn't be saved or deleted, if there is a plain reason.
    /// macOS's own sentence names the file, which says nothing to anyone.
    static func reason(_ error: any Error) -> String {
        switch error {
        case SealedFiles.Problem.notLeftOutOfBackups: " The folder can't be kept out of backups."
        case CocoaError.fileWriteNoPermission: " Relay doesn't have permission to change the folder they are in."
        case CocoaError.fileWriteOutOfSpace: " The disk is full."
        case CocoaError.fileWriteVolumeReadOnly: " The disk can only be read."
        default: ""
        }
    }

    /// Does what a notice's button says.
    func fix(_ kind: Notice.Kind) async {
        guard !hasEnded, let files else { return }
        switch kind {
        case .refused:
            await read(again: true)
        case .unreadable:
            await read()
        case .keyGone:
            // The key may have come back.
            await files.unlock(toWrite: false, again: true)
            guard !hasEnded else { return }
            if files.lock == .keyGone { needingOldKey?.forEach(deleteFile) }
            await read()
        case .damaged:
            damaged.forEach(deleteFile)
        case .notWritten:
            sweep()
        case .newer:
            break
        }
        tell()
    }

    private func tell() {
        guard !hasEnded, let files else { return }
        func count(_ n: Int, _ one: String, _ more: String) -> String { n == 1 ? "1 transcript \(one)" : "\(n) transcripts \(more)" }
        var all: [Notice] = []
        let needingOldKey = needingOldKey
        // Once it can be read again, that isn't known to be all until it was.
        let isUnreadable = needingOldKey == nil || !hasLooked && notices.contains { $0.kind == .unreadable }
        if isUnreadable {
            all.append(Notice(kind: .unreadable, text: "Relay can't look into the folder your transcripts are kept in just now, and keeps trying. Any not saved are lost when you quit.", fix: "Try again"))
        }
        // While a key is being asked for or made for what isn't saved, what
        // was said of that stands: it goes when the save has succeeded.
        let isWaiting = !unwritten.isEmpty && (files.lock == .closed || goneKeyIsMissedByNone)
        switch files.lock {
        case .refused(let why):
            all.append(Notice(kind: .refused, text: "Relay can't get the key to your transcripts from the keychain, so it can't open earlier ones, and new ones are lost when you quit. \(why)", fix: "Try again"))
        // Once the old files are gone, one that says saving fails is enough.
        case .keyGone where needingOldKey == nil || needingOldKey == [] && isWaiting && !notices.contains { $0.kind == .notWritten }:
            all += notices.filter { $0.kind == .keyGone }       // as it was when it could be told
        case .keyGone where needingOldKey == []:
            break
        case .keyGone:
            all.append(Notice(kind: .keyGone, text: "\(count(needingOldKey?.count ?? 0, "from earlier can't be opened: its key is", "from earlier can't be opened: their key is")) no longer on this Mac. Until you remove them, new ones are lost when you quit.", fix: "Remove them"))
        case .open, .closed:
            break
        }
        let wasNotWritten = isWaiting && notices.contains { $0.kind == .notWritten }
        if !isUnreadable, !undeleted.isEmpty || files.lock == .open && !unwritten.isEmpty || wasNotWritten {
            all.append(Notice(kind: .notWritten, text: "Relay can't save or delete transcripts on this Mac just now, and keeps trying. Any not saved are lost when you quit.\(writeError)", fix: "Try again"))
        }
        if !damaged.isEmpty {
            all.append(Notice(kind: .damaged, text: "\(count(damaged.count, "is damaged and", "are damaged and")) can't be opened.", fix: "Remove"))
        }
        if !newer.isEmpty {
            all.append(Notice(kind: .newer, text: "\(count(newer.count, "was", "were")) made by a newer Soapcap Relay, which can open \(newer.count == 1 ? "it" : "them").", fix: nil))
        }
        if all != notices { notices = all }
    }
}
