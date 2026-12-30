# Changelog

## 0.2

- Start the next session as soon as you stop one: names are taken out of the last transcript in the background, and it waits for you under **Recent**
- **Recent** keeps your transcripts for 7 days, encrypted on this Mac and left out of Time Machine, once their names are removed (best effort). It shows which you still have to hand off and when each will be deleted. Past 15, the oldest ones you've handed off make room. If you like, a setting deletes each one a day after its hand-off
- If you've been away and transcripts you hadn't handed off were deleted, **Recent** says how many, until you dismiss it
- Add tags to tell transcripts apart. Relay completes them from the tags still in use, and they never go into what you copy or save. Don't use a client's name
- The copy button names the session it copies by the time it began
- Only one copy of Relay can be open at a time. If you open a second, it says so
- Relay now comes as a disk image. To update, quit Relay, open the image, drag Soapcap Relay into Applications and choose **Replace**. If you open it without installing it, it tells you
- Starting a session now says **Wait to begin…** until both sides are ready, then **You can begin**. The menu bar shows it too. Nothing said before that is kept, and you can cancel (0.2.1)
- Lines stay in order when the call's audio comes up late or one side drops out (0.2.1)
- When you say the client's own words back, your line is no longer taken for an echo and left out (0.2.1)
- Stopping always comes to an end, even if macOS's speech recognition gets stuck with one side. What was transcribed by then is kept, and the transcript says that some may be missing (0.2.1)
- **Report a Problem** includes how long the last start took (0.2.1)
- A city, state or country found once is now taken out everywhere it's said in the transcript, as names already were. Best effort: a place it never recognizes still stays (0.2.2)
- Initials written with periods, such as "J.D.", are now taken out too. Best effort: some are still missed, such as initials without periods or ones that are also a common abbreviation, like "P.T." (0.2.2)

## 0.1 (2026-12-22 – 2026-12-24)

- A first release, and a beta, for testing: Soapcap Relay transcribes a telehealth session and de-identifies the transcript, both on your Mac. You then take it to your own AI service, where the note is written
- Hears both sides of the call, yours through the microphone and the other from what the Mac plays. No audio is saved
- Takes out names, phone numbers, dates and similar details as the session stops, and lets you remove anything it missed
- Gives you the transcript to copy or save, with a ready-made SOAP, DAP or BIRP request or on its own
- Best effort only: it can mishear words and miss details, so read each transcript, treat it as patient information, and use only an AI account covered by a business associate agreement (BAA). It is not a medical device
- English only, and needs macOS 26 or newer on a Mac with Apple silicon
