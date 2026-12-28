import CryptoKit
import Foundation
import Security
import SoapcapDeidentify

/// The key to the kept transcripts, in the login keychain.
///
/// That keychain is in this Mac's backups, and without an entitlement no
/// item can be kept out of them. So what is stored there works on this Mac
/// alone: a key only its Secure Enclave can use, and the other half of an
/// agreement, from which the two make the key each time it is needed.
///
/// Only `App.swift` makes one of these. Tests have a stand-in, since this
/// one reaches the keychain of whoever is at the Mac.
struct LoginKeychain: KeyStore {
    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "com.jukenzie.soapcap-relay", kSecAttrAccount: "recent transcripts",
    ]

    func key() throws -> SymmetricKey? {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(Self.item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found)
        switch status {
        case errSecSuccess: return try Halves(stored: found as? Data ?? Data()).key()
        case errSecItemNotFound: return nil
        default: throw Self.refused(status)
        }
    }

    func makeKey() throws -> SymmetricKey {
        guard SecureEnclave.isAvailable else { throw KeyStoreError.refused("This Mac has no Secure Enclave.") }
        let halves: Halves
        do { halves = try Halves() } catch { throw KeyStoreError.refused(error.localizedDescription) }
        let new = Self.item.merging([kSecValueData: halves.stored, kSecAttrLabel: "Soapcap Relay transcripts"]) { $1 }
        var status = SecItemAdd(new as CFDictionary, nil)
        if status == errSecDuplicateItem {
            // Another copy of Relay was quicker, or what is there doesn't work.
            do { if let theirs = try key() { return theirs } } catch KeyStoreError.useless {}
            try deleteKey()
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Self.refused(status) }
        return try halves.key()
    }

    func deleteKey() throws {
        let status = SecItemDelete(Self.item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.refused(status) }
    }

    private static func refused(_ status: OSStatus) -> KeyStoreError {
        .refused(SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status).")
    }

    /// The Secure Enclave's key, as the blob only it can read, and the public
    /// half of another key, whose private half was never kept.
    private struct Halves {
        private static let length = 65       // of a P-256 public key, uncompressed
        private let enclave: SecureEnclave.P256.KeyAgreement.PrivateKey
        private let other: P256.KeyAgreement.PublicKey

        init() throws {
            enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey()
            other = P256.KeyAgreement.PrivateKey().publicKey
        }

        init(stored: Data) throws {
            do {
                other = try P256.KeyAgreement.PublicKey(x963Representation: Data(stored.prefix(Self.length)))
                enclave = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: Data(stored.dropFirst(Self.length)))
            } catch { throw KeyStoreError.useless }
        }

        var stored: Data { other.x963Representation + enclave.dataRepresentation }

        func key() throws -> SymmetricKey {
            do {
                return try enclave.sharedSecretFromKeyAgreement(with: other)
                    .hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(), sharedInfo: Data("Soapcap Relay transcripts".utf8), outputByteCount: 32)
            } catch { throw KeyStoreError.useless }
        }
    }
}
