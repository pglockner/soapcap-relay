import SoapcapCore
import XCTest

final class InstallationTests: XCTestCase {
    private func isNotInstalled(_ path: String, readOnly: Bool = false) -> Bool {
        Installation.isNotInstalled(path, home: "/Users/ann", isReadOnlyVolume: { _ in readOnly })
    }

    func testOpenedWhereItWasDownloaded() {
        XCTAssertTrue(isNotInstalled("/Volumes/Soapcap Relay/Soapcap Relay.app", readOnly: true))
        XCTAssertTrue(isNotInstalled("/private/var/folders/ab/cd/T/AppTranslocation/1F2E/d/Soapcap Relay.app"))
        XCTAssertTrue(isNotInstalled("/Users/ann/Downloads/Soapcap Relay.app"))
        XCTAssertTrue(isNotInstalled("/Users/ann/Desktop/Soapcap Relay.app"))
        XCTAssertTrue(isNotInstalled("/Users/ann/Downloads/Soapcap Relay 2/Soapcap Relay.app"))
        // Someone whose own folder is called "build": not a build from source.
        XCTAssertTrue(Installation.isNotInstalled("/Users/build/Downloads/Soapcap Relay.app", home: "/Users/build"))
    }

    func testInstalledOrBuiltThere() {
        XCTAssertFalse(isNotInstalled("/Applications/Soapcap Relay.app"))
        XCTAssertFalse(isNotInstalled("/Users/ann/Applications/Soapcap Relay.app"))
        // A drive that can be written to is not a disk image.
        XCTAssertFalse(isNotInstalled("/Volumes/Work/Apps/Soapcap Relay.app"))
        // A build from source stays in its own folder, wherever the source is.
        XCTAssertFalse(isNotInstalled("/Users/ann/projects/soapcap-relay/build/Soapcap Relay.app"))
        XCTAssertFalse(isNotInstalled("/Users/ann/Desktop/soapcap-relay/build/release/Soapcap Relay.app"))
        XCTAssertFalse(isNotInstalled("/Users/ann/Downloads/soapcap-relay/.build/debug"))
    }
}
