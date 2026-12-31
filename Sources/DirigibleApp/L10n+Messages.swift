import DirigibleAudio
import DirigibleCore
import Foundation
import UniformTypeIdentifiers

/// The texts of library errors.
extension L10n {
    /// A byte count in the units of the Finder.
    static func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: count, countStyle: .file) }

    /// The text of a library error. The switches have no `default`, so a new error case does not
    /// compile until it has a key. `session` gives the track names; without it, the text shows
    /// the track ID.
    static func message(for error: StudioError, session: Session? = nil) -> String {
        let name = { (id: TrackID) in session?.track(id)?.name ?? id.rawValue }
        switch error {
        case .busy: return errorBusy.text
        case .locked: return errorLocked.text
        case .noRoute(let track): return errorNoRoute.format(name(track))
        case .deviceMissing(let track): return errorDeviceMissing.format(name(track))
        case .channelOutOfRange(let track): return errorChannelOutOfRange.format(name(track))
        case .channelInUse(let first, let second): return errorChannelInUse.format(name(first), name(second))
        case .diskLow: return errorDiskLow.text
        case .appSourcesUnavailable: return errorAppSourcesUnavailable.text
        case .placementSpace(let needed, _): return errorPlacementSpace.format(bytes(needed))
        case .microphoneAccess(.restricted): return errorMicrophoneRestricted.text
        case .microphoneAccess(.denied), .microphoneAccess(.notDetermined): return errorMicrophoneDenied.text
        case .session(let error): return message(for: error, name: name)
        case .file(let error): return message(for: error)
        case .finalize(.readFailed(let file, let errno)): return errorFinalizeRead.format(file, Int(errno))
        case .finalize(.writeFailed(let file, let status)): return errorFinalizeWrite.format(file, Int(status))
        case .finalize(.segmentUnreadable(_, let file, let errno)):
            return errorFinalizeUnreadable.format(file, Int(errno))
        case .export(let error): return message(for: error)
        case .exportYielded: return errorExportYielded.text
        case .exportParts(.exists): return errorExportExists.text
        case .exportParts(.noPoint(let kind, _)):
            return (kind == .chapters ? errorExportNoChapter : errorExportNoMarker).text
        case .exportParts(.stopped(let stop)):
            let count = stop.written.count + stop.remaining.count
            return message(for: stop.error) + "\n\n" + bannerExportSetStopped.format(stop.written.count, count)
        case .exportPresets(.exists): return errorExportExists.text
        case .exportPresets(.duplicateTargets(let urls)):
            return errorExportPresetsDuplicate.format(
                Set(urls.map(\.lastPathComponent)).sorted().joined(separator: ", "))
        case .exportPresets(.rateNotSupported(let preset, let rate)):
            return errorExportPresetsRate.format(presetTitle(preset), rate)
        case .exportPresets(.stopped(let stop)):
            let count = stop.written.count + stop.remaining.count
            return message(for: stop.error) + "\n\n" + bannerExportSetStopped.format(stop.written.count, count)
        case .exportStems(.folderNameTooLong): return startNameErrorLong.text
        case .exportStems(.noStem): return errorExportNoStem.text
        case .exportStems(.notEnoughSpace): return errorExportDiskFull.text
        case .exportStems(.stopped(let error)): return message(for: error)
        case .exportStems(.publish(.exists)): return errorExportExists.text
        case .exportStems(.publish(let error)): return message(for: error)
        case .template(let error): return message(for: error)
        case .templateYielded: return errorTemplateYielded.text
        case .audioImport(.session(let error)): return message(for: error, name: name)
        case .audioImport(let error): return message(for: error)
        case .importYielded(let file): return errorImportYielded.format(file)
        case .paste(.session(let error), _): return message(for: error, name: name)
        case .paste(let error, let source): return message(for: error, source: source)
        case .pasteYielded(let source): return errorPasteYielded.format(source)
        case .sessionImport(let error, let source): return message(for: error, source: source)
        case .sessionImportYielded(let source): return errorImportSessionYielded.format(source)
        case .split(.session(let error)): return message(for: error, name: name)
        case .split(let error): return message(for: error)
        case .splitYielded: return errorSplitYielded.text
        case .clipRender(.session(let error)): return message(for: error, name: name)
        case .clipRender(let error): return message(for: error)
        case .clipRenderYielded: return errorDenoiseYielded.text
        // The window beeps for it and shows no alert.
        case .rippleBlocked: return errorSessionOther.text
        // The banner Cancel ends a level or a duck, so the window shows no alert for it (decision 0049).
        // Only an agent call gives `readYielded`, `readClosed`, and `tags`, and the agent gets its text (0045, 0062).
        case .levelCancelled, .duckCancelled, .readYielded, .readClosed, .tags: return errorSessionOther.text
        // The banner Cancel ends a ride, so the window shows no alert for it.
        case .rideCancelled: return errorSessionOther.text
        case .rideRead(let code): return errorRideRead.format(Int(code))
        case .rideFault(let file, let fault):
            let path = session?.files[file]?.path ?? file.rawValue
            switch fault {
            case .missing: return errorRideMissing.format(path)
            case .short: return errorRideShort.format(path)
            case .unreadable: return errorRideUnreadable.format(path)
            }
        case .tooLittleVoice(.reference, let seconds):
            return matchRefusedReference.format(seconds, Studio.matchVoiceSeconds)
        case .tooLittleVoice(.track(let track), let seconds):
            return matchRefusedTrack.format(name(track), seconds, Studio.matchVoiceSeconds)
        case .noTargetTrack: return errorStudioMatchNoTarget.text
        case .rangeOutsideReference: return errorStudioMatchRange.text
        case .matchCancelled: return matchCanceled.text
        case .matchRead(let code): return errorMatchRead.format(Int(code))
        case .matchFault(let file, let fault):
            let path = session?.files[file]?.path ?? file.rawValue
            switch fault {
            case .missing: return errorMatchMissing.format(path)
            case .short: return errorMatchShort.format(path)
            case .unreadable: return errorMatchUnreadable.format(path)
            }
        case .syncNoMatch: return errorSyncNoMatch.text
        case .syncRead(let code): return errorSyncRead.format(Int(code))
        case .syncFile(let file, let fault):
            let path = session?.files[file]?.path ?? file.rawValue
            switch fault {
            case .missing: return errorSyncMissing.format(path)
            case .short, .unreadable: return errorSyncUnreadable.format(path)
            }
        // The banner Cancel ends a sync, so the window shows no alert for it.
        case .syncCancelled: return errorSessionOther.text
        // The window shows no alert for a stop or a cancel: the banner and the announcement say it.
        case .transcriptionYielded: return transcribeStopped.text
        case .transcriptionCancelled: return transcribeCanceled.text
        case .transcription(let error): return message(for: error)
        case .duckRead(let code): return errorDuckRead.format(Int(code))
        // The banner Cancel ends a silence scan, so the window shows no alert for it.
        case .silencesCancelled: return errorSessionOther.text
        case .silencesRead(let code): return errorSilencesRead.format(Int(code))
        case .silencesStale: return errorSilencesStale.text
        case .silencesFaults(let faults):
            let names = faults.keys.sorted().map { session?.files[$0]?.path ?? $0.rawValue }
            return errorSilencesFaults.format(names.joined(separator: ", "))
        case .segment(_, .session(let error)): return message(for: error, name: name)
        case .segment(let segment, let fault): return message(for: fault).format(segment.stem)
        case .artwork(let error): return message(for: error)
        case .unusedFiles(let error): return message(for: error)
        // Retry Finalize is the control that finishes the pending take, so the text names it.
        case .writerDidNotStop(let name): return errorWriterDidNotStop.format(name, menuRecordRetry.text)
        case .outputTermUnavailable: return errorOutputTermUnavailable.text
        case .preRollStopped(let stop): return message(for: stop)
        case .favoritesLocked: return errorFavoritesLocked.text
        case .favoritesDamaged(let error): return favoritesMessage(damaged: error)
        case .favoritesFile(let error): return favoritesMessage(file: error)
        case .favoritesCopy(.session(let error)): return message(for: error, name: name)
        case .favoritesCopy(let error): return favoritesMessage(copy: error)
        case .favoritesYielded: return errorFavoritesYielded.text
        case .archive(let fault): return message(for: fault)
        case .archived: return errorArchived.text
        case .loudnessRead(let code): return errorLoudnessRead.format(Int(code))
        }
    }

    /// The text of a failed transcription job. The switch has no `default`.
    static func message(for error: TranscribeError) -> String {
        switch error {
        case .modelLoad: errorTranscribeLoad.text
        case .modelDownload: errorTranscribeDownload.text
        case .modelDownloadNoData(let host): errorTranscribeDownloadNoData.format(host)
        case .modelWrite(let folder, let code): errorTranscribeFolder.format(folder, Int(code))
        case .modelDownloadChecksum: errorTranscribeDownloadChecksum.text
        case .modelChecksum: errorTranscribeChecksum.text
        case .audioRead(let file, let code): errorTranscribeAudio.format(file, Int(code))
        // The app finds the VAD model in its bundle first, so either case means a damaged install.
        case .vadModelMissing, .vadModelChecksum: errorTranscribeVad.text
        case .engine(let code): errorTranscribeEngine.format(Int(code))
        case .modelFile(let error): message(for: error)
        case .modelChanged: errorTranscribeFileChanged.text
        case .languageNotInModel: errorTranscribeFileEnglish.text
        }
    }

    /// The reason in the alert of a report that was not written (decision 0059). The switch has
    /// no `default`, so a new case does not compile until it has a key.
    static func message(for error: BundleError) -> String {
        switch error {
        case .exists: reportErrorExists.text
        case .folderMissing: reportErrorFolder.text
        case .noPermission: reportErrorPermission.text
        case .tempFolder: reportErrorTemporary.text
        case .zipFailed(let code): reportErrorZip.format(code)
        }
    }

    /// The text of a refused Remove Unused Files (decision 0047): no file moved.
    private static func message(for error: UnusedFilesError) -> String {
        switch error {
        case .clipsUnreadable(let code): errorUnusedClips.format(Int(code))
        case .transcriptsUnreadable(let code): errorUnusedTranscripts.format(Int(code))
        case .sessionUnreadable(let error), .save(let error): message(for: error)
        case .backupUnreadable(let backup, _): errorUnusedBackup.format(backupTitle(backup.saved))
        case .changedDuringPrune: errorUnusedChanged.text
        }
    }

    /// The text of an artwork import error (decision 0045): it gives the found type or size.
    private static func message(for error: ArtworkError) -> String {
        switch error {
        case .notDownloaded(let file): errorArtworkNotDownloaded.format(file)
        case .unreadable(let file): errorArtworkUnreadable.format(file)
        case .notJPEGOrPNG(let type): errorArtworkType.format(UTType(type)?.localizedDescription ?? type)
        case .notSquare(let width, let height): errorArtworkSquare.format(width, height)
        case .tooLarge(let side): errorArtworkLarge.format(maximumArtworkSide, side)
        case .writeFailed(let code): errorArtworkWrite.format(Int(code))
        }
    }

    /// The text of a paste error (decision 0042, `ui-panel.md` item 2), with the name of the source
    /// session. The window shows no alert for a cancel.
    static func message(for error: PasteError, source: String) -> String {
        switch error {
        case .sourceMissing, .sourceUnreadable: errorPasteMissing.format(source)
        case .sourceChanged: errorPasteChanged.format(source)
        case .notDownloaded(let file): errorImportNotDownloaded.format(file)
        case .space, .write(_, ENOSPC): errorPasteSpace.format(source)
        case .write(_, let code): errorPasteCopy.format(source, Int(code))
        case .convert(_, let code): errorPasteConvert.format(source, Int(code))
        case .cancelled, .session: errorSessionOther.text
        }
    }

    /// The text of a split error (decision 0053). The window shows no alert for a cancel, and a
    /// session refusal has the session text.
    private static func message(for error: SplitError) -> String {
        switch error {
        case .space, .write(_, ENOSPC): errorSplitSpace.text
        case .write(_, let code): errorSplitWrite.format(Int(code))
        case .sourceUnreadable(let file, let code): errorSplitUnreadable.format(file, Int(code))
        case .sourceMissing(let file): errorSplitMissing.format(file)
        case .cancelled, .session: errorSessionOther.text
        }
    }

    /// The text of a clip render error (decision 0054), as a split error.
    private static func message(for error: ClipRenderError) -> String {
        switch error {
        case .space, .write(_, ENOSPC): errorDenoiseSpace.text
        case .write(_, let code): errorDenoiseWrite.format(Int(code))
        case .sourceUnreadable(let file, let code): errorDenoiseUnreadable.format(file, Int(code))
        case .sourceMissing(let file): errorDenoiseMissing.format(file)
        case .notDownloaded(let file): errorDenoiseNotDownloaded.format(file)
        case .trackRole: errorDenoiseTrackRole.text
        case .mixedTreatments: errorDenoiseMixed.text
        case .effectUnavailable(let status): errorDenoiseUnavailable.format(Int(status))
        case .engine(let status): errorDenoiseEngine.format(Int(status))
        case .stillOverFullScale(let file): errorDenoiseOverFullScale.format(file)
        case .cornerTooHigh(let hertz, .hertz(let limit)): errorDenoiseCornerLimit.format(hertz, limit)
        case .cornerTooHigh(let hertz, .lowestRate(let rate)): errorDenoiseCornerRate.format(hertz, rate)
        case .nonFiniteSample(let file): errorDenoiseNonFinite.format(file)
        // No window path sends a new de-ess render (decision 0086).
        case .cancelled, .session, .deessRefused: errorSessionOther.text
        case .debleed(let refusal): debleedLine(refusal).text
        }
    }

    /// The key of a placement refusal (decision 0021). A session refusal has the session text.
    private static func message(for fault: SegmentFault) -> L10n {
        switch fault {
        case .notUnplaced: errorSegmentNotUnplaced
        case .noSidecar: errorSegmentNoSidecar
        case .newerSidecar: errorSegmentNewer
        case .badAudio: errorSegmentBadAudio
        case .noAlignment: errorSegmentNoAlignment
        case .newerAnchor: errorSegmentNewerAnchor
        case .wavInUse: errorSegmentWAVInUse
        case .session: errorSessionOther
        }
    }

    /// The text of an export error. The window shows no alert for a cancel, so `.cancelled` has
    /// no key.
    private static func message(for error: ExportError) -> String {
        switch error {
        case .exists: errorExportExists.text
        case .chapterImageExists(let path):
            errorExportChapterImageExists.format(URL(filePath: path).lastPathComponent)
        case .rateNotSupported(let rate): errorExportRate.format(rate)
        case .diskFull: errorExportDiskFull.text
        case .writeFailed(let status): errorExportWrite.format(Int(status))
        case .moveFailed(let code): errorExportMove.format(Int(code))
        case .openFailed(let code): errorExportOpen.format(Int(code))
        case .packageUnavailable: errorExportPackage.text
        case .artworkMissing(let file): errorExportArtwork.format(file)
        case .chapterImageMissing(let chapter, let rate):
            errorExportChapterImage.format(chapter.name, timeDisplayText(chapter.position, rate: rate, playing: false))
        case .tooManyChapters(let count): errorExportChapters.format(count, maximumChapters)
        case .tagTooLarge: errorExportTag.text
        case .chaptersTooLong: errorExportChaptersTooLong.text
        case .cancelled: ""
        }
    }

    /// The text of a failed Export Transcript. The number from the panel names no transcript when
    /// an edit removed it while the panel showed.
    static func message(for error: TranscriptExportError) -> String {
        switch error {
        case .cues(.noTranscript), .cues(.unknownTranscript): errorTranscriptGone.text
        case .cues(.notLoaded(let number, let name)): transcriptNotLoaded.format(number, name)
        case .cues(.noCue): errorTranscriptEmpty.text
        case .cues(.noHeardWord): errorTranscriptUnheard.text
        case .write(let error): message(for: error)
        }
    }

    /// The text of an import error (decision 0040): it quotes the file and says what to do. The
    /// window shows no alert for a cancel, so `.cancelled` has no key.
    private static func message(for error: ImportError) -> String {
        switch error {
        case .notAudio(let file): errorImportNotAudio.format(file)
        case .notDownloaded(let file): errorImportNotDownloaded.format(file)
        case .tooManyChannels(let file, let channels): errorImportChannels.format(file, channels)
        case .space(let file, let needed, let free): errorImportSpace.format(file, bytes(needed), bytes(free))
        case .unreadable(let file, let code): errorImportUnreadable.format(file, Int(code))
        case .write(let file, .writeFailed(_, let code)), .write(let file, .readFailed(_, let code)),
            .write(let file, .segmentUnreadable(_, _, let code)):
            errorImportWrite.format(file, Int(code))
        case .session(let error): message(for: error, name: { $0.rawValue })
        case .cancelled: ""
        }
    }

    /// The text of a stop of playback that the user did not ask for.
    static func message(for stop: PlaybackStop) -> String {
        switch stop {
        case .outputChanged: transportStopOutputChanged.text
        case .outputUnavailable(let code): transportStopOutputUnavailable.format(code)
        case .packageUnavailable: transportStopPackageUnavailable.text
        case .noFreeDescriptor(let code): transportStopNoDescriptor.format(code)
        }
    }

    static func message(for error: SessionError, name: (TrackID) -> String) -> String {
        switch error {
        case .invalidText: return errorSessionName.text
        case .layoutMismatch(let track, _): return errorSessionLayout.format(name(track))
        case .trackInRecording(let track): return errorSessionTrackInTake.format(name(track))
        case .trackCount(let count): return errorSessionTrackCount.format(count)
        case .fillTooManyClips(let needed): return errorFillTooManyClips.format(needed, Session.fillClipLimit)
        // The window never makes these edits: they are bugs, not user errors.
        case .duplicateID, .unknownCapture, .unknownFile, .unknownTrack, .unknownClip, .unknownMarker,
            .captureInUse, .invalidCapture, .fileInUse, .fileIsSource, .invalidOrigin, .invalidRoute, .invalidPath,
            .frameOutOfRange,
            .markerURLTooLong,
            .takeOutOfRange, .clipOutsideFile, .overlap, .frameOutsideClip, .pointOutsideClip, .invalidRideGain,
            .fadeOutsideClip,
            .crossfadeOutsideFile,
            .crossfadeWithoutJoin, .crossfadeAtSeamlessJoin, .crossfadeAtEqualGains, .fadeAtCrossfade, .laneOutOfRange,
            .foreignFile, .emptyExcerpt,
            .otherSampleRate, .noWordOnTrack, .noTakeAudio,
            .wordOutsideFile, .nothingToCut, .chapterOutOfRange, .chapterImageNotKept, .nothingToHeal, .notStereo,
            .noJoin, .followOverlap, .pendingTake, .invalidPreset, .unknownPreset, .unknownBin, .unknownBinItem,
            .deessCornerTooHigh,
            .binIndexOutOfRange, .clipPastItemEnd, .unknownPassage, .invalidPassage, .linkedClip,
            .readingRefused,
            // The window keeps the prefilled name when a rename field is empty.
            .emptyName:
            return errorSessionOther.text
        case .unknownWord, .wordsNotTogether, .correctionCrossesBorder, .noRoomForWords:
            return correctionMessage(for: error)
        case .invalidPresetName: return errorPresetName.format(PresetName.maximumLength)
        case .presetNameTaken(let name): return errorPresetNameTaken.format(name)
        case .noRippleTrack: return errorRippleFollowOnly.text
        case .noMatch: return errorSessionMatchNone.text
        case .syncSameTrack: return errorSyncSameTrack.text
        case .noReferenceAudio: return errorSyncNoReference.text
        // The app clamps the default `within`, so only a clip longer than the cap gets here.
        case .syncSpanTooLong: return errorSyncTooLong.text
        // A transcript cut, a split (0053), and a clip render (0054) refuse it while a transcript did not load.
        case .transcriptNotLoaded: return errorTranscriptUnloaded.text
        case .noSpeechTrack: return errorDuckNoSpeechTrack.text
        case .noDuckedTrack: return errorDuckNoDuckedTrack.text
        case .trackInBothDuckLists(let track): return errorDuckBothLists.format(name(track))
        case .noSpeech(_, let threshold, _): return errorDuckNoSpeech.format(threshold)
        case .duckRangePastEnd: return errorDuckPastEnd.text
        }
    }

    static func message(for error: SessionFileError) -> String {
        switch error {
        case .unsupportedVersion: return errorFileNewer.text
        case .malformedXML, .invalidChannelCount, .missingAttribute, .invalidValue, .invalidSession:
            return errorFileUnreadable.text
        case .readFailed(let errno): return errorFileRead.format(Int(errno))
        case .writeFailed(_, let errno): return errorFileWrite.format(Int(errno))
        case .wouldNotReadBack: return errorFileInternal.text
        case .locked: return errorLocked.text
        case .packageMoved: return errorFileMoved.text
        case .exists: return errorFileExists.text
        case .unsafeItem(let item): return errorFileItem.format(item)
        case .unreadableItem(let item, let errno): return errorFileItemRead.format(item, Int(errno))
        }
    }
}
