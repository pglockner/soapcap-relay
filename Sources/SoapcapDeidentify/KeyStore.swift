import CryptoKit

/// Where the key to the kept transcripts is. The app gives the login
/// keychain (`LoginKeychain`), and tests a stand-in.
public protocol KeyStore: Sendable {
    /// The key, or nil when there is none. Throws a `KeyStoreError` when it
    /// is there and can't be had.
    func key() throws -> SymmetricKey?
    /// Makes a key and keeps it, in place of one that no longer works.
    func makeKey() throws -> SymmetricKey
    /// Deletes the key. Nothing sealed with it can be opened again.
    func deleteKey() throws
}

public enum KeyStoreError: Error, Equatable {
    /// The keychain is locked, or the app isn't let in. The key may be fine.
    case refused(String)
    /// A key is there that doesn't work on this Mac.
    case useless
}
