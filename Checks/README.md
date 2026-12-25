# The checks

`./check.sh` tells whether Soapcap Relay does what its spec asks, a line for
each requirement: PASS, FAIL or SKIP, with the first reason. It exits 0 only
when nothing fails.

```sh
./check.sh                    # everything but the notes and the pictures
./check.sh C5 D1              # only these
./check.sh --details C5       # every failure in full
RELAY_NOTES_MODEL=… ./check.sh --notes          # E3: 24 real notes from Claude; spends usage
RELAY_NOTES_MODEL=… ./check.sh --notes 04 soap  # only this session and format
./check.sh --pictures DIR     # G1: every screen and state, as PNG files
```

It needs what building the app needs, and [uv](https://docs.astral.sh/uv/).
The checks that use the real de-identification model read Soapcap's copy, or
the one `SOAPCAP_DEIDENTIFY_MODEL` names, and say SKIP when there is none.
`--notes` stops unless `RELAY_NOTES_MODEL` names the model to write with.

**The checks are fixed.** `check.sh`, `Checks/` and `Tests/RelayTests/` are as
they are at the tag `checks-v9`, and a run says so, and fails, when they
aren't. When one looks wrong, write down why and leave it. The tests call the
app by the names they were given (`Removal`, `DeidentifiedTranscript`,
`HandoffText`, `SessionModel.handoffText`, `Launcher`, `AppDelegate.session`,
`TestSession` and so on), so those stay; what is behind them is free.
Buttons are found by the names they had in the design's mockup, which isn't in
this repository. The question on quitting is an `NSAlert` run with
`runModal()`, which the checks answer without showing it. The made-up sessions
are files of their own in a trial build, and “Names to catch” has that in its
file's name.

Nothing here touches the real clipboard, settings, microphone, network or
Soapcap's folder, and no window is shown: screens are drawn and read in a
window that never comes up. For H1 and H2 the app itself is run, in the
test's own process, with its real menus and window; whatever would show a
window is counted instead, and the clipboard and settings are stand-ins.
`notarize.sh` is run with everything it calls stood in for and no network.

## What each one checks

| ID | Checks |
|---|---|
| A1 | The built app's name, ID, program and signature; Soapcap's ID nowhere; its folder; who it is without an Info.plist |
| A2 | Launching, uninstalling and removing the model beside a made-up Soapcap leave that alone; no path of Soapcap's in the source; `removeRetired` gone; the real folder is the same after the run |
| A3 | No text on any screen, in the source, help, credits or permission questions says plain "Soapcap", but for `allowed-soapcap.txt` |
| B1 | No word of the note engine in the source, build, help or credits |
| B2 | A clean copy builds with `./build.sh`; one program in the app, signed, with its icon and Metal library |
| B3 | Every test of Soapcap's passes and says what it said, or is in `REMOVED_TESTS.md` with its reason; in recording, transcribing and de-identifying none may be gone |
| C1 | By the compiler's list of public symbols, a hand-off text comes only from de-identifying; no other way out in the source; Report a Problem copies and opens nothing of a session, before de-identifying, after it or while recording |
| C2 | A session is de-identified whatever the settings say; no switch for it |
| C3 | A model that is missing, damaged or failing: the transcript stays, it says why, the fix works, and nothing gets out |
| C4 | Setup asks for the model; Start warns without it; a permission answered after Start leaves the recording on the screen and running |
| C5 | Finding and removing words, from a table of cases and over the hour-long session; whole words are found from one letter on, and words that only contain what is typed are offered from three; removed words are gone from the screen, the copy and the file; words joined to the one asked for ("Smith-Jones"), a phrase's names, and the same letters written another way ("Mc Donald") are offered, the last also with names thrown together at random; a phrase in small letters offers its own words where nothing else is found; the bar shows four offers and how many more |
| C6 | Labels are roles from a list, whatever is stored; nowhere to type one |
| C7 | Role words stay, other occupations go, also with the real model |
| C8 | A long transcript without names found says so |
| C9 | From a table of cases: the rest of a joined name goes with the part that was found, each part and the plural go wherever they stand, and small letters, dashes, longer words and places stay. A name joined to another detail goes with all of it. Findings thrown at random over made-up text, apart and overlapping: nothing that was found is left in. On “Names to catch” with the real model, no Smith, Jones or Brien is left |
| C10 | With the real model: twelve signs it doesn't know, one at a time in a short text and six of them all through a session, change nothing else in what comes out and are still there; names with accents are still found |
| D1 | The text shown, copied and saved is the same for each of the four choices; it can't be selected on the screen |
| D2 | The text equals the saved examples; the length is the session's; No prompt is the transcript and nothing else, and is remembered |
| D3 | A silent side, either one, is warned of and told to the AI; with No prompt it is only warned of |
| D4 | On a test clipboard: marked private, and for this Mac only, with a prompt or without |
| D5 | Cleared on request, on New session, on Quit and when a word is removed or put back, unless something else was copied since; Clear clipboard stays whichever format is chosen; the app is given the session it clears for |
| D6 | With stand-ins: the app if installed, else the website, nothing added to the address; Copy only opens nothing |
| D7 | Asked once for each service, remembered; the reminder stays |
| D8 | The file is the text; a failed save says so; no second way to save |
| D9 | Discard, New session and Quit ask, until the text as it stands was handed off or saved. Quit also while recording, paused or transcribing; Cancel leaves everything as it was |
| E1 | DAP and BIRP are Soapcap's but for two rules: a token is never reprinted, not even after a title, and medication is written about only as it was said. Any other difference fails. SOAP is one prompt with four sections |
| E2 | The SOAP prompt is the one saved with the tests, word for word |
| E3 | Real notes: sections in order, session line, no tokens, the risk, the plan's last sentence. Only with `--notes` |
| F1 | Network code only in the download; known addresses only; a whole session asks nothing of the network |
| F2 | File and log code only in the download and `save(to:)`; a whole session leaves nothing on disk or in settings |
| F3 | Soapcap's claims are gone, the new ones are in the help, and a statement about a provider has its year |
| G1 | The three steps' names. The rest is looked at in the pictures |
| G2 | Every control in every state has a name |
| G3 | The hour-long session opens, scrolls and is searched without a stall; its text is ready within a second |
| G4 | No leftovers of Soapcap or British spellings; README and help mention Relay and are no longer than Soapcap's |
| G5 | `VERSION` is X.Y.Z, whichever it is, and the built app says the same; below 1.0 the app and the README call it a beta |
| H1 | In the running app: the Window menu has “Soapcap Relay” with Command-0, no menu has a new window, Command-W is there; closed on four screens, the window comes back by the menu, the Dock icon and the clock's menu, with the same session, screen and clipboard; Quit asks with it closed. A recording goes on without it |
| H2 | A plain build, and one with `RELAY_TEST_SESSIONS=0`, holds no made-up session; a trial build holds all nine, and “Names to catch” has what it is for. In the running app the Test menu lists them by name and length, only from the Ready screen, and one chosen is de-identified by the real model; without them there is no such menu. `notarize.sh` refuses a trial build and sends a plain one. Nothing opens a file of the user's own |

## What no check covers

- **A click on a word.** It can't be made off screen. The tests drive
  `Removal`, and the source is only searched for a view that calls it with
  Shift. The same goes for highlighting and scrolling to a place found.
- **The window for real** (H1): the red button itself, the clock in the menu
  bar, and Command-0 before the Window menu was ever opened.
- **C9** beyond its table: which names the model finds is the model's.
- **C10**, a finding that can't be placed counting as a failure: the tests have
  no way to give the detector a finding of their own.
- **Quitting for real.** The tests are the ones asking the app's delegate, and
  answering its alert. How the alert looks, and which button Return presses,
  they don't see.
- **G1**, whether the screens look like the design's mockup.
- **D6** with the real ChatGPT and Claude, and **E3** in ChatGPT.
- **F3 and G4**, whether the texts read well and are true beyond those words.
- **B3**, whether a reason in `REMOVED_TESTS.md` is a good one.
- A real call, macOS's permission questions, and Relay beside Soapcap.
