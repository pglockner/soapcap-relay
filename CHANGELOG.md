# Changelog

## 0.2

- Start the next session as soon as you stop one: names are taken out of the last transcript in the background, and it waits for you under **Recent**
- **Recent** keeps your transcripts for 7 days, encrypted on this Mac and left out of Time Machine, once their names are removed (best effort). It shows which you still have to hand off and when each will be deleted. Past 15, the oldest ones you've handed off make room. If you like, a setting deletes each one a day after its hand-off
- If you've been away and transcripts you hadn't handed off were deleted, **Recent** says how many, until you dismiss it
- Add tags to tell transcripts apart. Relay completes them from the tags still in use, and they never go into what you copy or save. Don't use a client's name
- The copy button names the session it copies by the time it began
- Only one copy of Relay can be open at a time. If you open a second, it says so
- Relay now comes as a disk image. To update, quit Relay, open the image, drag Soapcap Relay into Applications and choose **Replace**. If you open it without installing it, it tells you

## 0.1 (2026-12-22 – 2026-12-24)

- A first release, and a beta, for testing: Soapcap Relay transcribes a telehealth session and de-identifies the transcript, both on your Mac. You then take it to your own AI service, where the note is written
- Hears both sides of the call, yours through the microphone and the other from what the Mac plays. No audio is saved
- Takes out names, phone numbers, dates and similar details as the session stops, and lets you remove anything it missed
- Gives you the transcript to copy or save, with a ready-made SOAP, DAP or BIRP request or on its own
- Best effort only: it can mishear words and miss details, so read each transcript, treat it as patient information, and use only an AI account covered by a business associate agreement (BAA). It is not a medical device
- English only, and needs macOS 26 or newer on a Mac with Apple silicon
