# CLI test case inventory (advisory)

Read-only inventory of the test functions in `Tests/CheapshotCLITests/` at origin/main a63fa96d, reviewed against origin/main e5a2ec19 (no file in `Tests/CheapshotCLITests/` changed between the two, so every line number holds at both). Every test function is listed once, grouped by the CLI feature it covers. No source file changed.

## Summary

- 380 test functions across 25 test files under `Tests/CheapshotCLITests/` (in file-name order the first case is `Tests/CheapshotCLITests/ChapterMidpointsTests.swift:33` and the last is `Tests/CheapshotCLITests/WarmTests.swift:67`; the highest line number is `Tests/CheapshotCLITests/RunnerTests.swift:1128`). The other three `.swift` files in the folder hold helpers only: `Tests/CheapshotCLITests/LegacyCLI.swift:1`, `Tests/CheapshotCLITests/TestWatchdog.swift:13`, `Tests/CheapshotCLITests/VisionWarmUp.swift:1`.
- The card names RunnerTests and OptionsTests. Both span many features, so their cases are split across the groups below rather than kept whole: `Tests/CheapshotCLITests/RunnerTests.swift:19` (69 cases) and `Tests/CheapshotCLITests/OptionsTests.swift:4` (49 cases).
- Largest groups: Redact command runtime 34 (`Tests/CheapshotCLITests/RedactCommandTests.swift:245`), Ledger 32 (`Tests/CheapshotCLITests/LedgerViaTests.swift:73`), Rules 31 (`Tests/CheapshotCLITests/RulesFlagsTests.swift:69`), Mask runtime 27 (`Tests/CheapshotCLITests/MaskTests.swift:115`), Clipboard read 24 (`Tests/CheapshotCLITests/ClipboardModeTests.swift:65`), Redact options 23 (`Tests/CheapshotCLITests/OptionsTests.swift:285`).
- File counts, with the first case in each file: ChapterMidpoints 10 (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift:33`), ClipboardMode 25 (`Tests/CheapshotCLITests/ClipboardModeTests.swift:65`), ClipboardOut 22 (`Tests/CheapshotCLITests/ClipboardOutTests.swift:98`), Clipboard 20 (`Tests/CheapshotCLITests/ClipboardTests.swift:90`), JSONNonFinite 4 (`Tests/CheapshotCLITests/JSONNonFiniteTests.swift:19`), LedgerMigrateResume 3 (`Tests/CheapshotCLITests/LedgerMigrateResumeCLITests.swift:25`), LedgerVia 14 (`Tests/CheapshotCLITests/LedgerViaTests.swift:73`), LineJSONEdge 6 (`Tests/CheapshotCLITests/LineJSONEdgeTests.swift:26`), Mask 27 (`Tests/CheapshotCLITests/MaskTests.swift:115`), OptionsMaskParse 11 (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:20`), Options 49 (`Tests/CheapshotCLITests/OptionsTests.swift:5`), PipelineParity 12 (`Tests/CheapshotCLITests/PipelineParityTests.swift:240`), PrivateFileFlags 3 (`Tests/CheapshotCLITests/PrivateFileFlagsTests.swift:18`), PrivateFileWrite 4 (`Tests/CheapshotCLITests/PrivateFileWriteTests.swift:26`), RedactCommandPDF 6 (`Tests/CheapshotCLITests/RedactCommandPDFTests.swift:131`), RedactCommand 34 (`Tests/CheapshotCLITests/RedactCommandTests.swift:245`), RulesFlags 22 (`Tests/CheapshotCLITests/RulesFlagsTests.swift:69`), Runner 69 (`Tests/CheapshotCLITests/RunnerTests.swift:87`), ScratchPath 4 (`Tests/CheapshotCLITests/ScratchPathTests.swift:20`), StdinDecode 9 (`Tests/CheapshotCLITests/StdinDecodeTests.swift:35`), StripMetadata 9 (`Tests/CheapshotCLITests/StripMetadataTests.swift:146`), TestWatchdog 3 (`Tests/CheapshotCLITests/TestWatchdogTests.swift:6`), UsageReverseDrift 5 (`Tests/CheapshotCLITests/UsageReverseDriftTests.swift:44`), UsageText 4 (`Tests/CheapshotCLITests/UsageTextTests.swift:22`), Warm 5 (`Tests/CheapshotCLITests/WarmTests.swift:25`).

## Cases by feature

### Help, version and usage text

- `testEmptyAndHelpAndVersion` (`Tests/CheapshotCLITests/OptionsTests.swift:5`)
- `testHelpAndVersion` (`Tests/CheapshotCLITests/RunnerTests.swift:1034`)
- `testHelpMentionsClipboardAndExit3` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:369`)
- `testHelpMentionsClipboardOut` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:358`)
- `testHelpSaysThePDFCopyHasNoText` (`Tests/CheapshotCLITests/RedactCommandPDFTests.swift:272`)
- `testHelpListsVia` (`Tests/CheapshotCLITests/LedgerViaTests.swift:285`)
- `testEveryParsedFlagIsInTheUsageText` (`Tests/CheapshotCLITests/UsageReverseDriftTests.swift:44`)
- `testExtractorFindsWiredFlagsOnly` (`Tests/CheapshotCLITests/UsageReverseDriftTests.swift:55`)
- `testRedactCutOffComesAfterTheMainParser` (`Tests/CheapshotCLITests/UsageReverseDriftTests.swift:69`)
- `testInternalFlagsAreStillParsed` (`Tests/CheapshotCLITests/UsageReverseDriftTests.swift:80`)
- `testWholeTokenMatcher` (`Tests/CheapshotCLITests/UsageReverseDriftTests.swift:85`)
- `testUsageNamesEveryFlagAndSubcommand` (`Tests/CheapshotCLITests/UsageTextTests.swift:22`)
- `testEveryListedFlagIsKnownToTheParser` (`Tests/CheapshotCLITests/UsageTextTests.swift:35`)
- `testWholeTokenMatcher` (`Tests/CheapshotCLITests/UsageTextTests.swift:60`)
- `testUsageHasTheExpectedShape` (`Tests/CheapshotCLITests/UsageTextTests.swift:70`)

### Core option parsing: files, flags, unknown options, numeric bounds, `--`

- `testFilesAndFlags` (`Tests/CheapshotCLITests/OptionsTests.swift:12`)
- `testUnknownOptionIsUsageError` (`Tests/CheapshotCLITests/OptionsTests.swift:18`)
- `testNoInputsIsUsageError` (`Tests/CheapshotCLITests/OptionsTests.swift:25`)
- `testMinConfNeedsAValue` (`Tests/CheapshotCLITests/OptionsTests.swift:31`)
- `testNumericBoundsAreValidated` (`Tests/CheapshotCLITests/OptionsTests.swift:103`)
- `testNumericBoundsAreInclusive` (`Tests/CheapshotCLITests/OptionsTests.swift:124`)
- `testSingleDashUnknownOptions` (`Tests/CheapshotCLITests/OptionsTests.swift:134`)
- `testDoubleDashEndsOptions` (`Tests/CheapshotCLITests/OptionsTests.swift:221`)
- `testDoubleDashKeepsHelpAndVersionAsFiles` (`Tests/CheapshotCLITests/OptionsTests.swift:228`)
- `testFilesWithModeFlagsAreUsageError` (`Tests/CheapshotCLITests/OptionsTests.swift:236`)
- `testDoubleDashWithNothingAfterIsNoInputs` (`Tests/CheapshotCLITests/OptionsTests.swift:252`)
- `testFlagsBeforeDoubleDashStillApply` (`Tests/CheapshotCLITests/OptionsTests.swift:258`)
- `testPagesWithAnImageInputIsAUsageError` (`Tests/CheapshotCLITests/RunnerTests.swift:760`)

### Newest and Cleanshot commands

- `testNewestForms` (`Tests/CheapshotCLITests/OptionsTests.swift:42`)
- `testCleanshotForms` (`Tests/CheapshotCLITests/OptionsTests.swift:49`)
- `testNewestOnMissingDirectoryNamesItAndExit1` (`Tests/CheapshotCLITests/RunnerTests.swift:711`)
- `testNewestOnEmptyDirectoryNamesItAndExit1` (`Tests/CheapshotCLITests/RunnerTests.swift:731`)

### Video command: options, frames, chapters and runtime

- `testVideoOptions` (`Tests/CheapshotCLITests/OptionsTests.swift:54`)
- `testFramesAtParsesSecondsAndClockForms` (`Tests/CheapshotCLITests/OptionsTests.swift:164`)
- `testFramesAtNeedsVideoAndRejectsJunk` (`Tests/CheapshotCLITests/OptionsTests.swift:170`)
- `testParseTimestampForms` (`Tests/CheapshotCLITests/OptionsTests.swift:182`)
- `testChaptersYieldsMidpoints` (`Tests/CheapshotCLITests/OptionsTests.swift:193`)
- `testChaptersRejectsFileWithoutChapters` (`Tests/CheapshotCLITests/OptionsTests.swift:206`)
- `testMissingFileIsCannotRead` (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift:33`)
- `testNotJSONIsRefused` (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift:41`)
- `testNoChaptersIsRefused` (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift:50`)
- `testMidpointsFallBackToSixtySecondsPastTheLastStart` (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift:62`)
- `testDurationShorterThanLastChapterIsIgnored` (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift:70`)
- `testDurationEqualToLastStartIsIgnored` (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift:79`)
- `testUnparsableDurationIsIgnored` (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift:85`)
- `testStringStartIsSkipped` (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift:93`)
- `testHourLongDurationSetsTheLastMidpoint` (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift:99`)
- `testFractionalStartAndMinuteDuration` (`Tests/CheapshotCLITests/ChapterMidpointsTests.swift:105`)
- `testJSONVideoMissingFileIsAnErrorEntryAndExit1` (`Tests/CheapshotCLITests/RunnerTests.swift:516`)
- `testJSONVideoUnreadableFileIsAnErrorEntryAndExit1` (`Tests/CheapshotCLITests/RunnerTests.swift:525`)
- `testVideoStatsAndJSONReportFailedFrames` (`Tests/CheapshotCLITests/RunnerTests.swift:840`)
- `testVideoLedgerRowCountsSuccessfulFramesOnly` (`Tests/CheapshotCLITests/RunnerTests.swift:860`)

### Text mode and stdin decoding

- `testTextMode` (`Tests/CheapshotCLITests/OptionsTests.swift:62`)
- `testUTF16FileInTheTextLaneIsDecoded` (`Tests/CheapshotCLITests/RunnerTests.swift:161`)
- `testTextStdinRedactsWithContextCueOnly` (`Tests/CheapshotCLITests/RunnerTests.swift:296`)
- `testTextFileAndJSON` (`Tests/CheapshotCLITests/RunnerTests.swift:303`)
- `testTextRawSkipsRedaction` (`Tests/CheapshotCLITests/RunnerTests.swift:342`)
- `testUTF16LEWithMarkIsDecodedAndRedacted` (`Tests/CheapshotCLITests/StdinDecodeTests.swift:35`)
- `testUTF16BEWithMarkIsDecodedAndRedacted` (`Tests/CheapshotCLITests/StdinDecodeTests.swift:42`)
- `testUTF8StillWorks` (`Tests/CheapshotCLITests/StdinDecodeTests.swift:49`)
- `testEmptyStdinIsEmptyTextNotAnError` (`Tests/CheapshotCLITests/StdinDecodeTests.swift:56`)
- `testUndecodableStdinIsAnError` (`Tests/CheapshotCLITests/StdinDecodeTests.swift:63`)
- `testUndecodableStdinIsAJSONErrorWithJSON` (`Tests/CheapshotCLITests/StdinDecodeTests.swift:70`)
- `testStdinReadErrorIsAnErrorNotACrash` (`Tests/CheapshotCLITests/StdinDecodeTests.swift:80`)
- `testOverridingReadStdinOnACopyOfStandardUsesIt` (`Tests/CheapshotCLITests/StdinDecodeTests.swift:96`)
- `testStandardIOReadsRawBytes` (`Tests/CheapshotCLITests/StdinDecodeTests.swift:104`)

### File-lane text reading

- `testTextFileInTheFileLaneIsRedacted` (`Tests/CheapshotCLITests/RunnerTests.swift:87`)
- `testTextFileInTheFileLaneMatchesTheTextLaneJSON` (`Tests/CheapshotCLITests/RunnerTests.swift:98`)
- `testTextFileInTheFileLaneRawIsVerbatim` (`Tests/CheapshotCLITests/RunnerTests.swift:112`)
- `testNonUTF8TextFileInTheFileLaneIsAnErrorEntry` (`Tests/CheapshotCLITests/RunnerTests.swift:120`)
- `testTextFileOverTheCapIsAnErrorEntry` (`Tests/CheapshotCLITests/RunnerTests.swift:132`)
- `testUTF16TextFileInTheFileLaneIsDecoded` (`Tests/CheapshotCLITests/RunnerTests.swift:148`)
- `testNoTextFilesKeepsTextOutOfTheFileLane` (`Tests/CheapshotCLITests/RunnerTests.swift:174`)
- `testNoTextFilesStillReadsAnImageUnderATextName` (`Tests/CheapshotCLITests/RunnerTests.swift:191`)
- `testEscapedKeyInAnHTMLFileIsMaskedInBothLanes` (`Tests/CheapshotCLITests/RunnerTests.swift:316`)
- `testEscapedKeyBehindALinkIsMaskedInBothLanes` (`Tests/CheapshotCLITests/RunnerTests.swift:329`)

### Image reading, JSON payloads and OCR status

- `testJSONRunTotalsSumEveryResultIncludingTextFiles` (`Tests/CheapshotCLITests/RunnerTests.swift:247`)
- `testBlankImageJSONHasLinesArrayAndTokens` (`Tests/CheapshotCLITests/RunnerTests.swift:406`)
- `testBlankScreenshotSizedImageReportsEmptyAfterRetry` (`Tests/CheapshotCLITests/RunnerTests.swift:434`)
- `testImageEntryCarriesThin` (`Tests/CheapshotCLITests/RunnerTests.swift:454`)
- `testLineJSONRedactsEachLineAndRoundsTheBox` (`Tests/CheapshotCLITests/RunnerTests.swift:465`)
- `testLineJSONMatchesTheDocumentRedactionLineForLine` (`Tests/CheapshotCLITests/RunnerTests.swift:481`)
- `testLineJSONWithholdsLineTextWhenACustomRuleEatsANewline` (`Tests/CheapshotCLITests/RunnerTests.swift:501`)
- `testUnserializableJSONPayloadIsAMessageOnStderrAndExit1` (`Tests/CheapshotCLITests/RunnerTests.swift:684`)
- `testLineJSONJoinPathRedactsAContextSensitiveRuleThatPerLineCannot` (`Tests/CheapshotCLITests/RunnerTests.swift:772`)

### PDF reading

- `testPDFJSONHasSourceShaAndPageLanes` (`Tests/CheapshotCLITests/RunnerTests.swift:537`)
- `testGarbledLayerPDFIsOCRdAndStillRedacted` (`Tests/CheapshotCLITests/RunnerTests.swift:605`)
- `testForceOCRPutsATextLayerPDFOnTheScanLane` (`Tests/CheapshotCLITests/RunnerTests.swift:618`)
- `testPasswordProtectedPDFIsAnErrorEntryAndWritesNoLedgerLine` (`Tests/CheapshotCLITests/RunnerTests.swift:629`)
- `testPDFRunRecordsModePDFAndAMixedRunWritesBothModes` (`Tests/CheapshotCLITests/RunnerTests.swift:659`)

### Ledger: report, split, session, migrate and via

- `testRerunAfterAPartialImportNamesTheSkippedAndDroppedLines` (`Tests/CheapshotCLITests/LedgerMigrateResumeCLITests.swift:25`)
- `testRerunWithEveryRowPresentWritesTheMarker` (`Tests/CheapshotCLITests/LedgerMigrateResumeCLITests.swift:47`)
- `testEveryLineUnparsableSaysNoneParsed` (`Tests/CheapshotCLITests/LedgerMigrateResumeCLITests.swift:63`)
- `testViaParsesEachAllowedValue` (`Tests/CheapshotCLITests/LedgerViaTests.swift:73`)
- `testViaRejectsAnyOtherValue` (`Tests/CheapshotCLITests/LedgerViaTests.swift:79`)
- `testViaNeedsAValue` (`Tests/CheapshotCLITests/LedgerViaTests.swift:89`)
- `testViaIsRefusedWhereNoLedgerLineIsWritten` (`Tests/CheapshotCLITests/LedgerViaTests.swift:99`)
- `testViaUsageErrorExitsTwo` (`Tests/CheapshotCLITests/LedgerViaTests.swift:111`)
- `testViaFlagIsRecordedOnTheLedgerLine` (`Tests/CheapshotCLITests/LedgerViaTests.swift:125`)
- `testRunWithoutViaWritesNoViaKey` (`Tests/CheapshotCLITests/LedgerViaTests.swift:137`)
- `testLedgerJSONSplitsRealSavingsFromAlongsideText` (`Tests/CheapshotCLITests/LedgerViaTests.swift:151`)
- `testLedgerJSONPercentRealLeavesPromptHookLinesOut` (`Tests/CheapshotCLITests/LedgerViaTests.swift:185`)
- `testLedgerJSONPercentRealEdges` (`Tests/CheapshotCLITests/LedgerViaTests.swift:198`)
- `testLedgerTextNamesThePromptHookShareWhenPresent` (`Tests/CheapshotCLITests/LedgerViaTests.swift:212`)
- `testLedgerTextIsUnchangedWithoutPromptHookLines` (`Tests/CheapshotCLITests/LedgerViaTests.swift:232`)
- `testLedgerJSONModeAndSessionRowsCarryRealSavings` (`Tests/CheapshotCLITests/LedgerViaTests.swift:252`)
- `testLedgerForms` (`Tests/CheapshotCLITests/OptionsTests.swift:69`)
- `testLedgerJSONOnEmptyLedger` (`Tests/CheapshotCLITests/RunnerTests.swift:360`)
- `testFailedRunWritesNoLedgerLine` (`Tests/CheapshotCLITests/RunnerTests.swift:368`)
- `testLedgerMigrateReportsCount` (`Tests/CheapshotCLITests/RunnerTests.swift:373`)
- `testLedgerMigrateWithNoTSVSaysSoAndLeavesNoMarker` (`Tests/CheapshotCLITests/RunnerTests.swift:388`)
- `testLedgerByModeJSONSplitsAndReconciles` (`Tests/CheapshotCLITests/RunnerTests.swift:908`)
- `testLedgerByModeTextTable` (`Tests/CheapshotCLITests/RunnerTests.swift:933`)
- `testLedgerBySessionJSON` (`Tests/CheapshotCLITests/RunnerTests.swift:947`)
- `testSessionFlagIsRecordedOnTheLedgerLine` (`Tests/CheapshotCLITests/RunnerTests.swift:979`)
- `testEmptySessionFlagWritesNoKey` (`Tests/CheapshotCLITests/RunnerTests.swift:998`)
- `testLedgerBySessionTextTable` (`Tests/CheapshotCLITests/RunnerTests.swift:1009`)
- `testLedgerDaysWindow` (`Tests/CheapshotCLITests/RunnerTests.swift:1021`)
- `testNotePassthroughWritesAReasonLine` (`Tests/CheapshotCLITests/RunnerTests.swift:1054`)
- `testNotePassthroughRejectsUnknownReasons` (`Tests/CheapshotCLITests/RunnerTests.swift:1065`)
- `testRecordMarksRawRuns` (`Tests/CheapshotCLITests/RunnerTests.swift:1074`)
- `testLedgerJSONCountsRawRunsAndPassthroughs` (`Tests/CheapshotCLITests/RunnerTests.swift:1128`)

### Rules files, presets and rule flags

- `testDefaultRunHasNoMarks` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:69`)
- `testDefaultFilesRunLedgerHasNoRulesOff` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:79`)
- `testOldArrayAndEmptyObjectFilesAreUnmarked` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:87`)
- `testPresetInFileMarksStderrJSONAndLedger` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:99`)
- `testPresetAndTwoToggledOffRulesChangeOutput` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:123`)
- `testPresetFlagWithNoFile` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:154`)
- `testOneRuleOffIsSingular` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:161`)
- `testPresetFlagOverridesFilePreset` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:167`)
- `testAllRulesIgnoresToggles` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:177`)
- `testAllRulesKeepsCustomRules` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:191`)
- `testUnknownPresetFlagExits2` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:199`)
- `testNamedFileProblemsExit2` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:209`)
- `testDefaultFileProblemsWarnAndKeepEveryRule` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:221`)
- `testDefaultFileUnknownNameIgnoresOnlyThatName` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:234`)
- `testListRulesText` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:245`)
- `testListRulesJSON` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:258`)
- `testRoutingOffShowsBankAcctPartial` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:276`)
- `testListRulesDefaultIsAllOnAndAllRulesWins` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:307`)
- `testListRulesBadFileExits2` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:318`)
- `testOptionsParse` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:326`)
- `testMaskAlwaysRunsAllRules` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:351`)
- `testLedgerEntryEncodingUnchangedWithoutRulesOff` (`Tests/CheapshotCLITests/RulesFlagsTests.swift:358`)
- `testRulesFileApplies` (`Tests/CheapshotCLITests/RunnerTests.swift:347`)
- `testBadRulesFileExit2` (`Tests/CheapshotCLITests/RunnerTests.swift:354`)
- `testLedgerAndVersionIgnoreABadRulesFile` (`Tests/CheapshotCLITests/RunnerTests.swift:749`)
- `testRulesFromEnvironmentApply` (`Tests/CheapshotCLITests/RunnerTests.swift:1087`)
- `testDefaultRulesFileNextToTheLedgerApplies` (`Tests/CheapshotCLITests/RunnerTests.swift:1094`)
- `testBrokenDefaultRulesFileFallsBackToBuiltIns` (`Tests/CheapshotCLITests/RunnerTests.swift:1108`)
- `testNamedRulesFileThatIsMissingIsAUsageError` (`Tests/CheapshotCLITests/RunnerTests.swift:1122`)
- `testRulesAndPages` (`Tests/CheapshotCLITests/OptionsTests.swift:149`)
- `testForceOCR` (`Tests/CheapshotCLITests/OptionsTests.swift:159`)

### Mask command runtime

- `testMaskPaintsSecretsAndLeavesNormalTextAlone` (`Tests/CheapshotCLITests/MaskTests.swift:115`)
- `testBoxesLandOnTheUprightTextOnEveryOrientation` (`Tests/CheapshotCLITests/MaskTests.swift:149`)
- `testCleanImageGetsNoBoxesAndIsUnchanged` (`Tests/CheapshotCLITests/MaskTests.swift:179`)
- `testDefaultOutputGoesToScratchNotNextToSource` (`Tests/CheapshotCLITests/MaskTests.swift:189`)
- `testAllowEntryCarriesTheCopysHash` (`Tests/CheapshotCLITests/MaskTests.swift:202`)
- `testNewlineInOutForgesNoAllowLine` (`Tests/CheapshotCLITests/MaskTests.swift:217`)
- `testAllowEntryAcceptsFlagNameAndRefusesForgingCharacters` (`Tests/CheapshotCLITests/MaskTests.swift:233`)
- `testAllowEntryAcceptsBidiMarksAndZeroWidthLikeMaskOut` (`Tests/CheapshotCLITests/MaskTests.swift:260`)
- `testMaskOutWithFlagNameWritesCopyAndAllowLine` (`Tests/CheapshotCLITests/MaskTests.swift:272`)
- `testNeverOverwrites` (`Tests/CheapshotCLITests/MaskTests.swift:283`)
- `testMaskedCopyIsMode0600` (`Tests/CheapshotCLITests/MaskTests.swift:310`)
- `testSweepTakesOnlyOldRegularFilesInTheGivenFolder` (`Tests/CheapshotCLITests/MaskTests.swift:326`)
- `testMaskRunSweepsTheDefaultFolderOnly` (`Tests/CheapshotCLITests/MaskTests.swift:359`)
- `testPlantedSymlinkForTheDefaultFolderIsRefused` (`Tests/CheapshotCLITests/MaskTests.swift:391`)
- `testLooseDefaultFolderIsRefusedWithFix` (`Tests/CheapshotCLITests/MaskTests.swift:414`)
- `testMissingTmpdirIsCreated` (`Tests/CheapshotCLITests/MaskTests.swift:444`)
- `testUsageErrors` (`Tests/CheapshotCLITests/MaskTests.swift:452`)
- `testFlagCatchesARuleThatSpansTwoLines` (`Tests/CheapshotCLITests/MaskTests.swift:466`)
- `testDifferentExtentsForOneLineAreAllPainted` (`Tests/CheapshotCLITests/MaskTests.swift:482`)
- `testPaddingAndClipping` (`Tests/CheapshotCLITests/MaskTests.swift:504`)
- `testBlankScreenshotLikeImageFailsClosed` (`Tests/CheapshotCLITests/MaskTests.swift:547`)
- `testBlankScreenshotLikeImageFailsClosedWithJSON` (`Tests/CheapshotCLITests/MaskTests.swift:565`)
- `testThinReadFailsClosed` (`Tests/CheapshotCLITests/MaskTests.swift:588`)
- `testBlankSmallImageKeepsTheOldPath` (`Tests/CheapshotCLITests/MaskTests.swift:622`)
- `testColdBlankNonScreenshotImageFailsClosed` (`Tests/CheapshotCLITests/MaskTests.swift:648`)
- `testBlankReReadWithTextOutsidePaintFailsClosed` (`Tests/CheapshotCLITests/MaskTests.swift:668`)
- `testFaintTextUnderAHighFloorIsMaskedNotRefused` (`Tests/CheapshotCLITests/MaskTests.swift:724`)

### Mask command options

- `testMaskDefaults` (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:20`)
- `testMaskAcceptsOutAndFlags` (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:30`)
- `testMaskNeedsExactlyOneImage` (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:44`)
- `testMaskOutMustEndInPNG` (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:50`)
- `testMaskValueFlagsNeedValues` (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:57`)
- `testMaskUnknownOption` (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:63`)
- `testMaskMinConfBounds` (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:67`)
- `testMaskOutRejectsControlCharacters` (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:74`)
- `testMaskOutAcceptsNamesRedactAccepts` (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:81`)
- `testMaskOutAcceptsBidiMarksAndZeroWidthOnPurpose` (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:92`)
- `testMaskOutStillRefusesForgingCharacters` (`Tests/CheapshotCLITests/OptionsMaskParseTests.swift:101`)

### Clipboard read mode

- `testImageBytesReadRedactedAndLeaveTheClipboardAlone` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:65`)
- `testSameTextCountsAndLedgerAsAFileRead` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:77`)
- `testCopiedFileReadsLikeTheFileAndNeverPrintsItsPath` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:110`)
- `testCopiedPDFReadsWithoutItsPath` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:123`)
- `testCopiedFileWinsOverTheIconImageFinderAlsoPuts` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:148`)
- `testTwoCopiedFilesExit1AndNeverReadTheIcon` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:159`)
- `testUnresolvableCopiedFileExits1AndNeverReadsTheIcon` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:175`)
- `testTwoCopiedFilesWithOneGoneStillExit1` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:185`)
- `testCopyBetweenTheFileReadsExits1` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:197`)
- `testBlankCopiedPDFExits1` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:211`)
- `testTextOnlyClipboardIsRefusedAndNeverEchoed` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:225`)
- `testWeakenedClipboardReadCarriesTheRulesMark` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:241`)
- `testEmptyClipboardExits1` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:252`)
- `testUnreadableBytesExit1` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:260`)
- `testCopiedFileThatIsGoneExits1WithoutItsPath` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:269`)
- `testCopiedFolderExits1` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:277`)
- `testNoClipboardOnThisPlatformExits1` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:283`)
- `testBlankSmallImageExits1` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:291`)
- `testBlankScreenshotLikeImageExits3AfterARetry` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:303`)
- `testBlankTextModeWritesNothingToStdout` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:314`)
- `testCombinationsAreUsageErrors` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:322`)
- `testParserRefusesRawWithClipboard` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:347`)
- `testParseGivesTheClipboardCommandWithRedactionOn` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:354`)
- `testStatsAndNoLedger` (`Tests/CheapshotCLITests/ClipboardModeTests.swift:362`)

### Clipboard out mode

- `testImageBytesGoBackAsOneMaskedPNG` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:98`)
- `testCopiedImageFileGoesBackAsOneMaskedPNG` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:111`)
- `testCopiedPDFGoesBackAsRedactedTextOnly` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:125`)
- `testWeakenedRunKeepsTheRulesKeyInJSON` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:144`)
- `testClipboardChangedDuringTheReadWritesNothing` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:160`)
- `testClipboardChangedDuringAPDFReadWritesNothing` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:172`)
- `testClipboardChangedDuringACopiedImageFileReadWritesNothing` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:185`)
- `testFakeCopyAfterTheBracketMovesTheCountOnlyAfterTheBracket` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:198`)
- `testBlankReadLeavesTheClipboardIdentical` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:212`)
- `testBlankScreenshotLikeReadExits3AndWritesNothing` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:224`)
- `testTextOnlyClipboardIsNeverReplaced` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:231`)
- `testTwoCopiedFilesAreRefusedAndNothingIsWritten` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:239`)
- `testOneGoneAndOneLiveFileAreRefusedAndNothingIsWritten` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:251`)
- `testOneGoneFileIsReportedAndNothingIsWritten` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:261`)
- `testFailedWriteExits1` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:271`)
- `testJSONThatCannotBeBuiltWritesNothingAndExits1` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:280`)
- `testUnconfirmedMaskExits3` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:305`)
- `testMaskErrorThatIsNotAColdStartExits1` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:316`)
- `testWithoutTheFlagNothingIsWritten` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:330`)
- `testUsageErrors` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:339`)
- `testMinConfCanBeRaised` (`Tests/CheapshotCLITests/ClipboardOutTests.swift:350`)

### Clipboard source abstraction

- `testCLIIODefaultsToNoClipboard` (`Tests/CheapshotCLITests/ClipboardTests.swift:90`)
- `testStandardCLIIOHasThePasteboardOnMacOS` (`Tests/CheapshotCLITests/ClipboardTests.swift:96`)
- `testFakeNeverHandsOutText` (`Tests/CheapshotCLITests/ClipboardTests.swift:101`)
- `testFakeReplaceLeavesOneItem` (`Tests/CheapshotCLITests/ClipboardTests.swift:107`)
- `testTextOnlyPasteboardReadsAsNothing` (`Tests/CheapshotCLITests/ClipboardTests.swift:135`)
- `testEmptyPasteboardReadsAsNothing` (`Tests/CheapshotCLITests/ClipboardTests.swift:144`)
- `testReadsPNGBytes` (`Tests/CheapshotCLITests/ClipboardTests.swift:150`)
- `testPrefersPNGOverTIFF` (`Tests/CheapshotCLITests/ClipboardTests.swift:157`)
- `testReadsJPEGAndHEICByName` (`Tests/CheapshotCLITests/ClipboardTests.swift:166`)
- `testReadsOneFileURL` (`Tests/CheapshotCLITests/ClipboardTests.swift:175`)
- `testTwoFileURLsReadAsNothing` (`Tests/CheapshotCLITests/ClipboardTests.swift:182`)
- `testResolvesFinderFileReferenceURL` (`Tests/CheapshotCLITests/ClipboardTests.swift:191`)
- `testFileURLHidesTheFinderIcon` (`Tests/CheapshotCLITests/ClipboardTests.swift:214`)
- `testUnresolvableFileItemHidesTheIconAndSaysSo` (`Tests/CheapshotCLITests/ClipboardTests.swift:227`)
- `testTwoFileItemsWithOneUnresolvableStillCountTwo` (`Tests/CheapshotCLITests/ClipboardTests.swift:243`)
- `testFakeModelsAnUnresolvableFileItem` (`Tests/CheapshotCLITests/ClipboardTests.swift:255`)
- `testFakeReplaceClearsUnresolvableFileItems` (`Tests/CheapshotCLITests/ClipboardTests.swift:263`)
- `testFakeFileURLHidesItsImage` (`Tests/CheapshotCLITests/ClipboardTests.swift:272`)
- `testWebURLIsNotAFileURL` (`Tests/CheapshotCLITests/ClipboardTests.swift:280`)
- `testReplaceClearsThenWritesOneItem` (`Tests/CheapshotCLITests/ClipboardTests.swift:286`)

### Redact command runtime (images)

- `testTwoFilesIntoOutDirCardDoneWhen` (`Tests/CheapshotCLITests/RedactCommandTests.swift:245`)
- `testBesideWritesNextToEachOriginal` (`Tests/CheapshotCLITests/RedactCommandTests.swift:270`)
- `testUnreadWritesNothingAndExits3` (`Tests/CheapshotCLITests/RedactCommandTests.swift:284`)
- `testMixedBatchStatusesAndExitPrecedence` (`Tests/CheapshotCLITests/RedactCommandTests.swift:300`)
- `testExitCodePrecedenceTable` (`Tests/CheapshotCLITests/RedactCommandTests.swift:340`)
- `testResultJSONZeroesABoxThatClipsToNothing` (`Tests/CheapshotCLITests/RedactCommandTests.swift:350`)
- `testClashPoliciesLeaveTheExistingFileAlone` (`Tests/CheapshotCLITests/RedactCommandTests.swift:370`)
- `testClashAtPublishTimeTakesTheNextCandidate` (`Tests/CheapshotCLITests/RedactCommandTests.swift:400`)
- `testOutputEqualToAnInputIsRefused` (`Tests/CheapshotCLITests/RedactCommandTests.swift:436`)
- `testRepeatedInputIsRedactedOnceAndReportedOnce` (`Tests/CheapshotCLITests/RedactCommandTests.swift:457`)
- `testOutDirListingHoldsOnlyOutputsAfterFailures` (`Tests/CheapshotCLITests/RedactCommandTests.swift:475`)
- `testWeakenedRulesRunIsMarkedInJSONAndLedger` (`Tests/CheapshotCLITests/RedactCommandTests.swift:511`)
- `testJSONShapeAndThatItNeverHoldsTextOrMetadataValues` (`Tests/CheapshotCLITests/RedactCommandTests.swift:528`)
- `testDryRunWritesNothingAndReportsTargets` (`Tests/CheapshotCLITests/RedactCommandTests.swift:567`)
- `testOneLedgerLineModeRedactAndNoLedgerIsHonoured` (`Tests/CheapshotCLITests/RedactCommandTests.swift:593`)
- `testNoWhereFromAttributeOnTheOutput` (`Tests/CheapshotCLITests/RedactCommandTests.swift:623`)
- `testWebPInputWritesPNGAndSaysSo` (`Tests/CheapshotCLITests/RedactCommandTests.swift:649`)
- `testRedactNeverWritesAnAllowEntry` (`Tests/CheapshotCLITests/RedactCommandTests.swift:673`)
- `testOutDirIsCreatedAndASymlinkedOutDirWorks` (`Tests/CheapshotCLITests/RedactCommandTests.swift:682`)
- `testControlCharacterInAParentFolderIsRefusedAndForgesNothing` (`Tests/CheapshotCLITests/RedactCommandTests.swift:705`)
- `testRelativeOutDirUnderAWorkingDirectoryWithANewlineIsRefused` (`Tests/CheapshotCLITests/RedactCommandTests.swift:728`)
- `testEscapeCharacterInAFolderNameIsPrintedEscaped` (`Tests/CheapshotCLITests/RedactCommandTests.swift:746`)
- `testFailingStdoutFinishesTheBatchKeepsTheLedgerAndExits1` (`Tests/CheapshotCLITests/RedactCommandTests.swift:765`)
- `testDescriptorWriterFailsInsteadOfRaising` (`Tests/CheapshotCLITests/RedactCommandTests.swift:788`)
- `testDryRunChecksTheOutDirLikeTheRealRun` (`Tests/CheapshotCLITests/RedactCommandTests.swift:807`)
- `testConvertedMeansTheContainerChangedNotTheName` (`Tests/CheapshotCLITests/RedactCommandTests.swift:831`)
- `testOutDirSpellingIsTheSameForEveryRow` (`Tests/CheapshotCLITests/RedactCommandTests.swift:851`)
- `testTempBytesThatDifferFromTheApprovedOnesAreNotPublished` (`Tests/CheapshotCLITests/RedactCommandTests.swift:864`)
- `testHardLinkToAnInputAtTheOutputNameReachesPublishsInputCheck` (`Tests/CheapshotCLITests/RedactCommandTests.swift:880`)
- `testUnprintableJSONIsExit1AndTheCopiesAndLedgerStay` (`Tests/CheapshotCLITests/RedactCommandTests.swift:901`)
- `testDistinctFilesWhoseNamesFoldTogetherAreBothRedacted` (`Tests/CheapshotCLITests/RedactCommandTests.swift:920`)
- `testFailingStderrFinishesTheBatchKeepsTheLedgerAndExits1` (`Tests/CheapshotCLITests/RedactCommandTests.swift:940`)
- `testDryRunChecksThatAnExistingFolderIsWritable` (`Tests/CheapshotCLITests/RedactCommandTests.swift:972`)
- `testDryRunSeesAHardLinkToAnInputLikePublishDoes` (`Tests/CheapshotCLITests/RedactCommandTests.swift:993`)

### Redact subcommand options

- `testRedactIsWiredIntoParse` (`Tests/CheapshotCLITests/OptionsTests.swift:285`)
- `testRedactParsesEveryFlagInTheTable` (`Tests/CheapshotCLITests/OptionsTests.swift:319`)
- `testRedactNeedsExactlyOneDestination` (`Tests/CheapshotCLITests/OptionsTests.swift:357`)
- `testRedactRejectsOtherModesFlagByFlag` (`Tests/CheapshotCLITests/OptionsTests.swift:373`)
- `testRedactMinConfCanOnlyRaise` (`Tests/CheapshotCLITests/OptionsTests.swift:402`)
- `testRedactQualityBounds` (`Tests/CheapshotCLITests/OptionsTests.swift:412`)
- `testRedactOnClashValuesAndDefault` (`Tests/CheapshotCLITests/OptionsTests.swift:427`)
- `testRedactDoubleDashMakesEverythingAFile` (`Tests/CheapshotCLITests/OptionsTests.swift:437`)
- `testRedactNotYetFlagsSayNotAvailable` (`Tests/CheapshotCLITests/OptionsTests.swift:450`)
- `testRedactPDFFlags` (`Tests/CheapshotCLITests/OptionsTests.swift:456`)
- `testAFileNamedRedactStillReadsAfterDoubleDash` (`Tests/CheapshotCLITests/OptionsTests.swift:499`)
- `testRedactRefusesEmptyOutDir` (`Tests/CheapshotCLITests/OptionsTests.swift:506`)
- `testRedactRefusesEmptyFileName` (`Tests/CheapshotCLITests/OptionsTests.swift:513`)
- `testRedactRefusesControlCharactersInFileNames` (`Tests/CheapshotCLITests/OptionsTests.swift:520`)
- `testRedactStillRefusesEveryControlCharacter` (`Tests/CheapshotCLITests/OptionsTests.swift:528`)
- `testRedactRefusesBidiOverridesAndIsolates` (`Tests/CheapshotCLITests/OptionsTests.swift:540`)
- `testRedactRefusesDeprecatedFormatControlsAndTagCharacters` (`Tests/CheapshotCLITests/OptionsTests.swift:555`)
- `testRedactAcceptsFlagTagSequencesOnly` (`Tests/CheapshotCLITests/OptionsTests.swift:568`)
- `testRedactRefusesVariationSelectorsOutsideEmoji` (`Tests/CheapshotCLITests/OptionsTests.swift:586`)
- `testRedactAcceptsInvisibleFormatCharacters` (`Tests/CheapshotCLITests/OptionsTests.swift:604`)
- `testRedactRepeatedOnClashOrRulesMustAgree` (`Tests/CheapshotCLITests/OptionsTests.swift:624`)
- `testRedactRepeatedMinConfOrQualityMustAgree` (`Tests/CheapshotCLITests/OptionsTests.swift:640`)
- `testRedactRefusesClipboardFlags` (`Tests/CheapshotCLITests/OptionsTests.swift:657`)

### Redact command PDF

- `testPDFWithKeyInTextLayerAndImageComesOutBlackWithNoText` (`Tests/CheapshotCLITests/RedactCommandPDFTests.swift:131`)
- `testPagesAndDPIReachTheEngineBesideTheOriginal` (`Tests/CheapshotCLITests/RedactCommandPDFTests.swift:192`)
- `testDryRunPDFWritesNothing` (`Tests/CheapshotCLITests/RedactCommandPDFTests.swift:212`)
- `testPDFFlagsDoNotChangeAnImageRun` (`Tests/CheapshotCLITests/RedactCommandPDFTests.swift:226`)
- `testPDFFailureWords` (`Tests/CheapshotCLITests/RedactCommandPDFTests.swift:239`)

### Private file helpers

- `testFlagSetCarriesEveryGuard` (`Tests/CheapshotCLITests/PrivateFileFlagsTests.swift:18`)
- `testNoFollowRefusesASymlinkOnItsOwn` (`Tests/CheapshotCLITests/PrivateFileFlagsTests.swift:29`)
- `testExclRefusesAnExistingFileOnItsOwn` (`Tests/CheapshotCLITests/PrivateFileFlagsTests.swift:51`)
- `testNewPathIsWrittenWithMode0600` (`Tests/CheapshotCLITests/PrivateFileWriteTests.swift:26`)
- `testExistingPathIsRefusedAndLeftUnchanged` (`Tests/CheapshotCLITests/PrivateFileWriteTests.swift:40`)
- `testSymlinkToMissingTargetIsRefusedAndTargetIsNotCreated` (`Tests/CheapshotCLITests/PrivateFileWriteTests.swift:53`)
- `testMissingParentDirectoryIsReported` (`Tests/CheapshotCLITests/PrivateFileWriteTests.swift:64`)

### Strip metadata and allow

- `testMaskCopyOfGPSTaggedPNGAndJPEGCarriesNoMetadata` (`Tests/CheapshotCLITests/StripMetadataTests.swift:146`)
- `testMaskAppliesEXIFOrientation` (`Tests/CheapshotCLITests/StripMetadataTests.swift:159`)
- `testEveryOrientationLoadsUpright` (`Tests/CheapshotCLITests/StripMetadataTests.swift:172`)
- `testAllowOfAnImageWritesAStrippedCopyAndAllowsIt` (`Tests/CheapshotCLITests/StripMetadataTests.swift:182`)
- `testAllowOfNewlyGatedImageTypesWritesAStrippedCopy` (`Tests/CheapshotCLITests/StripMetadataTests.swift:213`)
- `testStrippedExtensionsCoverImageIOAndMatchTheReadHook` (`Tests/CheapshotCLITests/StripMetadataTests.swift:244`)
- `testAllowCopyIsPrivateAndStaleCopiesAreSwept` (`Tests/CheapshotCLITests/StripMetadataTests.swift:281`)
- `testAllowOfAnAnimatedGIFSaysFirstFrameOnly` (`Tests/CheapshotCLITests/StripMetadataTests.swift:311`)
- `testAllowOfAnUnreadableImageAllowsNothing` (`Tests/CheapshotCLITests/StripMetadataTests.swift:332`)

### Pipeline parity

- `testCaptureReportsARunThatOutlivesItsDeadline` (`Tests/CheapshotCLITests/PipelineParityTests.swift:240`)
- `testImageRunsAreByteIdentical` (`Tests/CheapshotCLITests/PipelineParityTests.swift:260`)
- `testMinConfFloorReachesTheReadAndIsByteIdentical` (`Tests/CheapshotCLITests/PipelineParityTests.swift:272`)
- `testRawRunsAreByteIdenticalAndMarkedRaw` (`Tests/CheapshotCLITests/PipelineParityTests.swift:283`)
- `testRotatedPhotoIsByteIdentical` (`Tests/CheapshotCLITests/PipelineParityTests.swift:289`)
- `testPDFRunsAreByteIdentical` (`Tests/CheapshotCLITests/PipelineParityTests.swift:295`)
- `testMixedRunWithFailuresIsByteIdentical` (`Tests/CheapshotCLITests/PipelineParityTests.swift:305`)
- `testNewestIsByteIdentical` (`Tests/CheapshotCLITests/PipelineParityTests.swift:316`)
- `testRulesFilesAreByteIdentical` (`Tests/CheapshotCLITests/PipelineParityTests.swift:325`)
- `testARuleThatSpansTwoLinesIsByteIdentical` (`Tests/CheapshotCLITests/PipelineParityTests.swift:340`)
- `testUnknownNamesStillReadImagesByTheirBytes` (`Tests/CheapshotCLITests/PipelineParityTests.swift:367`)
- `testTextRunsAreByteIdentical` (`Tests/CheapshotCLITests/PipelineParityTests.swift:387`)

### Scratch paths

- `testAllowFileFallsBackToTmpWhenTMPDIRIsUnsetOrEmpty` (`Tests/CheapshotCLITests/ScratchPathTests.swift:20`)
- `testScratchURLSitsUnderTMPDIRAndSanitisesTheStem` (`Tests/CheapshotCLITests/ScratchPathTests.swift:28`)
- `testScratchURLCutsALongStemAndKeepsADottedStem` (`Tests/CheapshotCLITests/ScratchPathTests.swift:40`)
- `testConstantsAndAbsolutePath` (`Tests/CheapshotCLITests/ScratchPathTests.swift:58`)

### Warm command

- `testAnyArgumentIsAUsageErrorAndNothingIsRead` (`Tests/CheapshotCLITests/WarmTests.swift:25`)
- `testTheCLIRoutesWarmWithAPathToTheRefusalNotARead` (`Tests/CheapshotCLITests/WarmTests.swift:38`)
- `testSuccessPrintsNothingAndExitsZero` (`Tests/CheapshotCLITests/WarmTests.swift:50`)
- `testAFailedWarmUpExitsThree` (`Tests/CheapshotCLITests/WarmTests.swift:57`)
- `testTheRealWarmUpReadsTheBuiltInImageWithNoOutputAndNoLedger` (`Tests/CheapshotCLITests/WarmTests.swift:67`)

### Test watchdog

- `testFiresWhenTheRunOutlivesItsDeadline` (`Tests/CheapshotCLITests/TestWatchdogTests.swift:6`)
- `testDoesNotFireOnceCancelled` (`Tests/CheapshotCLITests/TestWatchdogTests.swift:21`)
- `testParityBoundSitsBetweenTheReadBudgetAndTheCIJobLimit` (`Tests/CheapshotCLITests/TestWatchdogTests.swift:31`)

### Allow command

- `testAllowForms` (`Tests/CheapshotCLITests/OptionsTests.swift:93`)
- `testAllowAppendsEntry` (`Tests/CheapshotCLITests/RunnerTests.swift:886`)
- `testAllowRefusedWithoutATerminal` (`Tests/CheapshotCLITests/RunnerTests.swift:1045`)

### Stats and savings

- `testNoTextFilesStatsNounCountsTextNamesAsImages` (`Tests/CheapshotCLITests/RunnerTests.swift:204`)
- `testStatsNounForTextAndMixedRuns` (`Tests/CheapshotCLITests/RunnerTests.swift:212`)
- `testStatsSavingsLeaveTextFilesOut` (`Tests/CheapshotCLITests/RunnerTests.swift:229`)
- `testStatsNounFollowsTheInputKind` (`Tests/CheapshotCLITests/RunnerTests.swift:785`)
- `testSavingsHandlesZeroImageTokensAndANormalPair` (`Tests/CheapshotCLITests/RunnerTests.swift:872`)

### Error handling and exit codes

- `testMissingFileIsAnErrorEntryAndExit1` (`Tests/CheapshotCLITests/RunnerTests.swift:267`)
- `testMissingFileWithoutJSONStillExit1` (`Tests/CheapshotCLITests/RunnerTests.swift:278`)
- `testUnknownFlagExit2` (`Tests/CheapshotCLITests/RunnerTests.swift:284`)
- `testMinConfWithoutValueExit2` (`Tests/CheapshotCLITests/RunnerTests.swift:290`)

### JSON edge cases: non-finite values and bounding boxes

- `testMaskBoxWhollyOffCanvasIsOmitted` (`Tests/CheapshotCLITests/JSONNonFiniteTests.swift:19`)
- `testMaskBoxClippedToEmptyIsOmitted` (`Tests/CheapshotCLITests/JSONNonFiniteTests.swift:33`)
- `testNonFiniteConfidenceIsNullAndThePayloadSerializes` (`Tests/CheapshotCLITests/JSONNonFiniteTests.swift:44`)
- `testFiniteEdgePastInt32IsExact` (`Tests/CheapshotCLITests/JSONNonFiniteTests.swift:58`)
- `testNaNBboxEdgeDoesNotTrapAndZeroesTheBox` (`Tests/CheapshotCLITests/LineJSONEdgeTests.swift:26`)
- `testHugeFiniteBboxEdgesZeroTheBox` (`Tests/CheapshotCLITests/LineJSONEdgeTests.swift:37`)
- `testInfiniteBboxWidthZeroesTheBox` (`Tests/CheapshotCLITests/LineJSONEdgeTests.swift:48`)
- `testNaNBboxHeightZeroesTheBox` (`Tests/CheapshotCLITests/LineJSONEdgeTests.swift:58`)
- `testNegativeInfiniteBboxEdgeZeroesTheBox` (`Tests/CheapshotCLITests/LineJSONEdgeTests.swift:67`)
- `testOrdinaryBoxIsUnchanged` (`Tests/CheapshotCLITests/LineJSONEdgeTests.swift:74`)

## Features with few cases

Threshold used here: fewer than 10 cases in a feature group.

- Test watchdog: 3 cases (`Tests/CheapshotCLITests/TestWatchdogTests.swift:6`). It pins the deadline helper, not a CLI command.
- Allow command: 3 cases (`Tests/CheapshotCLITests/OptionsTests.swift:93`, `Tests/CheapshotCLITests/RunnerTests.swift:886`, `Tests/CheapshotCLITests/RunnerTests.swift:1045`). These are only the `allow` cases outside other suites: allow of an image (stripped copy, newly gated types, private copy and sweep, animated GIF, unreadable image) is under Strip metadata and allow (`Tests/CheapshotCLITests/StripMetadataTests.swift:182`), and the allow-entry refusals are under Mask command runtime (`Tests/CheapshotCLITests/MaskTests.swift:217`).
- Newest and Cleanshot commands: 4 cases (`Tests/CheapshotCLITests/OptionsTests.swift:42`, `Tests/CheapshotCLITests/OptionsTests.swift:49`, `Tests/CheapshotCLITests/RunnerTests.swift:711`, `Tests/CheapshotCLITests/RunnerTests.swift:731`). The two runtime cases are both failure paths; the success path is only covered indirectly by the parity suite (`Tests/CheapshotCLITests/PipelineParityTests.swift:316`).
- Scratch paths: 4 cases (`Tests/CheapshotCLITests/ScratchPathTests.swift:20`). These pin the allow and mask path builders.
- Error handling and exit codes: 4 cases, all in RunnerTests (`Tests/CheapshotCLITests/RunnerTests.swift:267`). Missing file, unknown flag, missing value.
- Warm command: 5 cases (`Tests/CheapshotCLITests/WarmTests.swift:25`). No argument, routing, success, failure and the real warm-up.
- PDF reading: 5 cases (`Tests/CheapshotCLITests/RunnerTests.swift:537`). Text layer, garbled layer, forced OCR, password protection and ledger mode.
- Redact command PDF: 5 cases (`Tests/CheapshotCLITests/RedactCommandPDFTests.swift:131`). Plus the PDF flag parse cases under Redact options (`Tests/CheapshotCLITests/OptionsTests.swift:456`).
- Stats and savings: 5 cases (`Tests/CheapshotCLITests/RunnerTests.swift:204`). Noun selection, text-file exclusion, zero-token edge and the normal pair.
- Private file helpers: 7 cases (`Tests/CheapshotCLITests/PrivateFileFlagsTests.swift:18`). Flags and the exclusive write.
- Image reading, JSON payloads and OCR status: 9 cases (`Tests/CheapshotCLITests/RunnerTests.swift:247`). Several assert JSON shape rather than OCR content.
- Strip metadata and allow: 9 cases (`Tests/CheapshotCLITests/StripMetadataTests.swift:146`). Orientation, metadata stripping, private copy and sweep.

## Follow-ups

1. Cleanshot has no runtime case in this folder: only the parse forms at `Tests/CheapshotCLITests/OptionsTests.swift:49`, while newest has two runtime cases at `Tests/CheapshotCLITests/RunnerTests.swift:711`. A runner case that proves the newest screenshot is selected would close the gap.
2. Newest has no success-path case in `RunnerTests.swift`. Both runtime cases are failures (`Tests/CheapshotCLITests/RunnerTests.swift:711`, `Tests/CheapshotCLITests/RunnerTests.swift:731`); the success path rides on the parity case at `Tests/CheapshotCLITests/PipelineParityTests.swift:316`.
3. Struck in review: the CLI makes no duplicate-entry decision to test. `writeAllowEntry` only appends (`Sources/CheapshotCLI/Runner.swift:485`, `O_APPEND`), and that append path is tested at `Tests/CheapshotCLITests/RunnerTests.swift:886`.
4. Error handling is concentrated in four RunnerTests cases (`Tests/CheapshotCLITests/RunnerTests.swift:267`). Exit precedence is asserted for the redact command (`Tests/CheapshotCLITests/RedactCommandTests.swift:340`). The read command has no precedence table to pin: it exits 1 when any input failed (`Sources/CheapshotCLI/Runner.swift:737`), and a mixed read batch with failures asserts exit 1 at `Tests/CheapshotCLITests/PipelineParityTests.swift:305`.
5. Struck in review: there is no `--mask-out` flag; mask takes `--out`. An `--out` that names the input is refused at run time (`Sources/CheapshotCLI/Runner.swift:538`), not by the parser, and that refusal is tested at `Tests/CheapshotCLITests/MaskTests.swift:283` (`testNeverOverwrites`).
6. Narrowed in review: removing a listed flag from both the parser and the usage text fails `Tests/CheapshotCLITests/UsageTextTests.swift:22` and `:35`. The gap the header at `Tests/CheapshotCLITests/UsageTextTests.swift:10` names (a parser flag missing from both the list and the text) is closed by `Tests/CheapshotCLITests/UsageReverseDriftTests.swift:44` only for the main and mask parsers: `parsedFlags` stops at the `// MARK: - cheapshot redact` cut-off (`Tests/CheapshotCLITests/UsageReverseDriftTests.swift:29`, MARK at `Sources/CheapshotCLI/Options.swift:406`). A redact-only flag (for example `--quality`) that leaves `Output.usage()`, or a new flag in `Options.parseRedact`, still passes both suites. See `docs/analysis/cli-flags-inventory.md` follow-ups 2 and 3 (`docs/analysis/cli-flags-inventory.md:102-103`).
7. Struck in review: PDF and image entries share one `lineJSON` (`Sources/CheapshotCLI/Runner.swift:745`, `:763`), and non-finite confidence there is pinned at `Tests/CheapshotCLITests/JSONNonFiniteTests.swift:44`. The note at `Tests/CheapshotCLITests/LineJSONEdgeTests.swift:8` is about the box, not confidence.
8. The clipboard abstraction has 20 cases (`Tests/CheapshotCLITests/ClipboardTests.swift:90`) and the two clipboard modes have 45 (`Tests/CheapshotCLITests/ClipboardModeTests.swift:65`, `Tests/CheapshotCLITests/ClipboardOutTests.swift:98`), so this feature is well covered compared with the thin groups above.
