#!/bin/bash
# Move each old finished run folder to the trash, and keep what no script can make again.
# Usage: scripts/old-runs.sh      (teardown-run.sh calls it as its last step; an argument is refused)
# It acts on .scratchpads/ of the main checkout of the working directory. A folder of runs/ is due
# when the `- Status:` of its run.md is done, dropped, or closed, and the last row of its
# decisions.tsv (with none, the time of run.md) is more than 28 days old. A due folder stays, with a
# line that says why, when:
#   an open run names it in a `- Needs: <folder name>` line of its run.md (a path to the folder works
#   too, and a line can have more names and other words),
#   it is or holds a git worktree, or a process other than git fsmonitor has a file of it open (lsof).
# A line whose first name was never a run folder stops the call before a move, with exit 1.
# Steps for each other due folder:
# 1. Recordings: each audio file that the app recorded (take<n>-<n>-<n> in Clips/ or Capture/ at any
#    depth of a package) gets a copy in corpus/app-takes/<run>/, with the timing files beside these
#    folders: Capture/*.sidecar, Capture/*.anchor, and session.xml. So does each audio or video file
#    whose file name stands in a .md or .tsv file at the top of the run folder. A file stays out when
#    the corpus has its bytes. For a take, the corpus must also have a session and the same sidecars
#    and anchors beside it. No copy overwrites a file with other bytes.
# 2. Holdouts: a new folder with the same name keeps eval*/keys.md, eval/scores.tsv,
#    eval/holdout-fails.txt, and the first row of decisions.tsv, because eval/run.sh,
#    check-eval-keys.sh, and check-governance.sh read them there. The status line of its run.md names
#    the archive, so it is never due again.
# 3. Text: each .md and .tsv file of 2 MB or less, and each other file of 200 KB or less with no NUL
#    byte, goes to archive/<run>.tar.xz. Folders that a script makes again stay out: .build, .git,
#    module caches, and the docs-* sets of an eval* folder. A file with the bytes of a file in the
#    history of main stays out too: in-git.txt has its object ID (git show <ID>).
# 4. The folder moves to trash/<today>/<run>/; teardown-run.sh empties the trash after 14 days. This
#    script deletes no run folder. An archive and a trash folder get -2, -3 when the name is taken.
# A failed step keeps the folder where it is, prints a line, and gives exit 1 at the end. The next
# call does the folder again. A second call at the same time prints a line and exits 0.
# scripts/old-runs.test.sh tests it.
set -euo pipefail
shopt -s nullglob
[[ $# -eq 0 ]] ||
    { echo "usage: scripts/old-runs.sh   (no argument; it moves each old finished run folder to the trash)" >&2; exit 2; }

common="$(git rev-parse --path-format=absolute --git-common-dir)"
scratch="$(dirname "$common")/.scratchpads"
[[ -d "$scratch/runs" ]] || exit 0
scratch="$(cd "$scratch" && pwd -P)"
runs="$scratch/runs" corpus="$scratch/corpus" archive="$scratch/archive" trash="$scratch/trash/$(date +%F)"
cutoff="$(date -v-28d +%F)"
mkdir -p "$corpus/app-takes" "$archive" "$trash"
[[ "$(stat -f %d "$runs")" == "$(stat -f %d "$trash")" ]] ||
    { echo "old-runs: runs/ and trash/ are on two volumes; nothing moves" >&2; exit 1; }

# The kernel frees this lock when the script and its last child end, also after a KILL.
exec 9> "$archive/.lock"
perl -MFcntl=:flock -e 'open(F, ">&=9") && flock(F, LOCK_EX | LOCK_NB) or exit 1' ||
    { echo "old-runs: another call runs now"; exit 0; }
blobs="$archive/main-blobs" # the object IDs of the history of main; step 3 makes it once for each call
rm -f "$blobs"
trap 'rm -f "$blobs"' EXIT

status() { # <folder>: the first word of its status, or nothing for a folder that step 2 made
    [[ ! -f "$1/run.md" ]] ||
        sed -n -e '/^- Status: .*(in archive\//d' -e 's/^- Status: *\([a-z]*\).*/\1/p' "$1/run.md" | head -n 1
}
last_day() {
    local day
    day="$(tail -n 1 "$1/decisions.tsv" 2>/dev/null | cut -c1-10)"
    [[ "$day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || day="$(stat -f %Sm -t %F "$1/run.md")"
    echo "$day"
}
free_name() { # <path> [<extension>]: the path, or the first of -2, -3 that is not taken
    local path="$1${2:-}" n=1
    while [[ -e "$path" ]]; do n=$((n + 1)); path="$1-$n${2:-}"; done
    echo "$path"
}

clone() { # <file in runs/> [<source>]: a copy in the corpus, which has the name .part until it is whole
    local to="$corpus/app-takes/${1#"$runs/"}"
    [[ ! -e "$to" ]] || cmp -s "$1" "$to" || { echo "old-runs: $to has other bytes than the file in runs/" >&2; return 1; }
    mkdir -p "${to%/*}" && /bin/cp -c "${2:-$1}" "$to.part" && mv -f "$to.part" "$to"
}
in_corpus() { # <file> <package, or nothing>; twin gets the corpus file with the same bytes, if any
    local same timing
    twin=""
    while IFS= read -r -d '' same; do
        twin="$same"
        [[ -n "$2" ]] || return 0
        # A probe copy of a corpus package can have an edited session, so only its place counts.
        [[ ! -f "$2/session.xml" || -f "${same%/*/*}/session.xml" ]] || continue
        for timing in "$2"/Capture/*.sidecar "$2"/Capture/*.anchor; do
            [[ ! -f "$timing" ]] || cmp -s "$timing" "${same%/*/*}/${timing#"$2/"}" || continue 2
        done
        return 0
    done < <(/usr/bin/find "$corpus" -type f -size "$(stat -f %z "$1")c" ! -name '*.part' -exec cmp -s "$1" {} \; -print0)
    return 1
}
keep_recordings() { # <run>: step 1; adds to the global kept
    local file package timing list="$archive/$1.list"
    /usr/bin/find -E "$runs/$1" -type d \( -name .build -o -name 'ModuleCache*' -o -name module-cache \) -prune \
        -o -type f -iregex '.*\.(wav|caf|flac|aiff?|m4a|mp3|f32|pcm|raw|opus|aac|ogg|mov|mp4|m4v)' -print0 > "$list" || return 1
    while IFS= read -r -d '' file; do
        package=""
        if [[ "$file" =~ ^(.*\.dirigible(/.*)?)/(Clips|Capture)/take[0-9]+-[0-9]+-[0-9]+\.[a-z0-9]+$ ]]; then
            package="${BASH_REMATCH[1]}"
        else
            grep -qF -- "${file##*/}" "$runs/$1"/*.md "$runs/$1"/*.tsv || continue
        fi
        ! in_corpus "$file" "$package" || continue
        [[ -z "$package" ]] || for timing in "$package"/Capture/*.sidecar "$package"/Capture/*.anchor "$package/session.xml"; do
            [[ ! -f "$timing" ]] || clone "$timing" || return 1
        done
        clone "$file" "$twin" || return 1 # a clone of the twin takes no space
        kept=$((kept + 1))
    done < "$list"
    rm -f "$list"
}
make_stub() { # <run> <archive file>: step 2, in .<run>.part until the folder has moved
    local file stub="$runs/.$1.part"
    for file in "$runs/$1"/eval*/keys.md "$runs/$1"/eval/scores.tsv "$runs/$1"/eval/holdout-fails.txt; do
        [[ -f "$file" ]] || continue
        file="${file#"$runs/$1/"}"
        mkdir -p "$stub/${file%/*}" && cp -p "$runs/$1/$file" "$stub/$file" || return 1
    done
    [[ -d "$stub" ]] || return 0
    printf -- '- Status: done (in archive/%s)\n' "${2##*/}" > "$stub/run.md" || return 1
    [[ ! -f "$runs/$1/decisions.tsv" ]] || head -n 2 "$runs/$1/decisions.tsv" > "$stub/decisions.tsv"
}
pack_text() { # <run> <archive file>: step 3
    [[ -f "$blobs" ]] || git rev-list --objects main | cut -c1-40 > "$blobs" || return 1
    (cd "$runs" && /usr/bin/find "./$1" -type d \( -name .build -o -name .git -o -iname '*module*cache*' -o -path '*/eval*/docs-*' \) -prune \
        -o -type f \( -size -204801c -o -size -2097153c \( -name '*.md' -o -name '*.tsv' \) \) -print0 |
        perl -MDigest::SHA=sha1_hex -e '
            my ($blobs, $list) = @ARGV;
            open(B, "<", $blobs) or die; my %main = map { chomp; ($_, 1) } <B>;
            open(L, ">", $list) or die; $/ = "\0";
            while (my $file = <STDIN>) {
                chomp $file; next if $file eq $list; open(F, "<:raw", $file) or die "$file: $!";
                my $text = do { local $/; <F> } // ""; next if $text =~ /\0/ && $file !~ /\.(md|tsv)$/;
                my $id = sha1_hex("blob " . length($text) . "\0" . $text);
                if ($main{$id}) { print L "$id $file\n" } else { print "$file\0" }
            }
            close(L) or die; print "$list\0"' "$blobs" "./$1/in-git.txt" |
        /usr/bin/tar -cJf "$archive/$1.part" --null -T -) && mv -f "$archive/$1.part" "$2"
}

# A call that stopped between the move and the last rename left its new folder.
for part in "$runs"/.*.part; do
    run="${part##*/.}" run="${run%.part}"
    if [[ -e "$runs/$run" ]]; then rm -rf "$part"; else mv "$part" "$runs/$run"; fi
done

known=$'\n' open=() # known leaves out the small folders of step 2
for dir in "$runs"/*/; do
    dir="${dir%/}" word="$(status "${dir%/}")"
    [[ -z "$word" && -e "$archive/${dir##*/}.tar.xz" ]] || known+="${dir##*/}"$'\n'
    [[ "$word" != open ]] || open+=("$dir")
done
needs=$'\n' unknown=""
for dir in ${open[@]+"${open[@]}"}; do
    while read -ra words; do
        first=1
        for name in ${words[@]+"${words[@]}"}; do
            name="${name%.}" name="${name%/}" name="${name##*/}"
            [[ "$name" == *[a-zA-Z0-9]* ]] || continue
            gone=("$archive/$name".tar.xz* "$scratch"/trash/????-??-??/"$name")
            if [[ "$known" == *$'\n'"$name"$'\n'* ]]; then
                needs+="$name"$'\n'
            elif [[ ${#gone[@]} -gt 0 ]]; then
                echo "old-runs: '$name' in a Needs line of ${dir##*/} pins nothing: that folder moved before"
            elif [[ -n "$first" ]]; then
                echo "old-runs: '$name' in a Needs line of ${dir##*/} is no run folder, so nothing moves" >&2
                unknown=1
            fi
            first=""
        done
    done < <(sed -n 's/^- Needs://p' "$dir/run.md" | tr '`,;:()[]"*' ' ')
done
[[ -z "$unknown" ]] || exit 1
trees="$(git worktree list --porcelain)"
# The watcher of git fsmonitor runs until its folder goes, so it pins nothing.
watchers="$(pgrep -f 'fsmonitor--daemon run' | sed 's/^/^/' | paste -sd , - || true)"
used="$(lsof -n -P ${watchers:+-p "$watchers"} -F n 2>/dev/null || true)"
[[ -n "$used" ]] || { echo "old-runs: lsof shows no open file, so nothing moves" >&2; exit 1; }

failed=0
for dir in "$runs"/*/; do
    dir="${dir%/}" run="${dir##*/}" kept=0
    [[ ! -L "$dir" && "$(status "$dir")" =~ ^(done|dropped|closed)$ && "$(last_day "$dir")" < "$cutoff" ]] || continue
    why=""
    if [[ "$needs" == *$'\n'"$run"$'\n'* ]]; then
        why="an open run needs it"
    elif [[ "$trees"$'\n' == *"worktree $dir"[/$'\n']* ]]; then
        why="a git worktree is in it"
    elif [[ "$used"$'\n' == *$'\n'"n$dir"[/$'\n']* ]]; then
        why="a process uses it"
    fi
    [[ -z "$why" ]] || { echo "old run stays: $run ($why)"; continue; }
    to="$(free_name "$trash/$run")" text="$(free_name "$archive/$run" .tar.xz)"
    if keep_recordings "$run" && make_stub "$run" "$text" && pack_text "$run" "$text" && mv "$dir" "$to"; then
        [[ ! -d "$runs/.$run.part" ]] || mv "$runs/.$run.part" "$dir"
        echo "old run: $run -> ${to#"$scratch/"} (recordings kept: $kept)"
    else
        echo "old run stays: $run (a step failed)" >&2
        failed=1
    fi
done
exit "$failed"
