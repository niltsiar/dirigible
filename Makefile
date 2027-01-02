SWIFT_SOURCES := Package.swift Sources Tests

.PHONY: setup build app icon-preview test test-filter test-asan test-tsan test-slow test-slow-push footprint-tests check-slow-gates check-warnings check-sizes bench test-app dmg test-dmg test-hooks check-docs run lint format static check check-fast check-changed typecheck clean

setup:
	git config --local core.hooksPath .githooks

build:
	swift build

app:
	scripts/bundle.sh

# The icon only, with no Swift build: the flat renditions and the macOS 26 looks (decision 0026).
icon-preview:
	scripts/icon.sh --preview

# All tests but the app bundle and disk image tests, in shards at the same time after one build:
# read the header of scripts/test-shards.sh. Other swift test calls go through
# scripts/swift-test.sh, which fails a process that ends with exit 0 and no report line. Two
# scripts do not, and read their own result lines: scripts/bench.sh (its release run) and
# scripts/sanitize.sh (it runs scripts/test-helper.sh).
test:
	scripts/test-shards.sh

# Only the tests of FILTER (test or suite names with spaces between them), in up to three processes:
# the CLI tests in the second, the suites of scripts/string-swap.suites in the third. It fails when
# a name matches no test. READERS=<a>,<b> adds the suites of the tests that read a changed doc
# (scripts/check-changed.sh gives the word).
# WAIT_LIMIT=<seconds> is the hang bound of each wait in the tests (scripts/test-filter.sh): only a
# value on the make command line counts, so a WAIT_LIMIT in the environment does not reach it.
unexport WAIT_LIMIT
test-filter:
	$(if $(filter command line,$(origin WAIT_LIMIT)),WAIT_LIMIT='$(WAIT_LIMIT)' )scripts/test-filter.sh $(FILTER) $(subst $(comma), ,$(READERS))

# The tests of FILTER, slow tests too, under Address Sanitizer, in a debug build of its own
# (.build/asan, about 1.3 GB). `swift test --sanitize` does not run on this Mac: read the header
# of scripts/sanitize.sh.
test-asan:
	scripts/sanitize.sh address $(FILTER)

# The tests of FILTER under Thread Sanitizer (.build/tsan), with the LAME tables of
# scripts/tsan.supp suppressed. For the capture and listen suites, leave out StudioListenTests:
# it reaches Player, whose reports are an open item, so the run would always fail.
test-tsan:
	scripts/sanitize.sh thread $(FILTER)

# The gate of a slow test. The checks match the whole expression, so a comment that names the
# variable does not change the count. scripts/check-changed.sh repeats the expression: change both.
SLOW_GATE = environment["DIRIGIBLE_SLOW_TESTS"]
# The name of each slow test: the function after its gate. The argument holds more grep options.
slow_tests = $(shell grep -rhF -A1 $(1) '$(SLOW_GATE)' Tests | grep -oE 'func [A-Za-z0-9_]+' | cut -c6- | paste -sd'|' -)
SLOW_TESTS = $(call slow_tests)
# The bench files that the push skips: a fast test, or a slow test outside the list, holds each of
# their asserts, or PUSH_TRIGGER names the file (decision 0028). make test-slow still runs them. scripts/check-changed.sh reads
# this line: a changed file of the list adds PUSH_RUN=<names>, joined with commas, so
# test-slow-push also runs the slow tests of those files.
PUSH_SKIP = LoudnessExportBenchmark PeakyLoudnessExportBenchmark AutoLevelBenchmark LiveLoudnessBenchmark ExportBenchmark PeakComputeBenchmark LoudnessBenchmark InspectionBenchmark EditBenchmark NavigationKeyBenchmark LaneRenderBenchmark MouseEventBenchmark+CommandF FinalizeBenchmark MouseEventBenchmark MouseEventGainBenchmark MouseEventGroupBenchmark MouseEventCrossfadeBenchmark MouseEventRippleBenchmark MouseEventRollSlipBenchmark MouseEventRedrawBenchmark AutoscrollBenchmark FollowScrollBenchmark OverviewBenchmark HeaderDragBenchmark InspectorDragBenchmark LiveTakeBenchmark PlayTickBenchmark DropHighlightBenchmark SnapSearchBenchmark MouseEventSnapBenchmark ReadBenchmark WhisperEngineBenchmark TranscribeBenchmark MixReaderMatchBenchmark MixReaderMatchBenchmark+NoiseGate MouseEventDragModeBenchmark MouseEventMarqueeBenchmark SessionIndexBenchmark SessionIndexEditBenchmark SessionIndexEditBenchmark+Edits DebleedDriftBenchmark DebleedBenchmark DriftBenchmark SyncLagBenchmark SessionFileBenchmark ListenPushBenchmark ListenEQBenchmark NoiseGateBenchmark DeEssDetectorBenchmark
# One <benches>:<prefixes> word for each group, each list joined with commas. A push that changes a
# path with a prefix runs the benches of the word: the prefixes are the main sources that they measure.
# scripts/check-changed.sh reads this line.
PUSH_TRIGGER = MixReaderMatchBenchmark,MixReaderMatchBenchmark+NoiseGate:Sources/DirigibleAudio/Render/,Sources/DirigibleAudio/DSP/ MouseEventDragModeBenchmark,MouseEventMarqueeBenchmark:Sources/DirigibleTimeline/,Sources/DirigibleApp/Timeline/,Sources/DirigibleCore/Session+Shuffle,Sources/DirigibleCore/Session+Clips,Sources/DirigibleCore/OverlapMode SessionIndexBenchmark,SessionIndexEditBenchmark,SessionIndexEditBenchmark+Edits:Sources/DirigibleTimeline/SessionIndex,Sources/DirigibleApp/SessionIndex,Sources/DirigibleApp/SessionWindow+Index,Sources/DirigibleApp/Timeline/Timeline.swift DebleedDriftBenchmark,DebleedBenchmark:Sources/DirigibleAudio/DSP/,Sources/DirigibleAudio/Render/Debleed,Sources/DirigibleAudio/Render/EffectRender,Sources/DirigibleAudio/Render/ClipRenderPlan+Levels DriftBenchmark,SyncLagBenchmark:Sources/DirigibleAudio/DSP/,Sources/DirigibleAudio/Finalize/ClipConversion,Sources/DirigibleAudio/Studio/Studio+Sync,Sources/DirigibleCore/Drift,Sources/DirigibleCore/Session+Drift,Sources/DirigibleCore/Session+Sync SessionFileBenchmark:Sources/DirigibleCore/SessionWriter,Sources/DirigibleCore/SessionReader,Sources/DirigibleCore/SessionXML ListenPushBenchmark,ListenEQBenchmark,NoiseGateBenchmark,DeEssDetectorBenchmark:Sources/DirigibleAudio/Listen/,Sources/DirigibleAudio/DSP/
PUSH_RUN ?=
# PUSH_ONLY=<names>, joined with commas: test-slow-push runs the slow tests of these files only.
# scripts/check-changed.sh gives it for the changed files after a red check, and for the benches of
# PUSH_TRIGGER when nothing else asks for the slow tests.
PUSH_ONLY ?=
comma := ,
SLOW_FILES = $(basename $(notdir $(shell grep -rlF '$(SLOW_GATE)' Tests)))
PUSH_LEFT = $(if $(PUSH_ONLY),$(filter-out $(subst $(comma), ,$(PUSH_ONLY)),$(SLOW_FILES)),$(filter-out $(subst $(comma), ,$(PUSH_RUN)),$(PUSH_SKIP)))
PUSH_EXCLUDE = $(foreach n,$(PUSH_LEFT),--exclude='$(n).swift')
# peakFootprint() reads the peak footprint of the whole process, so an earlier slow test in the same
# process raises the value that a footprint assert reads. Each file that uses it runs its slow tests
# in a process of its own, after one process for the other slow tests. The selector reads the text
# of the files: a test that reads the peak calls peakFootprint() in its own file.
FOOTPRINT_FILES = $(notdir $(shell grep -rlF 'peakFootprint()' Tests))
quoted = $(if $(1),'$(1)')
# The slow tests of all FOOTPRINT_FILES. With no file, grep would read all of Tests/ and skip every test.
footprint_tests = $(if $(FOOTPRINT_FILES),$(call slow_tests,$(foreach f,$(FOOTPRINT_FILES),--include='$(f)') $(1)))
# The names of footprint_tests, one per line. scripts/run-checks.sh reruns each red name of the list
# in its own process.
footprint-tests:
	@echo '$(footprint_tests)' | tr '|' '\n' | awk NF

# $(1): the grep options of slow_tests. The recipe runs all processes, then exits with the first
# nonzero status, or with 75 or 124 when a call gave it. A direct call outside the lock reads those
# two: run the same command again. The push check holds the lock and sets no wait limit, so
# scripts/run-checks.sh gets neither from these recipes.
slow_run = code=0; \
	DIRIGIBLE_SLOW_TESTS=1 scripts/swift-test.sh --no-parallel --skip AppBundleTests \
		$(if $(call footprint_tests,$(1)),--skip $(call quoted,$(call footprint_tests,$(1)))) \
		--filter '$(call slow_tests,$(1))' || code=$$?; \
	for names in $(foreach f,$(FOOTPRINT_FILES),$(call quoted,$(call slow_tests,--include='$(f)' $(1)))); do \
		DIRIGIBLE_SLOW_TESTS=1 scripts/swift-test.sh --no-parallel --skip AppBundleTests --filter "$$names" \
			|| { s=$$?; case $$s in 75|124) code=$$s ;; *) [ $$code -ne 0 ] || code=$$s ;; esac; }; \
	done; exit $$code

# The slow tests only. They run in their own process: their disk and CPU load makes the timed
# tests fail when both run in one process. Before the push, `make check-changed BASE=<ref>`
# runs `check` first, so the other tests do not run twice. They run one at a time, so the
# benchmarks do not measure the load of the other slow tests. A pass writes the date of today,
# so scripts/check-changed.sh adds test-slow-push to a push only once a day (decision 0028).
test-slow: check-slow-gates
	$(call slow_run)
	date +%F > "$$(git rev-parse --git-common-dir)/dirigible-slow-date"

# The slow tests of the push: test-slow with no test of a PUSH_SKIP file outside PUSH_RUN. With
# PUSH_ONLY, the other slow tests do not run, so a pass writes no date. An empty list of tests would
# give swift test a filter that matches each test.
test-slow-push: check-slow-gates
	$(if $(PUSH_ONLY),$(if $(call slow_tests,$(PUSH_EXCLUDE)),,@echo "test-slow-push: PUSH_ONLY=$(PUSH_ONLY) names no file with a slow test" >&2; exit 1))
	$(call slow_run,$(PUSH_EXCLUDE))
	$(if $(PUSH_ONLY),,date +%F > "$$(git rev-parse --git-common-dir)/dirigible-slow-date")

# The slow tests that match FILTER in an optimized build, for a budget that holds only with -O.
# `swift test -c release` runs the @main of the app, not the tests: scripts/bench.sh removes it.
bench:
	scripts/bench.sh '$(FILTER)'

# Each slow-test gate has its func on the next line, so SLOW_TESTS finds every slow test.
# make check runs this grep, because make check does not run the slow tests. Each PUSH_SKIP name
# is a bench file under Tests/: its name has Benchmark. Each PUSH_TRIGGER word has a bench of
# PUSH_SKIP and a prefix, and each prefix starts a path. No test waits with a raw .wait(timeout:
# outside the files of scripts/check-waits.allow: a hold of product work goes through Gate. No clip
# path or open sink in Sources/ passes outside scripts/check-clip-paths.allow: a clip reader opens
# the name of poolFileName. scripts/check-test-temp.sh fails a test that makes a fixture folder
# outside TestTemp.root. scripts/check-string-swap.sh fails a withStrings call in a suite that
# scripts/string-swap.suites does not name. Each gate runs also after a red one. The pre-commit
# hook runs the target when a path that a gate reads changes: a new input needs its path there.
check-slow-gates:
	@red=0; \
	for g in check-waits check-clip-paths check-test-temp check-string-swap; do scripts/$$g.sh || red=1; done; \
	for n in $(PUSH_SKIP); do test -n "$$(find Tests -name "$$n.swift" 2>/dev/null)" \
		|| { echo "check-slow-gates: PUSH_SKIP names $$n, which has no file under Tests/"; red=1; }; \
		case $$n in *Benchmark*) ;; *) echo "check-slow-gates: PUSH_SKIP names $$n, which is not a Benchmark file"; red=1;; esac; done; \
	for w in $(PUSH_TRIGGER); do \
		case $$w in ?*:?*) ;; *) echo "check-slow-gates: the PUSH_TRIGGER word $$w needs a bench and a prefix"; red=1; continue;; esac; \
		for n in $$(echo "$${w%%:*}" | tr , ' '); do case " $(PUSH_SKIP) " in *" $$n "*) ;; \
			*) echo "check-slow-gates: PUSH_TRIGGER names $$n, which is not in PUSH_SKIP"; red=1;; esac; done; \
		for p in $$(echo "$${w#*:}" | tr , ' '); do ls -d "$$p"* >/dev/null 2>&1 \
			|| { echo "check-slow-gates: PUSH_TRIGGER names $$p, which starts no path"; red=1; }; done; done; \
	test "$$(echo '$(SLOW_TESTS)' | tr '|' '\n' | grep -c .)" -eq "$$(grep -rF '$(SLOW_GATE)' Tests | wc -l | tr -d ' ')" \
		|| { echo "check-slow-gates: put the func of each slow test on the line after its gate"; red=1; }; \
	exit $$red

test-app: app
	DIRIGIBLE_APP="$(CURDIR)/build/Dirigible.app" scripts/swift-test.sh --filter AppBundleTests

# The DMG app is a second bundle with the ad-hoc signature, so build/Dirigible.app keeps
# the signature of SIGN_IDENTITY.
dmg:
	SIGN_IDENTITY=- scripts/bundle.sh build/dmg-app/Dirigible.app
	scripts/dmg.sh

test-dmg: dmg
	scripts/test-dmg.sh

# Each hook and script test. scripts/test-hooks.sh runs them and reuses a pass with the same input
# key: read its header. It writes a pass stamp only for this whole list.
# Order: git-guardrails, then the others by their seconds in the last pass log, the longest first.
HOOK_TESTS = \
	.claude/hooks/git-guardrails.test.sh \
	scripts/land.test.sh \
	scripts/check-governance.test.sh \
	scripts/check-changed.test.sh \
	scripts/check-plan.test.sh \
	scripts/test-hooks.test.sh \
	.claude/skills/deliver/scripts/run-files.test.sh \
	scripts/with-lock.test.sh \
	scripts/bench.test.sh \
	scripts/check-docs.test.sh \
	scripts/test-shards.test.sh \
	scripts/verify-copy.test.sh \
	scripts/test-filter.test.sh \
	scripts/check-waits.test.sh \
	scripts/teardown-run.test.sh \
	scripts/wiki.test.sh \
	scripts/eval/agent-tasks.test.sh \
	scripts/evals-for.test.sh \
	scripts/detach.test.sh \
	scripts/ram-temp.test.sh \
	scripts/bench-pairs.test.sh \
	scripts/run-checks.test.sh \
	.claude/skills/deliver/scripts/mutate.test.sh \
	scripts/check-eval-keys.test.sh \
	scripts/test-stress.test.sh \
	scripts/old-runs.test.sh \
	scripts/tag-release.test.sh \
	scripts/icon.test.sh \
	.claude/skills/reflect/scripts/cost.test.sh \
	scripts/at-commit.test.sh \
	scripts/check-stamp.test.sh \
	.claude/skills/interrogate/scripts/free-lens-reads.test.sh \
	scripts/guide-html.test.sh \
	.claude/skills/deliver/scripts/mutation-pass.test.sh \
	scripts/flake-monitor/loop.test.sh \
	scripts/hid.test.sh \
	scripts/ax.test.sh \
	scripts/check-docs-drift.test.sh \
	scripts/bundle.test.sh \
	scripts/check-test-temp.test.sh \
	scripts/eval/run.test.sh \
	.claude/skills/reflect/scripts/seen.test.sh \
	scripts/sanitize.test.sh \
	scripts/workflow-words.test.sh \
	scripts/check-clip-paths.test.sh \
	scripts/flake-stats.test.sh \
	scripts/probe.test.sh \
	scripts/screenshot.test.sh \
	scripts/sweep-test-temp.test.sh \
	scripts/check-async-frames.test.sh \
	.claude/workflows/review-panel.test.sh \
	scripts/pr-terms.test.sh \
	scripts/check-string-swap.test.sh \
	scripts/test-helper.test.sh \
	scripts/typecheck.test.sh \
	scripts/proof-steps.test.sh \
	scripts/red-log.test.sh \
	.claude/hooks/skill-guard.test.sh \
	.claude/skills/deliver/scripts/usage-mode.test.sh \
	.claude/skills/ui-audit/scripts/text-tells.test.sh \
	scripts/fetch-whisper-test-model.test.sh \
	scripts/provider-limit.test.sh \
	scripts/trace-top.test.sh \
	scripts/flake-monitor/sample-threads.test.sh \
	scripts/screenshots.test.sh

test-hooks:
	scripts/test-hooks.sh $(HOOK_TESTS)

check-docs:
	scripts/check-docs.sh

# Type-checks the changed modules with no build: read the header of scripts/typecheck.py. It takes
# no lock itself: WITH_LOCK_NO_CAP=1 scripts/with-lock.sh make typecheck.
typecheck:
	python3 scripts/typecheck.py

# Each target of the package treats warnings as errors, with no exception (Package.swift).
check-warnings:
	scripts/check-warnings.test.sh
	scripts/check-warnings.sh

# No Swift file under Sources/ or Tests/ is over 400 lines without an entry in
# scripts/check-sizes.allow (CODING_STANDARDS.md, Files).
check-sizes:
	scripts/check-sizes.test.sh
	scripts/check-sizes.sh

# Stop only the app of this tree, by its executable path: the verify copy and the test fakes
# are also named Dirigible.
run: app
	pkill -f "^$(CURDIR)/build/Dirigible.app/Contents/MacOS/Dirigible" || true
	open build/Dirigible.app

lint:
	swift format lint --strict --recursive $(SWIFT_SOURCES)

format:
	swift format format --in-place --recursive $(SWIFT_SOURCES)

# The gates with no Swift test. scripts/run-checks.sh runs them first with make static, so a red
# gate stops check, check-fast, or static before the Swift targets (decision 0028).
STATIC_GATES := lint check-docs check-slow-gates check-warnings check-sizes
static: $(STATIC_GATES)

check: $(STATIC_GATES) test test-hooks test-app

# The checks with no Swift test: for a change to scripts, hooks, or workflows. A local run: make check-changed.
check-fast: $(STATIC_GATES) test-hooks

# Runs the targets that scripts/check-changed.sh picks for the changed paths (decision 0028).
# With BASE, the targets before the push. With FILTER and no BASE, test-filter in place of test.
# It fails closed: a script error or a missing targets line exits nonzero. An empty make goal
# would run the default goal setup, so the recipe never calls $(MAKE) with no target.
# The first line names the commit, the tree state, the base commit, and the targets (cost.sh of
# reflect reads it). After a pass with BASE, scripts/check-stamp.sh appends the pass stamp that
# land.sh reuses, when the tree stayed clean. This recipe is the only writer of the stamp.
# Before Swift tests, scripts/run-checks.sh waits for a normal load (check-changed.sh --wait-load).
# scripts/run-checks.sh runs the targets with -k and reruns only the failed Swift tests of a red
# test or test-slow-push target, 1 time at most with risk: yes. A pass on a rerun writes the stamp.
# A PUSH_RUN=<names> or PUSH_ONLY=<names> word of the targets line goes to make as a variable of test-slow-push. A
# READERS=<names> word goes to make as a variable of test-filter; this recipe appends only FILTER.
# The recipe keeps the status of run-checks.sh: its 75 (a lock wait over its limit) gives the make
# line "Error 75", which scripts/with-lock.sh turns into its own exit 75.
BASE ?=
FILTER ?=
check-changed:
	@head="$$(git rev-parse HEAD)" || exit 1; \
	tree=clean; if [ -n "$$(git status --porcelain)" ]; then tree=dirty; fi; \
	out="$$(FILTER='$(FILTER)' scripts/check-changed.sh $(BASE))" || exit 1; \
	targets="$$(printf '%s\n' "$$out" | sed -n 's/^targets: //p')"; \
	if [ -z "$$targets" ]; then echo "check-changed: no targets line" >&2; exit 1; fi; \
	base=none; if [ -n '$(BASE)' ]; then base="$$(git rev-parse --verify '$(BASE)^{commit}')" || exit 1; fi; \
	echo "check-changed: commit $$head tree $$tree base $$base targets $$targets"; \
	printf '%s\n' "$$out"; \
	if [ "$$targets" = none ]; then exit 0; fi; \
	risk="$$(printf '%s\n' "$$out" | sed -n 's/^risk: //p')"; \
	MAKE='$(MAKE)' CHECK_RISK="$$risk" scripts/run-checks.sh $$targets FILTER='$(FILTER)' || exit $$?; \
	if [ -n '$(BASE)' ]; then scripts/check-stamp.sh write "$$head" "$$tree" "$$base" $$targets; fi

clean:
	rm -rf .build build
