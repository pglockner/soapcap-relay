# Soapcap Relay Help

## What it does

Soapcap Relay transcribes a telehealth session on this Mac and takes names and other identifying details out of the transcript. Then you hand it off: it gives you a ready-made request with the transcript, to paste into your own AI service, where the note is written.

## Getting started

The first time, a setup screen asks for two permissions: **Microphone**, for your side, and **System Audio Recording**, for what the Mac plays, which is the other side of the call. It hears sound only, never the screen. It also asks you to download the de-identification model, about 130 MB. Make a short trial recording before your first real session, since macOS may first have to download its speech model.

**Check**, in the bar, shows that screen again. It turns into an orange warning sign when something needs attention.

## A session

- Use headphones if you can, and turn on Do Not Disturb.
- **Start session** begins transcribing. No audio is recorded: what is heard becomes text.
- **Pause** stops listening, and **Resume** carries on. Muting yourself in the call doesn't mute your microphone in Relay, so choose **Pause** before saying anything that shouldn't be in the transcript. The session's time shows in the menu bar while it runs.
- **Stop** ends the session. It can't be taken up again. Its transcript is kept once names are removed, and **New session** starts the next one meanwhile.

Closing the window doesn't quit the app, and a recording goes on. **Window › Soapcap Relay** (Cmd-0) brings it back, and so do the Dock icon and, while recording, **Show Soapcap Relay** under the time in the menu bar. Quit with Cmd-Q.

## The transcript

De-identifying runs by itself when the session stops. It replaces names, phone numbers, dates and similar details with tokens such as `[FIRST_NAME_1]`. It is best effort and can miss things, so read the result.

If it missed something, click the word. Shift-click another word in the same turn to take in everything between them, or shift-click a picked word to drop it. Or type the word in the search field (Cmd-F). A bar says how often it is found, and offers other ways it may be written ("Mc Donald" for "McDonald"). **Remove** takes out every place it was found and leaves a numbered token. **Undo** brings the latest back. A name that was misheard can't be found by searching, so read the transcript through.

If the model is missing, damaged or fails, the transcript stays on screen and the banner says how to fix it. It can't be handed off until it has been de-identified, and quitting loses it.

## Handing off

Choose **Hand off**, then SOAP, DAP or BIRP, or **No prompt** for the transcript alone. The screen shows the exact text that will go.

- **Copy and open ChatGPT** or **Claude** copies the text and opens the app, or the website. Paste with Cmd-V. Start a new chat for every note, so that nothing from another client's session gets into it. **Copy only** just copies.
- **Save as text…** writes the same text to a file you choose.
- **Clear clipboard** takes the copied text off the clipboard. Removing or undoing a word in that transcript, deleting it and quitting do that too, if it is still there.

The first time you use a service, it asks whether your account there is covered by a BAA. Starting a new session keeps the last one's transcript. Deleting one asks first.

If one side of the call was silent, the screen says so, and the text asks the AI to leave that side's sections for you (not with **No prompt**).

## Settings

- **Speaker labels**: who your microphone is and who the call is.
- **Language**: which English to transcribe in. Relay transcribes in English only, because de-identifying has only been tested in English.
- **Echo cancellation**: keeps the call, played by the Mac's own speakers, out of your side.
- **De-identification**: download, test or remove the model.

## Privacy

- Audio is never saved. Once a session's names are removed (best effort), Relay keeps its transcript on this Mac, encrypted, for up to 7 days. One due while Relay is closed is deleted when you next open it. One whose names couldn't be removed is never written to disk, and is gone when you quit.
- Over 15, saving a new transcript deletes the oldest ones you've handed off. One you haven't handed off is never deleted to make room.
- Kept transcripts are left out of Time Machine, and their key works on this Mac only.
- Nothing from a session leaves this Mac until you hand it off. The app downloads the de-identification model, from huggingface.co, and macOS fetches Apple's speech model if it lacks it.
- De-identifying is best effort, so treat what you hand off as patient information.
- Hand it only to an account covered by a business associate agreement (BAA) with you. A BAA covers an account and named features, not a brand. ChatGPT Free, Go, Plus, Pro and Business accounts have none, and neither do Claude Free, Pro, Max, Ultra and Team accounts (checked December 2026). Some others can, once you accept the agreement for that account: Claude Enterprise, for example, or ChatGPT for Clinicians, a separate free workspace for verified US clinicians. Check with the provider whether you qualify.
- The copied text is marked private for clipboard managers and isn't shared with your other devices.
- This is not legal advice.

## When something goes wrong

- Choose **Check**. Each line that isn't green says what to do.
- If you allow the microphone after refusing it, quit and reopen the app.
- If words are missing from your side, try turning off **Echo cancellation**.
- **Help › Report a Problem** shows where to write. Leave out anything from a session.

## Updating and uninstalling

To update, quit, drag the new app into Applications and choose **Replace**. **Uninstall Soapcap Relay…**, at the bottom of Settings, removes the model, your recent transcripts, the app's settings and permissions, and moves it to the Trash. Files you saved stay.
