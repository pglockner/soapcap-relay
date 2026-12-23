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
- The de-identification model, about 130 MB, which the app downloads.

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

## Using it

The app's Help explains a session, removing words and handing off. It is in
[`help.md`](Sources/SoapcapUI/Resources/Help/help.md).

Closing the window ends nothing: the app keeps running, and **Window › Soapcap
Relay** brings it back.

## Privacy

- Audio is never written to disk. Session text is written only when you
  choose **Save as text…**.
- Nothing from a session leaves the Mac until you hand it off. The only
  download is the de-identification model, from huggingface.co, checked
  against pinned checksums.
- Words you remove are kept in memory only as long as **Undo** can bring
  them back.

## Development

```sh
swift test
./check.sh
```

`swift test` runs the unit tests, and `check.sh` the checks described in
[`Checks/README.md`](Checks/README.md). `swift run DeidentifyProbe FILE`
de-identifies a file, and `swift run CaptureProbe 15` prints what it hears.
The code's module names are still `Soapcap…`.

`Assets/relay.icns` and `icon.png` are rendered from `Assets/icon.svg`
(`icon-small.svg` at 16 and 32 pixels) with headless Chromium, and packed with
`iconutil -c icns`.
