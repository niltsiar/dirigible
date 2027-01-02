# Dirigible

Dirigible records and edits podcasts. A session holds tracks, clips of audio files, markers, transcripts, bins, and export presets.

## Language

### Takes

**Passage**:
A range of one track that was recorded more than once. The session keeps each of its readings (decision 0090).
_Avoid_: region, segment

**Reading**:
One recording of a passage, with a number that counts from 1. One reading plays, and the session keeps the others (decision 0090).
_Avoid_: version, alternative, take (a take can record on several tracks, and each track gets its own reading)

### Transcripts

**Transcript**:
The words of an imported Whisper JSON, Podcasting 2.0 JSON, WebVTT, or SRT file, or of a transcription in the app, with a number that the session gives and a name (decision 0055).
_Avoid_: captions, subtitles

**Transcript file**:
The file in `Transcripts/` that holds the words of a transcript. Its name is a UUID that changes with each change of the words, so a file never changes after its first write (decision 0055).
_Avoid_: sidecar, words file

**Word**:
One unit of a transcript, with a number that never changes and a frame range in each audio file that holds its audio.
_Avoid_: token, segment

**Occurrence**:
One place of a word on the timeline: the word under one clip. A duplicated clip shows its words as two occurrences.
_Avoid_: instance, hit

**Correction**:
A change of the text of words that are next to each other on one track. The audio stays (decision 0055). A correction of all places does this for each place of a phrase, in one edit.
_Avoid_: text edit, replacement

**Subtitle file**:
The SRT, WebVTT, or Podcasting 2.0 JSON file that a transcript export writes, of one or more transcripts. It has subtitles, not cues: a subtitle can join several words.
_Avoid_: captions file

**Speaker**:
The name of the track that a word is on. Two tracks with one name are one speaker. An import does not keep the names of the speakers in a Podcasting 2.0 JSON file.
_Avoid_: person, talker

**Reply**:
Less than 1 s of speech that starts inside a speech of another track. The Transcript tab shows it as an indented line with its speaker and time, and the other speech goes on under it with no new header.
_Avoid_: backchannel, interjection

**Cue**:
One timed text unit of an imported WebVTT or SRT file, of a Podcasting 2.0 JSON file with a phrase in at least half of its segments, or of a Whisper JSON segment that has no word times. It has no word times of its own. A cue shows under the clip that holds its middle. A `transcript cut` of a cue removes the whole cue. A cut by time range shortens a cue when its middle stays, and removes it when its middle goes.
_Avoid_: caption
