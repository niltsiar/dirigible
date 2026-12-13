# 0082. Second copy: a second-copy writer on its own queue for each device writer, and one copy package for each take

- Status: accepted
- Date: 2026-12-05
- Amends: 0004 (a second-copy writer for each device writer, and the drain order), 0012 (the copy package holds its own package lock), 0002 (the copy types in `Capture/` and `Studio/`)
- Amended: 2026-12-06, run `2026-12-06-ui-polish-release-8`. The Setting bullet gives each state of the pop-up its own help line, and a folder that is not there reads "<name> (not available)".
- Amended: 2026-12-07, run `2026-12-07-release-8-hardening`. **Faults**: a removed copy package or copy file gives `notAvailable` at the next 5 s flush, on every volume. A copy package in a Trash folder gives `notAvailable`, and a renamed copy package is followed: the outcome names its new path. **Stop**: each take keeps its copy state until its copy ends, and the copy of a late device writer is `unfinished`, but it still gets the records from before the stop. Quit asks while a copy writer of the app writes, also for an earlier take or a closed window, and Wait waits at most 10 s, then Quit asks again. During a Quit, Record starts no take. **Setting**: `dirigible record` prints the take lines and its exit code, then waits until the copy ends, with no time limit. The folder check runs on a queue of its own, so a hung disk holds no thread of the concurrency pool.

## Context

F124 asks for a second copy of each take on a second disk. A disk fault must not cost the session a frame, and the take must go on. The reference apps are in [the research file](../research/second-disk.md): REAPER writes a second copy live per track, and the Zoom F-series records on two cards and goes on with one when the other fails. No vendor source says what REAPER does when its second disk fails.

Constraints from this repo:

- The IOProc only copies into the ring (0004, 0013). It does no file I/O and takes no lock.
- `DeviceWriter` drains the ring every 50 ms on one serial queue. A write that blocks there fills the ring (10 s), and then the ring drops frames.
- `TrackSegments` holds the segment rules: checkpoints, the 5 s flush, the silence fill, and the 1 s reopen after a write error. A second copy must not have a second set of these rules.
- `Studio.open` recovers a package that has `<recording>` (0004), under the package lock (0012).

Probes of this run (`mirrorprobe` copies the writer shape: a 10 s ring, a 50 ms drain, one float32 CAF and sidecar for each of 4 mono tracks at 48 kHz, `F_FULLFSYNC` each 5 s, a reopen 1 s after a write error; Intel Mac, macOS 15, Swift 6.2.4):

- A copy write on the writer queue (design a): a 15 s hang of the copy disk dropped 257,536 session frames from the ring. On a disk image, the drain had a p99 of 45.1 ms and a maximum of 644 ms at a fill, against 3.6 ms and 184 ms with no copy.
- A copy on its own queue (design b): the same hang, a slow disk (60 ms for each write), a fill (APFS and exFAT), and a forced detach lost no session frame. A queue that takes one block for each drain fell behind at 60 ms for each write. A queue that takes every pending record in one batch kept up.
- A hang longer than the buffer (35 s, buffer 30 s) dropped only copy frames: 266,752 frames and a new copy segment. The session lost nothing.
- A fill: APFS gave ENOSPC at the flush, then at each reopen. exFAT gave status -40 and left one empty CAF that does not open. Each accepted copy frame read back. A forced detach gave -40 at the write and ENOENT at each reopen, and no call blocked. After a reattach, the image held each accepted frame.
- A byte copy of a growing CAF reads as a CAF with every whole frame. That makes design (c) possible, but a copier has nothing to copy when the session disk stops.
- Two CAF files that `AudioFile` writes with the same frames have the same bytes, also with another append grouping. So a copy that runs the same calls on its own `TrackSegments` has the same files as the session.
- With the copy hand-off before the session write: a 15 s hang of the copy disk lost no frame of either copy, and the hand-off had a p99 of 45.3 us. A 35 s hang dropped 266,752 copy frames and no session frame. A 15 s block of the drain itself (`--main-stall`) dropped 245,760 frames of the ring and of both copies, because both copies are fed by the drain.

## Decision

- **Writer.** Each `DeviceWriter` of a take that has a second-copy folder has one `SecondCopyWriter`. It runs a second `TrackSegments` on its own serial queue. `DeviceWriter.init` builds it with the arguments of its own `tracks` (device, tracks, `routesLastChannels`), the copy files, `log: .disabled`, and a report closure. The copy has the same segment rules as the session and no rule of its own.
- **Four calls.** `DeviceWriter+SecondCopy.swift` holds the only callers of `tracks.write`, `tracks.endSegment`, `tracks.use(channels:)`, and `tracks.use`. Each sends the call to the copy, then runs it on `tracks`.
- **Drain order.** The copy gets each record before the session write. So a write error of the session disk does not stop the copy. A hang of the session disk blocks the drain, so both copies lose the same frames. A buffer for each destination is later work.
- **Send.** `send(_:)` never blocks. The pending calls are a list behind one lock, with no I/O inside it. One job of the copy queue takes the whole list and writes it with one append for each file.
- **Buffer.** The list holds at most 30 s of device frames (`secondCopySeconds`) and at most 128 MiB of samples (`secondCopyBytes`). A `.write` past either bound is dropped for the copy only. The copy reports `tooSlow`, and the copy segment ends before the next kept `.write`. A control call (`endSegment`, `use`, `use(channels:)`) is never dropped, because a dropped `use` call leaves a stale latency in the copy headers. Only the copy queue reports `recording`.
- **Worst-case memory.** The byte bound is for each copy writer. So the worst case is the device count times 128 MiB for each take whose copy writers have not ended: 4 devices give 512 MiB for each take. A new take can start while the copy writers of the last take still hold their buffers.
- **Package.** The copy of take n is the package `<session name> take <n>.dirigible` in the folder. It holds the armed tracks of the take (IDs, names, layouts, routes), the `<recording>` element of the take, and `Capture/`. A name that exists gets ` 2` to ` 99`. The first segment open of any device of the take makes it (`SecondCopyPackage.captureFolder()`). A make step that fails is a write error of the copy with its errno. The retry runs only the steps that did not complete, in the same folder.
- **Lock.** The copy package takes its `.lock` at its make and holds it until the last of its copy writers ends. The `onEnd` of each copy writer calls `writerEnded()` on its copy queue, and the last call drops the lock. The stop never drops it. So `Studio.open` of the copy refuses with `locked` while a copy writer can still write, and `take finalize` exits 2.
- **Recovery.** The copy stays raw (CAF and sidecar files). An open of its package finalizes it with the recovery of 0004. The stop finalizes the session take only. The copy is not in the active-recordings list (0014).
- **Faults.** The take goes on. The copy state of each arm is `recording` or `stopped(<cause>)`. ENOENT, ENXIO, ENODEV, and the access denials EPERM and EACCES give `notAvailable`: the step and the Settings help line fit a disk that is away, a folder that moved or has a new name, and a refused access. ENOSPC and EDQUOT give `full`. Another status gives `writeFailed(status)`. A drop past the buffer gives `tooSlow`. A copy package, its `Capture/`, or a copy file that is removed during the take gives `notAvailable` at the next 5 s flush (the path check of 0004). The copy has this check on every volume, also where the session take has none (0014), because a false fault of the copy never touches the session files. The flush follows a renamed copy package through its lock: the copy writes into the new path, a new lock after a detach looks at the new path, and the outcome names the new path. The last copy writer reads the path once more before it drops the lock, so a rename after the last flush is in the outcome too. A followed path with a folder `.Trash` or `.Trashes` (Move to Trash) gives `notAvailable` at the next flush, and the outcome names the path before the move. When the package is put back, the next reopen records again. So a copy folder in a Trash folder gives `notAvailable` for each take. The shown state is a stopped arm over a recording one, and between stopped arms the order `notAvailable`, `full`, `writeFailed`, `tooSlow`. The outcome keeps the cause of the lowest rank that the take reported, so the row after the stop names the cause that the line during the take showed. Each change of an arm to stopped writes one `disk second-copy-stopped` journal line, also after the outcome.
- **Stop.** The stop finalizes the session take in its write-chain turn. Then a task waits for each copy writer until the stop deadline (`stopLimit`, 10 s from the call), outside that turn, so a new take does not wait. A late copy gives `incomplete(<package>, unfinished)`, and a later finish with no fault makes it `complete`. Each take keeps its copy state until its copy ends, also after a new take begins. So a fault of an earlier take goes to the journal and to the outcome line of that take, and never to the live state or the outcome of a later take. A device writer that misses the stop deadline gives `unfinished` for each of its arms. At the stop, its copy writer leaves the copy waits and the Quit count, but it still writes each record from before the stop that the device writer writes later. The device writer finishes its copy writer when it ends, so the copy package stays locked until then. Quit asks while a copy writer of the app writes: one count for the app, which each copy writer joins at the take start and leaves at its end or at that stop, in any take and any window, also a closed one. The question names no take. Wait keeps the Quit pending until the count is 0, at most 10 s, and then Quit asks again. Quit Now quits at once. From the Quit decision until a cancel, Record starts no take, because the reply of the Quit ends the app.
- **Setting.** Dirigible > Settings > Second copy: a pop-up with Off, the folder name, and Choose Folder.... Off at the first start. Off has its own help line. A folder that is not there, or a plain file at its path, reads "<name> (not available)" with a help line that says that takes are not copied. `AppDelegate` checks the folder each time Settings opens, at most one check of a folder at a time. The check runs on a dispatch queue of its own, so a hung disk holds no thread of the main actor or of the concurrency pool. A check of a new folder does not wait for a check of an old folder that hangs. The app stores the path in the defaults key `record.secondCopy.folder`, and the studio of each window gets it. `dirigible record --second-copy <folder>` is the command-line option (0011): a path that is not an existing folder exits 64, and a fault of the copy changes no exit code. After the take, the command prints the lines of the take. While a copy still writes, one stderr line then says that it waits with no time limit and gives the exit code of the command. The command waits until each copy writer ends, prints only the final copy outcome, and exits with that code. Ctrl-C ends the wait, and the session take is already final.

## Defaults and their Reverse

- One app folder for every session, Off at the first start. Reverse: a folder for each session, or a mode for each track as REAPER.
- One session package for each take. Reverse: raw `Capture/` files in a plain folder.
- A copy fault does not stop the take. Reverse: stop the take when the copy fails.
- A buffer of 30 s and 128 MiB for each copy writer. Reverse: a buffer of 10 s (the ring), or one shared byte budget for the take, which needs a lock that the writer queues share.
- The stop waits for the copy until the stop deadline. Reverse: no wait at the stop.
- The copy stays raw after the stop. Reverse: finalize the copy at the stop, which doubles the stop time and the disk use.
- A folder on the session disk is allowed. Reverse: warn about the same disk, or refuse the take.
- A low session disk still stops the take (0004 Disk and sleep), also with a healthy copy. Reverse: go on with the copy only, as the Zoom F-series does.
- A clean copy shows no row and no indicator. Reverse: a subtitle part with the copy disk.

## Consequences

- The copy adds 4 bytes for each sample and channel (the float32 CAF) on the copy disk. A copy on the session disk uses space of the session disk, and the record-time estimate does not count it yet.
- A disk image keeps its write cache, so the probes could not measure a real USB pull. It stays a manual check.
- A session-disk hang stops both copies. A buffer for each destination, as later work, removes this.
- A copy disk that stops answering can keep the process open after Quit Now, also after SIGKILL, until the disk answers again: the exit waits in the kernel for a copy writer thread in `F_FULLFSYNC`.
- The IOProc, the ring, and the input record do not change (0013).

## Alternatives considered

- **(a) A second `TrackSegments` on the same drain.** Rejected. A 15 s hang of the copy disk dropped 257,536 session frames, and each drain took longer.
- **(c) A copier that follows the growing session files.** Rejected. It has nothing to copy when the session disk stops, so the take loses the copy exactly when it is needed.
- **(d) A copy after finalize.** Rejected. A crash during the take leaves no copy.
- **A buffer for each destination.** Later work. It removes the session-disk hang case of the drain order.
