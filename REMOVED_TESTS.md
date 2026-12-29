# Soapcap's tests that no longer apply

Tests that came with the code and are gone or changed, and why. No test in
`SoapcapCaptureTests`, `SoapcapDeidentifyTests` or `SoapcapPIITests` is gone.

## Gone with the note engine

Relay has no note model: the note is written in the clinician's own AI service.

- `EngineBackendTests`: the engine that ran note models is gone
- `ModelCatalogTests`: there is no note model to choose
- `NoteDrafterTests`: the app no longer drafts notes
- `DraftCleanerTests`: there is no draft to clean
- `NoteFaultsTests`: there is no draft to check
- `ContextSizeTests`: there is no model context to size
- `ObjectiveTests`: the separate Objective pass is gone; one prompt asks for all four sections
- `PromptsTests`: the prompts are now part of the hand-off text, compared with saved examples in `RelayTests`
- `SampleSessionTests`: the sample session only tried a note model
- `SampleNoteTests`: it drafted a note with a real model
- `SessionLineTests`: the session type is fixed; the line is tested in `RelayTests`
- `FetcherTests`: the resumable downloader only fetched note models
- `FetcherNetworkTests`: the resumable downloader only fetched note models
- `MemoryStatusTests`: memory was only watched for note models
- `DraftRunTests`: there is no draft to run or stop
- `ModelDownloadTests`: there is no note model to download
- `ModelTestTests`: there is no note model to try
- `ScreenNotesTests`: with no note screen, only the transcript has notices
- `SessionModelTests.testADraftsStepsAreWordedForTheScreen`: there are no drafting steps or memory charts
- `SessionModelTests.testADraftThatFailsDoesNotCostTheTranscript`: there is no draft to fail; returning from the checks is tested with the steps
- `SessionModelTests.testStoppingADraftFreesTheModelAndGoesBackToTheTranscript`: there is no draft to stop
- `SessionModelTests.testTheTranscriptNotesOnlyAMacWithTooLittleMemoryForTheModel`: there is no note model to need memory
- `SessionModelTests.testDraftAsksForTheChosenFormatWithTheRecordedMinutes`: there is no drafting; the minutes are in the hand-off text
- `SessionModelTests.testDraftingShowsProgressThenTheNotesWarnings`: there is no drafting
- `SessionModelTests.testAFailedDraftShowsWhy`: there is no drafting
- `SessionModelTests.testTheModelIsKeptBetweenDraftsAndReleasedWithTheSession`: there is no note model to keep loaded
- `SessionModelTests.testNoteSettingsHaveSoapcapsDefaults`: the note model and session type settings are gone
- `SessionModelTests.testAFailureAtStopWarnsOnTheNoteDraftedAfterwards`: there is no note to de-identify or warn about
- `SessionModelTests.testWhenOnlyTheNoteFailsItIsTriedAgainOnItsOwnFromTheNote`: there is no note to de-identify
- `SessionModelTests.testWithTheNoteNotDeidentifiedEachScreenSaysOnlyItsOwn`: there is no note screen
- `SessionModelTests.testDeidentifyingAfterTheNoteIsDraftedGoesOverTheNoteToo`: there is no note to go over
- `SessionModelTests.testAModelRemovedWhileDeidentifyingLeavesTheNoteWarned`: there is no note to warn about
- `UninstallerTests.testAfterAnUpgradeARetiredModelAndRetiredSettingsGoAndTheRestStays`: Relay is new and retires nothing from an earlier version

## Gone: every transcript is de-identified

De-identify by default, the De-identify button and Save transcript are gone.

- `SessionModelTests.testDeidentifyIsOfferedOnceTheModelIsInstalled`: there is no De-identify button to offer
- `SessionModelTests.testWithoutDeidentifyNothingIsRedacted`: there is no way round de-identifying
- `SessionModelTests.testByDefaultTheTranscriptIsDeidentifiedAsTheSessionStops`: testDeidentifyRunsOnTheTranscriptAndThenTheNote now covers this
- `SessionModelTests.testAModelThatWasNeverInstalledOrIsNotWantedSaysNothing`: every transcript is de-identified, so a missing model is always said
- `SessionModelTests.testWithTheSettingOffADamagedModelSaysWhyDeidentifyIsNotOffered`: there is no setting
- `SessionModelTests.testAFirstDownloadThatFailsTakesDownTheBannerItsSessionRaised`: the banner now stays until de-identified; testADownloadThatFailsSaysWhyAndCanBeTriedAgain covers the failed download
- `SessionModelTests.testABannerTheUserCausedStaysWhenTheModelReadsAsNeverSetUp`: the banner always stays until de-identified
- `SessionModelTests.testTurningTheSettingOffTakesDownTheBannerItRaised`: there is no setting
- `SessionModelTests.testAfterAFailureAtStopTurningTheSettingOffOffersDeidentify`: there is no setting
- `SessionModelTests.testTurningTheSettingOnShowsTheBannerAndRunsNothing`: there is no setting
- `SessionModelTests.testAnotherSettingChangingLeavesTheSessionAsItIs`: there is no setting
- `SessionModelTests.testABannerTheSettingDidNotRaiseStays`: there is no setting
- `SessionModelTests.testAChangeWhileDeidentifyingIsTakenOnAfterIt`: there is no setting
- `SessionModelTests.testALongTranscriptWithNoNameFoundSaysSoAndSoDoesItsFile`: there is no transcript file; testALongTranscriptWithNoNameFoundSaysSo covers the notice
- `TranscriptFileTests`: Save as text writes the hand-off text instead of a transcript file

## Gone with the old way of finding echoes

- `TranscriptTests.testWordsAreLowercasedASCIIAndDistinct`: a line's words are no longer compared as a set; each is compared with what was said at the same moment

## Changed

These still test what they did, without the note (no drafting stand-in, no
note half, no note model in settings, checks, reports or folders) and without
a choice about de-identifying.

- `BetaAndHelpTests.testAProblemReportNamesTheVersionAndKeepsItsTextIntact`: the report names no note model
- `DeidentifyTestTests.testAProblemLeavesDeidentifyAvailableAndNoTestRunsWhileRecording`: no drafting stand-in
- `SessionModelTests.testAnInProgressLineIsReplacedUntilItIsFinal`: no drafting stand-in; the live lines are `Recording`'s
- `SessionModelTests.testTheLiveStripKeepsOnlyTheLastLines`: no drafting stand-in; the live lines are `Recording`'s
- `SessionModelTests.testWhatHasNotBeenKeptIsKnownSoThatItCanBeGuarded`: only the transcript can be lost; leaving a session keeps it, so what counts is what quitting would lose
- `SessionModelTests.testACaptureThatCannotStartShowsWhy`: no drafting stand-in
- `SessionModelTests.testCheckPermissionsShowsTheGatheredChecks`: no drafting stand-in
- `SessionModelTests.testALaunchWithoutPermissionsStartsOnTheSetupScreen`: the other failed check is not a note model
- `SessionModelTests.testWhatNeedsAttentionFollowsTheLastCheck`: no drafting stand-in
- `SessionModelTests.testTheFormatIsRememberedForTheNextLaunch`: no drafting stand-in
- `UninstallerTests.testItRemovesWhatTheAppPutThereAndNothingElse`: the only model is the de-identification one
- `UninstallerTests.testRemovingTheCacheTakesAllOfItAndNothingElse`: the only model is the de-identification one
- `SessionModelTests.testStopRendersBothSidesInOrder`: the transcript is de-identified as the session stops; the transcript screen comes up while names are still being removed, so it waits for them; the capture is paused at the click on Stop
- `SessionModelTests.testTheStepsFollowASessionAndTheTranscriptCanBeGoneBackTo`: there is no note step, and Hand off opens once de-identified
- `SessionModelTests.testDeidentifyRunsOnTheTranscriptAndThenTheNote`: it runs by itself, and there is no note; what was heard is the kept session's
- `SessionModelTests.testAFailedDeidentifyKeepsTheTextAndWarnsThatItIsNotChecked`: a banner with a Try again button replaces the warning
- `SessionModelTests.testWithoutTheModelNothingIsDeidentifiedByDefault`: a missing model is now always said
- `SessionModelTests.testRemoveDeletesTheModelForgetsItAndLetsTheLoadedOneGo`: the banner replaces the warning, and there is no setting
- `SessionModelTests.testAModelThatWasInstalledAndHasGoneSaysSoAsTheSessionStops`: the banner's button downloads it, and de-identifying follows by itself
- `SessionModelTests.testAModelWithSomeFilesMissingWarnsAsTheSessionStops`: the banner's wording and its button
- `SessionModelTests.testAModelThatFailsItsCheckIsNotOfferedAgain`: the banner offers the download instead
- `SessionModelTests.testAModelStillDownloadingSaysSoAndIsOfferedOnceDone`: the waiting transcript is de-identified by itself
- `SessionModelTests.testAShortTranscriptWithNoNameFoundDoesNot`: the summary is no longer part of the notice
- `SessionModelTests.testATranscriptNotDeidentifiedNeverSaysNoNamesWereFound`: there is no setting to turn on
- `SessionModelTests.testANewSessionForgetsThatTheLastTranscriptCouldBeSaved`: what is saved is now the hand-off text
- `SessionModelTests.testTheDeidentifyCheckFollowsTheModelFiles`: the model is part of setup, not optional
- `SessionModelTests.testChosenLabelsAndLanguageReachCaptureTheTranscriptAndTheNote`: labels are chosen roles, and there is no note
- `TranscriptTests.testDropsMicSideEchoOfSystemSideUtterance`: an echo is known by when each word was heard, so the lines have their words' times, and the echo comes with the words and not after them
- `TranscriptTests.testKeepsOverlappingTimeButDifferentContent`: the lines have their words' times, by which an echo is told; without them nothing would be one
- `TranscriptTests.testKeepsSameContentFarApartInTime`: the lines have their words' times, by which an echo is told; without them nothing would be one
- `TranscriptTests.testKeepsLongerMicSegmentAShortReplyRepeats`: the lines have their words' times, by which an echo is told; without them nothing would be one
- `TranscriptTests.testNeverDropsBackchannelBelowMinWords`: the lines have their words' times, by which an echo is told; and the same word twice is still one
