# Soapcap Relay

A Mac app that transcribes a telehealth session and de-identifies the
transcript, both on the Mac. Then you hand it off: it gives you a ready-made
SOAP, DAP or BIRP request with the transcript, or the transcript alone, to
paste into your own AI service. The note is written there, not in the app.
Based on Soapcap.

**Beta.** For testing.

**Not a medical device.** De-identifying is best effort, so treat what you
hand off as patient information, and use only an account covered by a
business associate agreement. Read every note before it goes in a record.
This is not legal advice. The software is provided as is, with no warranty
(see [LICENSE](LICENSE)).

## Requirements

- macOS 26 or newer on Apple silicon.
- A telehealth call that plays through the Mac.
- Sessions in English. De-identifying has only been tested in English, so the
  app transcribes nothing else.
- The de-identification model, about 130 MB, which the app downloads.

## Install

Download [Soapcap-Relay.dmg](https://github.com/pglockner/soapcap-relay/releases/latest/download/Soapcap-Relay.dmg),
open it, drag **Soapcap Relay** into Applications and open it from there. It asks
for the microphone, for system audio (to hear the other side of a call) and to
download the model. Make a short trial recording before your first real session, since
macOS may first have to download its speech model.

To update, quit, drag the new app into Applications and choose **Replace**.
**Uninstall Soapcap Relay…**, at the bottom of Settings, removes it.

## Build

```sh
./build.sh && open "build/Soapcap Relay.app"
```

It needs full Xcode and its Metal Toolchain
(`xcodebuild -downloadComponent MetalToolchain`). `build.sh` signs ad hoc
unless `RELAY_SIGN_IDENTITY` names a code-signing identity. With an ad hoc
signature, macOS forgets the app's permissions on each rebuild.
`RELAY_TEST_SESSIONS=1 ./build.sh` makes a trial build with a **Test** menu of
made-up sessions. `notarize.sh` refuses such a build.

The download is a disk image of the notarized app, which is in the zip that
`notarize.sh` leaves. With [uv](https://docs.astral.sh/uv/) installed,
`uv run make-dmg.py APP Assets/dmg-background.tiff OUTPUT.dmg` makes it,
unsigned.

## Using it

The app's Help explains a session, removing words and handing off. It is in
[`help.md`](Sources/SoapcapUI/Resources/Help/help.md).

Closing the window ends nothing: the app keeps running, and **Window › Soapcap
Relay** brings it back.

To report a problem, choose **Help › Report a Problem**, and leave out anything
from a session.

## Privacy

- Audio is never written to disk. Relay keeps recent transcripts on this Mac,
  encrypted, with names removed (best effort) and any tags you added. Each is
  deleted after 7 days. If you have it open then, it goes when you leave it; if
  Relay is closed then, when you next open Relay. Ones you've handed off can go
  sooner.
- The kept transcripts are left out of Time Machine. Their key is in the login
  keychain, which is backed up, but the key works on this Mac only.
- **Save as text…** also writes a file you choose, which Relay never deletes.
- Nothing from a session leaves the Mac until you hand it off. The app
  downloads the de-identification model, from huggingface.co, checked against
  pinned checksums, and macOS fetches Apple's speech model if it lacks it.
- A name the model missed is in the encrypted file until you remove it. The list
  that **Undo** works from is never on disk, and goes when you leave the
  transcript.

## Development

```sh
swift test
./check.sh
```

`swift test` runs the unit tests, and `check.sh` the checks described in
[`Checks/README.md`](Checks/README.md). `swift run DeidentifyProbe FILE`
de-identifies a file, and `swift run CaptureProbe 15` prints what it hears.
Tests that need a model, audio hardware or Apple's speech recognition skip
where those are missing. Run `swift test` without `SOAPCAP_DEIDENTIFY_MODEL`
set: two tests fail with it. The code's module names are still `Soapcap…`.

`Assets/relay.icns` and `icon.png` are rendered from `Assets/icon.svg`
(`icon-small.svg` at 16 and 32 pixels) with headless Chromium, and packed with
`iconutil -c icns`.
