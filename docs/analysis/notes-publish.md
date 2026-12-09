# Publish and Verify: how redact writes its output

Read-only analysis of `Sources/CheapshotCore/Redact/Publish.swift` (475 lines) and
`Sources/CheapshotCore/Redact/Verify.swift` (166 lines), written for CHE-759 at origin/main
`df614ee7`; line cites are anchored at this branch's base
`2fa5326`, where no cited file differs. No source file changed. Every claim cites a file and line in that tree, plus the test
that pins it, from `Tests/CheapshotCoreTests/PublishTests.swift` (1129 lines) or
`Tests/CheapshotCoreTests/VerifyTests.swift` (373 lines), or "no test".

## Summary

`Verify.encoded` checks bytes (Sources/CheapshotCore/Redact/Verify.swift:77-90): a fixed-ending
check, a decode to exactly one frame at canvas size, a pixel proof that every painted rectangle is
opaque black in those bytes, then a re-read whose hits must all sit inside proved areas. It answers
with a `Verify.Result` case (Verify.swift:20-34). The engine maps that case to a loop step
(Sources/CheapshotCore/Redact/Redact.swift:671-677), and only bytes a loop approved go on.

`Redact.publish` (Sources/CheapshotCore/Redact/Publish.swift:122) gives approved bytes their final
name without ever replacing a file: one folder descriptor, a fresh 0600 temp file in the same
folder, the caller's verify on it, then the first naming call that cannot clobber (linkat, else
renameatx_np with RENAME_EXCL, else an exclusive create), an identity check on the final name, the
umask's shared mode, and close results checked (Publish.swift:126-249). Every `PublishError` means
publish's own bytes were not published (Publish.swift:51-73); the CLI relies on that when it walks name candidates
(Sources/CheapshotCLI/RedactCommand.swift:374-396).

The two halves meet at the engine seam: `Redact.verifier` is the one production call of
`Verify.encoded` (Redact.swift:457-460), and the approved bytes go out through the one
`Redact.publish` call in `RedactCommand.swift:374`.

TLDR: Verify proves the bytes (whole, right size, paint black, nothing new showing); Publish then
names them with calls that refuse to replace; an error from either means publish's own bytes are not at the final name. Three narrow races can still leave the folder changed after a throw (Publish.swift:21-31; open questions 5 and 6).

## Publish

### The steps

| # | Behaviour | Source | Test |
|---|---|---|---|
| 1 | Name taken once from `lastPathComponent`, never decoded again (rule 22); non-file URLs and folder names refused | Publish.swift:127-130 | testUnsafeNamesAreRefused, PublishTests.swift:436-453 |
| 2 | `checkName`: no empty name, no "." or "..", no slash, no Unicode Cc control character (rule 23) | Publish.swift:256-264 | same test, direct calls at PublishTests.swift:448-451 |
| 3 | One `open` of the folder with `O_DIRECTORY` follows a symlinked folder on purpose (that is how ~/Dropbox is set up) | Publish.swift:133-141 | testSymlinkedDestinationFolderWorks, PublishTests.swift:385 |
| 4 | A missing folder is `unsafeDestination` and stays missing; publish never creates folders | Publish.swift:136-140 | testMissingFolderIsAnErrorNotACreate, PublishTests.swift:424 |
| 5 | The final path is refused as `.isInput` when it equals an input by case-folded resolved path, or shares its device and inode (rule 24); NFD/NFC spellings match through Swift's canonical equivalence | Publish.swift:269-293 | testFinalThatResolvesToAnInputIsRefused, PublishTests.swift:173-210 |
| 6 | `resolved` applies ".." after symlinks, as the kernel does | Publish.swift:300-319 | testDotDotIsResolvedAfterSymlinks, PublishTests.swift:850 |
| 7 | A cheap early clash check (`fstatat`, `AT_SYMLINK_NOFOLLOW`) lets a caller skip verify for a plainly taken name; the no-clobber naming call (row 12) is still the guarantee | Publish.swift:143-149 | testExistingFinalKeepsItsBytesAndIsAClash, PublishTests.swift:128-142 |
| 8 | Temp file: fresh name `.cheapshot-<UUID>.tmp`, same folder, `O_EXCL \| O_NOFOLLOW`, mode 0600; a planted name is refused and keeps its bytes | Publish.swift:111, 153-155 | testTempIsCreated0600AndFinalFollowsTheUmask, PublishTests.swift:353-369; planted-name cases in testEveryFailurePathLeavesNoTemp, PublishTests.swift:261-281 |
| 9 | Every byte written (`writeAll` loops partial writes, retries EINTR, reads a 0-count as "short write", keeps an error's errno), then fsync before the name exists | Publish.swift:378-396, 165-167 | testPartialAndInterruptedWritesStillWriteEveryByte, PublishTests.swift:829-846; short-write and write-error cases, PublishTests.swift:243-256; the fsync branch itself: no test |
| 10 | `verify` runs on the temp file's path, after fsync, before any naming call; a throw becomes `.verifyFailed` | Publish.swift:172-177 | verify-throws case, PublishTests.swift:230-231; complete bytes seen by verify, PublishTests.swift:366 |
| 11 | The temp name must still hold the same regular file (device + inode, no symlink following) after verify, and once more right before the rename, since a rename moves whatever has the name | Publish.swift:182-184, 210-212, 334-339 | testSwapAfterVerifyNeverPublishesTheSwappedFile, PublishTests.swift:463-539; testRenameRouteRefusesATempSwappedForAHardLinkToTheInput, PublishTests.swift:546-576; testRenameRouteRefusesATempSwappedForADirectory, PublishTests.swift:583-612 |
| 12 | Naming cascade (rule 25): linkat with flags 0; on EEXIST a `.clash`; only "unsupported" errnos move on to renameatx_np(RENAME_EXCL), then to an `O_EXCL \| O_NOFOLLOW` create whose EEXIST or ELOOP is a clash | Publish.swift:198-222, 433-440, 447-471 | testLinkFailureFallsBackToRenameExclThenExclCreate, PublishTests.swift:301-349; testSymlinkAtFinalIsNotFollowed, PublishTests.swift:145-169 |
| 13 | After the name exists it must hold our file; otherwise publish throws and removes, as its own: the object it linked, any symlink, a hard link to an input while that inode has another name; another process's regular file is left alone | Publish.swift:227-230, 359-373 | testHardLinkToAnInputAtTheFinalNameIsRemoved, PublishTests.swift:618-642; testSymlinkedInputAliasingTheFinalNameLeavesTheOtherFileAlone, PublishTests.swift:648-672; testInputMovedOverTheFinalNameIsLeftAlone, PublishTests.swift:677-694; testSymlinkedInputIsFollowedWhenMatchingTheInode, PublishTests.swift:699-726; testRenameOverOfFinalByAnotherProcessIsLeftAlone, PublishTests.swift:731-770 |
| 14 | The published file gets the shared mode (`0666 & ~umask`, the umask read once under a lock); the temp file stays 0600 while verify looks at it | Publish.swift:235, 401-423 | testTempIsCreated0600AndFinalFollowsTheUmask (0640 under umask 027), PublishTests.swift:353-369; testConcurrentPublishesKeepTheUmaskAndTheMode, PublishTests.swift:810-825 |
| 15 | Both close results are checked; a failed close removes the final name while it is still ours (`removeIfSame`, Publish.swift:244), so a `PublishError` means publish's own bytes are not at the final name; the cleanup race (Publish.swift:30-31, the check-then-unlink at :343; open question 6) can still remove a swapped-in entry | Publish.swift:236-246, 342-344 | testCloseFailureAfterTheNameAppearsRemovesIt, PublishTests.swift:776-805 |
| 16 | The temp name is removed on every path except a successful rename, which uses it up | Publish.swift:160-163, 214 | folder-listing asserts in testEveryFailurePathLeavesNoTemp, PublishTests.swift:213-297 |
| 17 | Eight threads racing one name: exactly one winner with whole bytes, seven `.clash`es | Publish.swift:198-222 (EEXIST paths) | testConcurrentPublishesToOneNameGiveOneWinner, PublishTests.swift:399-421 |
| 18 | Success reports the URL, byte count and lowercase hex SHA-256 of the data | Publish.swift:76-80, 248-249 | testPublishedBytesAndHashMatch, PublishTests.swift:372-382 |
| 19 | Rule 28: no replacing file call (Data.write(to:), replaceItem/moveItem/copyItem, plain rename, and the rest) appears in the Redact sources; a regex scan of comment-blanked code pins it | Publish.swift:34-35 | testBannedCallScannerCatchesEveryForm, PublishTests.swift:1034-1107; testRedactSourcesUseNoReplacingFileCalls, PublishTests.swift:1112-1128 |

### Error type

`Redact.PublishError` has five cases with fixed descriptions (`clash`, `isInput`,
`unsafeDestination`, `write`, `verifyFailed`, Publish.swift:51-73). The CLI turns `clash` into the
next name candidate (under `--on-clash skip` or `error` there is only one), `isInput` into the next
candidate under `suffix` and the naming refusal otherwise, and every other case into a write failure whose message is the error's own description
(Sources/CheapshotCLI/RedactCommand.swift:381-394). `PublishOps` (Publish.swift:84-114) is the test
seam for `linkat`, `renameatx_np`, `write`, the temp name and `close`; it is swapped and restored
per test (PublishTests.swift:17, 20-24). The non-Darwin `renameExcl` stub returns ENOTSUP so those
volumes take the create route (Publish.swift:101-109): no test (CI builds and tests `CheapshotCore` on macOS only).

## Verify

### Order inside `encoded`

| # | Behaviour | Source | Test |
|---|---|---|---|
| 1 | Whole-bytes first: a cut PNG (no IEND), JPEG (no EOI FFD9) or BMP (header size not the byte count) is `.undecodable` before any decode; `Verify.swift` checks no fixed ending for GIF, TIFF or HEIC, so those pass | Verify.swift:97-112 | testCutBytesInAFormatWithAFixedEndingAreUndecodable, VerifyTests.swift:225-243 |
| 2 | Decode: exactly one frame, status complete, at the canvas size, else `.undecodable`, `.extraFrames` or `.wrongSize`; none of these reach OCR | Verify.swift:60-73 | testWrongSizeExtraFrameAndGarbageBytes, VerifyTests.swift:194-220 |
| 3 | Pixel proof before any OCR (rule 19): a painted rectangle whose proof area is not opaque black gives `.unpainted(count:)` at once | Verify.swift:82-83, 134-143 | testUnpaintedBoxIsVerifyFailedWithoutAnyOCR (ocr.calls stays 0), VerifyTests.swift:81-91; a dropped box in the stub encoder, VerifyTests.swift:96-111 |
| 4 | The black ceilings: 48 for JPEG/HEIC, 8 for GIF, 0 for PNG/TIFF/BMP; a non-opaque pixel counts as 255, so transparent paint fails | Verify.swift:40-51, 155-165 | testPaintSurvivesEveryFormatAtLowestQuality (prints the measured brightest channel), VerifyTests.swift:116-125; testGreyBoxIsNotBlack, VerifyTests.swift:128-144; testTransparentRectangleIsNotPaint, VerifyTests.swift:148-161 |
| 5 | Lossy formats prove an area inset 2 px from each interior side; sides clipped at the image edge keep their full extent; an off-image rectangle has no proof area and counts neither as unpainted nor as cover | Verify.swift:53-55, 116-130 | testTheLossyInsetSkipsOnlySidesInsideTheImage, VerifyTests.swift:250-265; testClippedAndOffImageRectangles, VerifyTests.swift:285-294 |
| 6 | Re-read coverage (rule 20): only the proved areas cover a hit; a new risky box outside them comes back as `.fresh`, and with none, `.clean(lineCount:)` | Verify.swift:84-89 | testHitUnderAProvenRectangleIsNotFresh, VerifyTests.swift:180-190; testOnlyTheProvedAreaCoversAHitInALossyFormat, VerifyTests.swift:267-281; testFreshTextOutsideThePaintedAreaIsReturned, VerifyTests.swift:167-176 |
| 7 | The live re-read is Masker's three passes plus the CHE-152 floor read, so a faint line inside paint cannot hide a hit | Verify.swift:78 (default `ocr: .live`), Sources/CheapshotCore/Redact/RedactOCR.swift:20-23 | testScanWithFloorReadReadsTheFloorPageOnlyWhenALineIsUnderTheFloor, VerifyTests.swift:299-326 |
| 8 | `.clean` alone is not enough: a blank re-read (cold Vision) is also `.clean`, so the engine checks the line count with `Redact.rereadLostLines` first and refuses as `unread` | Verify.swift:10-13, 30-33; Redact.swift:314-327, 394-407 | testReReadLostLinesRule, RedactEngineTests.swift:1041-1055 |
| 9 | The mapping of every result into the loop: `.clean` approves the bytes, `.fresh` paints and repeats, the rest are `verify_failed` | Redact.swift:671-677 | testEveryVerifyResultIsMapped, RedactEngineTests.swift:439 |
| 10 | End to end, real Vision: `scan` is `findBoxes` plus a line count, and a painted JPEG of a rendered page verifies clean | Verify.swift:77-90 | live tests, VerifyTests.swift:352-359 and 362-372 |

A bitmap that cannot be drawn into RGBA counts every rectangle as unpainted (Verify.swift:137) and
`brightest` as 255 (Verify.swift:149): no test (every fixture here draws).

## Open questions

1. **The fsync failure branch has no injected case.** The nine cases in
   `testEveryFailurePathLeavesNoTemp` (PublishTests.swift:224-257) cover clash, verify throw,
   link/rename failures, short writes and write errors, but not `fsync` (Publish.swift:167). The
   no-temp-left invariant would hold the same way; is a tenth case worth it?
2. **Frame completeness past frame 0.** `decode` checks `CGImageSourceGetStatusAtIndex` only for
   index 0 (Verify.swift:67-70), and any count above 1 is already `extraFrames` (Verify.swift:66),
   so nothing reads a later frame. Consistent; settled by the one-frame rule (Verify.swift:9),
   kept for the record.
3. **The early clash check's non-ENOENT branch.** `fstatat` failing with something other than
   ENOENT becomes a `.write` error (Publish.swift:149). No test injects one, but none is needed: `checkName` (Publish.swift:256-264) has no
   length limit, so a name over 255 bytes should reach it as ENAMETOOLONG on the same volume, no seam
   required. Low stakes.
4. **The black ceilings are measured constants.** 48 comes from the quality-0.5 run printed by
   `testPaintSurvivesEveryFormatAtLowestQuality` (Verify.swift:36-40, VerifyTests.swift:116-125);
   8 is the GIF palette allowance, with no measurement named in the source (Verify.swift:42-43)
   and the range is fixed at 0.5...1.0
   (Sources/CheapshotPortable/Redact/RedactDefaults.swift:29). If the range ever widens downward,
   the ceilings need a re-measure. The test prints the figures on every run, so drift shows.
5. **The `linkedFromTemp` second stat has its own one-call gap.** On the link route publish
   stats the temp name just after linkat to know which object it linked (Publish.swift:198-200);
   the header names the two-swap limit (Publish.swift:26-29) and
   `testSwapAfterVerifyNeverPublishesTheSwappedFile` pins the reachable single-swap cases
   (PublishTests.swift:463-539). Documented, not open in practice.
6. **The rename route needs only one swap.** A swap between the last `isSameRegularFile`
   (Publish.swift:210) and the rename (`ops.renameExcl`, the `renameatx_np` call, Publish.swift:213) moves a file publish did not check onto
   the final name. The step after throws, but `removeIfPublishedByUs` (Publish.swift:359-373)
   removes it only when it is a symlink or a hard link to an input, so any other regular file stays
   at the final name with its old name gone (header, Publish.swift:23-26). The rename route is the
   fallback on volumes that refuse hard links (exFAT, some network shares: Publish.swift:433-435),
   which can include a synced folder such as the one row 3 names. The cleanup race (Publish.swift:30-31)
   is the third named limit. All three need write access to the folder while publish runs
   (Publish.swift:32). Documented; worth a note in the CLI's error text?
