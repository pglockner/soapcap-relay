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

## Changed

These still test what they did, without the note: no drafting stand-in, no
note half, and no note model in settings, checks, reports or folders.

- `BetaAndHelpTests.testAProblemReportNamesTheVersionAndKeepsItsTextIntact`: the report names no note model
- `DeidentifyTestTests.testAProblemLeavesDeidentifyAvailableAndNoTestRunsWhileRecording`: no drafting stand-in
- `SessionModelTests.testDeidentifyIsOfferedOnceTheModelIsInstalled`: no drafting stand-in
- `SessionModelTests.testAnInProgressLineIsReplacedUntilItIsFinal`: no drafting stand-in
- `SessionModelTests.testTheLiveStripKeepsOnlyTheLastLines`: no drafting stand-in
- `SessionModelTests.testTheStepsFollowASessionAndTheTranscriptCanBeGoneBackTo`: there is no note step
- `SessionModelTests.testWhatHasNotBeenKeptIsKnownSoThatItCanBeGuarded`: only the transcript can be lost
- `SessionModelTests.testDeidentifyRunsOnTheTranscriptAndThenTheNote`: only the transcript is de-identified
- `SessionModelTests.testAFailedDeidentifyKeepsTheTextAndWarnsThatItIsNotChecked`: only the transcript is de-identified
- `SessionModelTests.testWithoutDeidentifyNothingIsRedacted`: no note half
- `SessionModelTests.testByDefaultTheTranscriptIsDeidentifiedAsTheSessionStops`: no note half
- `SessionModelTests.testWithoutTheModelNothingIsDeidentifiedByDefault`: no note half
- `SessionModelTests.testAModelThatWasInstalledAndHasGoneSaysSoAsTheSessionStops`: no note half
- `SessionModelTests.testABannerTheSettingDidNotRaiseStays`: no note half
- `SessionModelTests.testAChangeWhileDeidentifyingIsTakenOnAfterIt`: no note half
- `SessionModelTests.testACaptureThatCannotStartShowsWhy`: no drafting stand-in
- `SessionModelTests.testCheckPermissionsShowsTheGatheredChecks`: no drafting stand-in
- `SessionModelTests.testALaunchWithoutPermissionsStartsOnTheSetupScreen`: the other failed check is not a note model
- `SessionModelTests.testWhatNeedsAttentionFollowsTheLastCheck`: no drafting stand-in
- `SessionModelTests.testChosenLabelsAndLanguageReachCaptureTheTranscriptAndTheNote`: no note half
- `SessionModelTests.testTheFormatIsRememberedForTheNextLaunch`: no drafting stand-in
- `UninstallerTests.testItRemovesWhatTheAppPutThereAndNothingElse`: the only model is the de-identification one
- `UninstallerTests.testRemovingTheCacheTakesAllOfItAndNothingElse`: the only model is the de-identification one
