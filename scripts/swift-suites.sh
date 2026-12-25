# The awk text that reads the suites of the Swift test files. scripts/test-filter.sh and
# scripts/check-changed.sh source this file, so both read the same parser.
# decl_awk: the awk function decl(line) returns the type name of a top-level struct, class, enum,
# actor, or extension line at column 0 (attributes and modifiers can come first) and sets kind.
# suite_awk prints each type with a @Test in a top-level block. A block runs from its declaration
# line to the next declaration line or a line that starts with }.
# With awk -v gated=skip, a @Test whose trait list holds a gate of any kind does not count, because
# test-filter.sh refuses a name whose tests all skip. A gate is a .enabled or .disabled trait call
# (`.enabled(if: ...)`, `.enabled { ... }`, `.disabled("x")`). The trait list runs from the "(" right
# after @Test, spaces allowed, to its matching ")", on the @Test line or on later lines. A @Test with
# no "(" there has no trait. The parser reads neither the function signature nor the body, so a gate
# in a test body, a signature parameter (`log: Log = .disabled`), or a @Suite trait does not count.
# Quoted strings and the text of a // comment count neither as a gate nor in the parenthesis count
# (`@Test("a (b")`).
# loose_awk prints the first @Test line that is in no top-level block: a test at the top level, or a
# suite whose lines are indented, inside #if. suite_awk gives no name for it.
# file_awk prints "D <type>" or "E <type>" for each declaration or extension line.
# skip_suites: the suites that test-filter.sh always skips (swift test --skip); make test-app and
# make test-dmg run them.
# scripts/check-changed.test.sh and scripts/test-filter.test.sh test it.
skip_suites='AppBundleTests DiskImageTests'
decl_awk='function decl(l,   n, w) {
    kind = ""
    if (!match(l, "^((@[A-Za-z_][A-Za-z0-9_]*(\\([^)]*\\))?|public|internal|private|fileprivate|final|open)[ \t]+)*(struct|class|enum|actor|extension)[ \t]+[A-Za-z_][A-Za-z0-9_.]*")) return ""
    n = split(substr(l, RSTART, RLENGTH), w, /[ \t]+/)
    kind = w[n - 1]
    return w[n]
}'
suite_awk='function bare(l) { gsub(/"([^"\\]|\\.)*"/, "", l); sub(/\/\/.*/, "", l); return l }
function scan(t,   i, c) {
    for (i = 1; i <= length(t); i++) {
        c = substr(t, i, 1)
        if (c == "(") depth++
        else if (c == ")") { depth--; if (depth == 0) return 1 }
        buf = buf c
    }
    buf = buf " "
    return 0
}
FNR == 1 { cur = ""; held = "" }
{
    inlist = held != ""
    if (inlist && scan(bare($0))) {
        if (buf !~ /\.(enabled|disabled)[ \t]*[({]/) suite[held] = 1
        held = ""
    }
    d = decl($0)
    if (d != "") cur = d
    if (!inlist && cur != "" && $0 !~ /^[ \t]*\/\// && $0 ~ /@Test([^A-Za-z0-9_]|$)/) {
        t = bare(substr($0, index($0, "@Test") + 5))
        if (gated != "skip" || t !~ /^[ \t]*\(/) suite[cur] = 1
        else {
            depth = 0; buf = ""
            if (!scan(t)) held = cur
            else if (buf !~ /\.(enabled|disabled)[ \t]*[({]/) suite[cur] = 1
        }
    }
    if (d != "" && $0 ~ /\{.*\}[ \t]*$/) cur = ""
    else if ($0 ~ /^\}/) cur = ""
}
END { for (s in suite) print s }'
loose_awk='{ d = decl($0); if (d != "") cur = d }
cur == "" && $0 !~ /^[ \t]*\/\// && $0 ~ /@Test([^A-Za-z0-9_]|$)/ { print; exit }
(d != "" && $0 ~ /\{.*\}[ \t]*$/) || $0 ~ /^\}/ { cur = "" }'
file_awk='{ d = decl($0); if (d != "") print (kind == "extension" ? "E " : "D ") d }'
