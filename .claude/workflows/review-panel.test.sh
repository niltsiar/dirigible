#!/bin/bash
# Run the lens selection of review-panel.js with real args and stub agents: the default lenses and
# maxRounds of each target, the convergence prompt of each round after round 1, an explicit lens
# list, a named lens outside its gates, an unknown key, an empty selection, a paths scope with no
# changed file, paths at a plan gate (ignored, with a log line), the read limits of the lens and
# skeptic prompts, and the absolute run paths of a worktree call. Check that only warning and critical
# findings go to a skeptic, that the skeptic is the typed agent of .claude/agents/skeptic.md with a
# fallback of the model and effort of that file, the fallback for an agent file that a worktree diff
# changes, the lens effort of each risk and round, and that the result lists the nits of each lens
# under `nits`, and that each finding has a required weight (demonstrated, read, or enumerated) in the
# lens schema and in the skeptic list. Check that a refutation drops a finding only with a ground, a
# source, and, for the ground settled, a line of the settled list. Check that .claude/skills/interrogate/scripts/panel-read.py
# prints the raw result of a run in each file shape, with exit 1 for a missing lens, exit 3 for a run
# that wrote no result, and exit 2 for a fault of the shape. Run by `make test-hooks`.
set -euo pipefail
PANEL="$(cd "$(dirname "$0")" && pwd)/review-panel.js" exec node - <<'JS'
const src = require('fs').readFileSync(process.env.PANEL, 'utf8').replace(/^export const meta/m, 'const meta')
const AsyncFunction = (async () => {}).constructor
const FIVE = ['context-engineering', 'prompt-engineering', 'harness-engineering', 'eval-engineering', 'compound-engineering']
const PATHS = ['AGENTS.md', '.claude/skills', '.claude/agents', 'docs/workflow']
let failures = 0
const fail = msg => { console.log(`FAIL: ${msg}`); failures++ }
let agentCalls = 0

// The stub agent returns the file list for the diff scope step (label 'scope'), the findings of
// `found[lens]` (none by default) with one checked entry for each lens, and a skeptic verdict that
// upholds each finding, except the findings at the indexes of `refuted` (reason "stub"), which get the
// fields of `refutation`. The stub
// pipeline passes the lens to each stage. `raw` is the result object that the workflow returns.
async function run(args, files = ['a.sh'], found = {}, typedFails = false, refuted = [], refutation = { ground: 'handled', settledLine: '', source: 'a.sh:1' }) {
  const prompts = [], labels = [], options = [], logs = []
  const agent = async (prompt, opts) => {
    agentCalls++
    prompts.push(prompt)
    labels.push(opts.label)
    options.push(opts)
    if (opts.label === 'scope') return { files }
    if (typedFails && opts.agentType) throw new Error('no agent type')
    if (opts.label.startsWith('verify:')) return { verdicts: [0, 1, 2].map(index => ({ index, upheld: !refuted.includes(index), reason: 'stub', ...(refuted.includes(index) ? refutation : { ground: 'none', settledLine: '', source: '' }) })) }
    return { findings: found[opts.label.slice('review:'.length)] || [], checked: ['stub'] }
  }
  const pipeline = (items, ...stages) => Promise.all(items.map(async item => {
    let r = item
    for (const stage of stages) r = await stage(r, item)
    return r
  }))
  const result = await new AsyncFunction('args', 'log', 'agent', 'pipeline', src)(args, m => logs.push(m), agent, pipeline)
  return { keys: result.panel.map(p => p.lens), missing: result.missing, prompts, labels, options, logs, panel: result.panel, maxRounds: result.maxRounds, raw: result }
}

// The model and effort lines of the frontmatter of an agent file.
const front = name => {
  const head = require('fs').readFileSync(require('path').join(require('path').dirname(process.env.PANEL), `../agents/${name}.md`), 'utf8').split('---')[1]
  return Object.fromEntries(['model', 'effort'].map(k => [k, (head.match(new RegExp(`^${k}: (.+)$`, 'm')) || [])[1]]))
}
// The effort option of each review call of a run.
const efforts = got => got.labels.map((l, i) => [l, got.options[i].effort]).filter(([l]) => l.startsWith('review:'))

const finding = (severity, title, weight = 'read') => ({ severity, title, weight, location: 'a.sh:1', failure: 'f', evidence: 'e' })
const titles = list => JSON.stringify((list || []).map(f => f.title))

// Only warning and critical findings go to the skeptic of a lens; nits go to `nits`.
async function expectNits(name, found, want) {
  try {
    const got = await run({ target: 'diff', lenses: ['premortem'] }, ['a.sh'], { premortem: found })
    const lens = got.panel[0] || {}
    const verify = got.prompts.filter((p, i) => got.labels[i] === 'verify:premortem')
    if (verify.length !== (want.verify ? 1 : 0)) fail(`${name}: ${verify.length} verify:premortem calls, want ${want.verify ? 1 : 0}`)
    for (const t of want.sent || []) if (!verify.some(p => p.includes(t))) fail(`${name}: the skeptic did not get ${t}`)
    for (const t of want.nits) if (verify.some(p => p.includes(t))) fail(`${name}: the skeptic got the nit ${t}`)
    if (titles(lens.nits) !== JSON.stringify(want.nits)) fail(`${name}: nits ${titles(lens.nits)}, want ${JSON.stringify(want.nits)}`)
    if (titles(lens.survived) !== JSON.stringify(want.sent || [])) fail(`${name}: survived ${titles(lens.survived)}, want ${JSON.stringify(want.sent || [])}`)
    if (lens.raised !== found.length) fail(`${name}: raised ${lens.raised}, want ${found.length}`)
  } catch (error) {
    fail(`${name}: threw ${error.message}`)
  }
}

async function expectKeys(name, args, keys, missing = [], files = ['a.sh']) {
  try {
    const got = await run(args, files)
    if (JSON.stringify(got.keys) !== JSON.stringify(keys)) fail(`${name}: keys ${JSON.stringify(got.keys)}, want ${JSON.stringify(keys)}`)
    if (JSON.stringify(got.missing) !== JSON.stringify(missing)) fail(`${name}: missing ${JSON.stringify(got.missing)}, want ${JSON.stringify(missing)}`)
    return got
  } catch (error) {
    fail(`${name}: threw ${error.message}`)
  }
}

async function expectThrow(name, args, pattern, files = ['a.sh']) {
  try {
    await run(args, files)
    fail(`${name}: did not throw`)
  } catch (error) {
    if (!pattern.test(error.message)) fail(`${name}: threw [${error.message}], want ${pattern}`)
  }
}

;(async () => {
  const scoped = await expectKeys('five lenses on a skills diff', { target: 'diff', lenses: FIVE, paths: PATHS }, FIVE, [], ['AGENTS.md'])
  if (scoped && !scoped.prompts.some(p => p.includes(`git diff --stat main...HEAD -- ${PATHS.join(' ')}`))) fail('five lenses on a skills diff: no reviewer prompt has the paths scope')
  // The code gate runs the code-review skill in place of the code-quality lens (interrogate Step
  // 3), so code-quality runs only by name.
  await expectKeys('default diff lenses', { target: 'diff' }, ['premortem', 'devils-advocate', 'architecture'])
  await expectKeys('code-quality by name at the diff gate', { target: 'diff', lenses: ['code-quality'] }, ['code-quality'])
  // A worktree arg: each git command of the scope, reviewer, and skeptic prompts runs with -C, and
  // each prompt names the tree for file reads. The main checkout has an empty diff for a branch
  // that lives in a worktree.
  try {
    const got = await run({ target: 'diff', lenses: ['premortem'], paths: ['a.sh'], worktree: '/abs/wt' }, ['a.sh'], { premortem: [finding('warning', 'warn one')] })
    for (const label of ['scope', 'review:premortem', 'verify:premortem']) {
      const prompt = got.prompts[got.labels.indexOf(label)]
      if (!prompt) { fail(`worktree: no ${label} prompt`); continue }
      if (!prompt.includes('`git -C /abs/wt diff')) fail(`worktree: the ${label} prompt has no git -C /abs/wt diff`)
      if (/`git diff/.test(prompt)) fail(`worktree: the ${label} prompt has a git diff with no -C`)
      if (!prompt.includes('read each tracked file there')) fail(`worktree: the ${label} prompt does not name the tree for file reads`)
    }
  } catch (error) {
    fail(`worktree: threw ${error.message}`)
  }
  // The fallback of a failed typed agent reads the agent file of the worktree.
  try {
    const got = await run({ target: 'diff', lenses: ['premortem'], worktree: '/abs/wt' }, ['a.sh'], {}, true)
    if (!got.prompts.some(p => p.startsWith('Read /abs/wt/.claude/agents/premortem.md'))) fail('worktree fallback: no read of the worktree agent file')
  } catch (error) {
    fail(`worktree fallback: threw ${error.message}`)
  }
  // A typed call runs the agent file of the session checkout. When the diff of a worktree changes
  // an agent file, its lens or skeptic runs as the fallback that reads the worktree file, with the
  // model and effort of that file. An unchanged file, or a diff with no worktree, stays typed.
  try {
    const changed = ['.claude/agents/premortem.md', '.claude/agents/skeptic.md']
    const got = await run({ target: 'diff', lenses: ['premortem', 'devils-advocate'], worktree: '/abs/wt' }, changed, { premortem: [finding('warning', 'warn one')] })
    for (const [label, name] of [['review:premortem', 'premortem'], ['verify:premortem', 'skeptic']]) {
      const i = got.labels.indexOf(label)
      if (got.options[i]?.agentType || !(got.prompts[i] || '').startsWith(`Read /abs/wt/.claude/agents/${name}.md`)) fail(`changed agent file: ${label} is not the fallback of the worktree ${name}.md`)
      for (const [key, want] of Object.entries(front(name))) if (got.options[i]?.[key] !== want) fail(`changed agent file: ${label} ${key} ${got.options[i]?.[key]}, want ${want} of ${name}.md`)
      if (!got.logs.some(m => m.startsWith(`${label}: the diff changes /abs/wt/.claude/agents/${name}.md`))) fail(`changed agent file: no log line of the fallback of ${label}`)
    }
    if (got.options[got.labels.indexOf('review:devils-advocate')]?.agentType !== 'devils-advocate') fail('changed agent file: a lens with an unchanged agent file is not typed')
    const here = await run({ target: 'diff', lenses: ['premortem'] }, changed)
    if (here.options[here.labels.indexOf('review:premortem')]?.agentType !== 'premortem') fail('changed agent file with no worktree: the lens is not typed')
  } catch (error) {
    fail(`changed agent file: threw ${error.message}`)
  }
  // The skeptic is a typed agent: its contract is in its agent file, not in the prompt. Its
  // fallback reads the worktree agent file and runs with the model and effort of that file.
  try {
    const one = [finding('warning', 'warn one')]
    const typed = await run({ target: 'diff', lenses: ['premortem'] }, ['a.sh'], { premortem: one })
    const i = typed.labels.indexOf('verify:premortem')
    if (typed.options[i]?.agentType !== 'skeptic') fail(`skeptic: agentType ${typed.options[i]?.agentType}, want skeptic`)
    if ((typed.prompts[i] || '').includes('A finding is upheld only when')) fail('skeptic: the prompt repeats the contract of skeptic.md')
    const fallback = await run({ target: 'diff', lenses: ['premortem'], worktree: '/abs/wt' }, ['a.sh'], { premortem: one }, true)
    const j = fallback.labels.lastIndexOf('verify:premortem')
    if (!(fallback.prompts[j] || '').startsWith('Read /abs/wt/.claude/agents/skeptic.md')) fail('skeptic fallback: no read of the worktree agent file')
    const want = front('skeptic')
    for (const key of ['model', 'effort']) {
      if (!want[key] || fallback.options[j]?.[key] !== want[key]) fail(`skeptic fallback: ${key} ${fallback.options[j]?.[key]}, want ${want[key]} of skeptic.md`)
    }
    const risky = await run({ target: 'diff', lenses: ['premortem'], risk: 'yes' }, ['a.sh'], { premortem: one })
    const k = risky.labels.indexOf('verify:premortem')
    if (risky.options[k]?.effort !== undefined) fail(`skeptic at risk yes: effort ${risky.options[k]?.effort}, want none (skeptic.md sets it)`)
  } catch (error) {
    fail(`skeptic: threw ${error.message}`)
  }
  // Lens effort: risk yes gives high, a convergence round gives medium at each risk, and round 1
  // with no risk passes none, so the agent file sets it. Each review call logs its lens and effort.
  const ALL = ['premortem', 'devils-advocate', 'architecture', 'code-quality', ...FIVE]
  const cases = [
    ['risk yes', { target: 'diff', lenses: ALL, risk: 'yes' }, 'high'],
    ['a convergence round with risk yes', { target: 'plan', round: 2, prior: ['x'], risk: 'yes' }, 'medium'],
    ['round 1 with no risk', { target: 'diff', lenses: ALL }, undefined],
    ['round 1 with risk no', { target: 'diff', lenses: ALL, risk: 'no' }, undefined],
  ]
  for (const [name, args, want] of cases) {
    try {
      const got = await run(args)
      const calls = efforts(got)
      if (!calls.length) fail(`${name}: no review call`)
      for (const [label, effort] of calls) if (effort !== want) fail(`${name}: ${label} effort ${effort}, want ${want}`)
      for (const [label] of calls) if (!got.logs.some(m => m.startsWith(`${label}: effort ${want || ''}`))) fail(`${name}: no log line of the effort of ${label}`)
    } catch (error) {
      fail(`${name}: threw ${error.message}`)
    }
  }
  await expectThrow('a risk that is not yes or no', { target: 'diff', risk: 'high' }, /args\.risk/)
  // The fallback of a lens passes the effort of the typed call: at risk yes, high; with none, the
  // effort of the agent file. It passes the model of the agent file.
  try {
    const risky = await run({ target: 'diff', lenses: ALL, risk: 'yes' }, ['a.sh'], {}, true)
    const plain = await run({ target: 'diff', lenses: ALL }, ['a.sh'], {}, true)
    for (const [got, name] of [[risky, 'risk yes'], [plain, 'no risk']]) {
      const calls = got.options.filter(o => o.label.startsWith('review:') && !o.agentType)
      if (calls.length !== ALL.length) fail(`fallback ${name}: ${calls.length} fallback calls, want ${ALL.length}`)
      for (const o of calls) {
        const file = front(got.prompts[got.options.indexOf(o)].match(/agents\/([a-z-]+)\.md/)[1])
        const effort = name === 'risk yes' ? 'high' : file.effort
        if (!file.effort || o.effort !== effort) fail(`fallback ${name}: ${o.label} effort ${o.effort}, want ${effort}`)
        if (o.model !== file.model) fail(`fallback ${name}: ${o.label} model ${o.model}, want ${file.model} of its agent file`)
      }
    }
  } catch (error) {
    fail(`lens fallback effort: threw ${error.message}`)
  }
  await expectThrow('a relative worktree', { target: 'diff', worktree: 'wt' }, /absolute path/)
  await expectKeys('default plan lenses', { target: 'plan' }, ['premortem', 'devils-advocate', 'architecture'])
  // Each gate has 2 rounds at most when the caller gives no maxRounds (deliver, class table).
  for (const target of ['plan', 'diff']) {
    try {
      const got = await run({ target })
      if (got.maxRounds !== 2) fail(`a ${target} with no maxRounds: maxRounds ${got.maxRounds}, want 2`)
    } catch (error) {
      fail(`a ${target} with no maxRounds: threw ${error.message}`)
    }
  }
  // Each round after round 1 is a convergence round: no middle round reviews openly.
  try {
    const got = await run({ target: 'plan', round: 2, maxRounds: 3, prior: ['x'] })
    const prompt = got.prompts[got.labels.indexOf('review:premortem')] || ''
    if (!prompt.includes('the convergence round')) fail('round 2 of 3: the reviewer prompt is not the convergence prompt')
  } catch (error) {
    fail(`round 2 of 3: threw ${error.message}`)
  }
  // A prior verdict at round 1 (or with no round, which is round 1) is refused: it would select
  // the convergence mode for a first review.
  await expectThrow('a prior at round 1', { target: 'diff', round: 1, prior: ['/abs/v.md'] }, /pass no prior at round 1/)
  await expectThrow('a prior with no round', { target: 'diff', prior: ['/abs/v.md'] }, /pass no prior at round 1/)
  // A named lens runs only at its gates; an empty gates list holds each target.
  await expectKeys('a diff-only lens at the plan gate', { target: 'plan', lenses: ['code-quality', 'premortem'] }, ['premortem'])
  await expectThrow('only a diff-only lens at the plan gate', { target: 'plan', lenses: ['code-quality'] }, /no lens/)
  await expectKeys('a doc lens at the plan gate', { target: 'plan', lenses: ['harness-engineering'] }, ['harness-engineering'])
  // An unknown key throws before any agent call. An agent name is the usual mistake: the message
  // lists the valid keys as whole items.
  agentCalls = 0
  try {
    await run({ target: 'diff', lenses: ['premortem', 'architecture-reviewer'] })
    fail('an agent name as a lens key: did not throw')
  } catch (error) {
    if (!/Unknown lens keys: architecture-reviewer\./.test(error.message)) fail(`an agent name as a lens key: threw [${error.message}], want Unknown lens keys: architecture-reviewer.`)
    const listed = (error.message.split('not agent names:')[1] || '').split('.')[0].split(',').map(k => k.trim())
    if (!listed.includes('architecture')) fail(`an agent name as a lens key: the message lists [${listed}], want architecture as a whole item`)
    if (agentCalls !== 0) fail(`an agent name as a lens key: ${agentCalls} agent calls, want 0`)
  }
  await expectThrow('only an unknown key', { target: 'diff', lenses: ['nope'] }, /Unknown lens keys: nope/)
  await expectThrow('an empty lens list', { target: 'diff', lenses: [] }, /no lens/)
  await expectThrow('a paths scope with no changed file', { target: 'diff', paths: ['no/such/path'] }, /no changed file/, [])
  // A plan gate takes the paths of the doc lenses (interrogate Step 3), runs, and logs that it ignores
  // them: a plan has no diff to limit. A paths value that is not a non-empty list still throws.
  const DOC = ['context-engineering', 'harness-engineering', 'eval-engineering']
  const planPaths = await expectKeys('paths at a plan gate', { target: 'plan', lenses: DOC, paths: PATHS }, DOC)
  if (planPaths && !planPaths.logs.some(m => m.includes('ignores') && m.includes(PATHS[0]))) fail(`paths at a plan gate: no log line names the ignored paths: ${JSON.stringify(planPaths.logs)}`)
  if (planPaths && planPaths.labels.includes('scope')) fail('paths at a plan gate: the diff scope step ran')
  await expectThrow('an empty paths list at a plan gate', { target: 'plan', paths: [] }, /non-empty list/)
  await expectThrow('a paths string at a plan gate', { target: 'plan', paths: 'AGENTS.md' }, /non-empty list/)
  // A diff with no changed file (the main checkout of a branch in a worktree) stops the panel too.
  await expectThrow('a diff with no changed file', { target: 'diff' }, /no changed file/, [])
  await expectNits('a lens with only nits', [finding('nit', 'nit one'), finding('nit', 'nit two')], { verify: false, nits: ['nit one', 'nit two'] })
  await expectNits('a nit and a warning', [finding('nit', 'nit one'), finding('warning', 'warn one')], { verify: true, sent: ['warn one'], nits: ['nit one'] })
  await expectNits('a critical finding', [finding('critical', 'crit one')], { verify: true, sent: ['crit one'], nits: [] })
  // Smaller reads: a diff lens reads the stat first, then the files in parallel batches of about
  // 150 KB; a skeptic reads only the files that a finding names and greps the ledger; a plan lens
  // still reads every file that the plan references.
  try {
    const got = await run({ target: 'diff', lenses: ['premortem'] })
    const prompt = got.prompts[got.labels.indexOf('review:premortem')] || ''
    if (!prompt.includes('diff --stat') || !prompt.includes('in one message') || !prompt.includes('150 KB') || prompt.includes('one file per call')) fail('diff lens: no stat-first read of batched parallel calls up to 150 KB')
  } catch (error) {
    fail(`diff lens reads: threw ${error.message}`)
  }
  try {
    const got = await run({ target: 'plan', lenses: ['premortem'], scope: '/abs/plan.md', ledger: '/abs/d.tsv' }, ['a.sh'], { premortem: [finding('warning', 'warn one')] })
    const lens = got.prompts[got.labels.indexOf('review:premortem')] || ''
    const skeptic = got.prompts[got.labels.indexOf('verify:premortem')] || ''
    if (!lens.includes('every file it references')) fail('plan lens: it no longer reads every file that the plan references')
    if (!skeptic.includes('only the files that a finding names')) fail('plan skeptic: no read limit to the files that a finding names')
    if (skeptic.includes('every file it references')) fail('plan skeptic: it reads every file that the plan references')
    if (!/Grep \/abs\/d\.tsv for the result tokens .*NOT VERIFIED.* and the words of each finding: a finding whose failure already happened in this run is upheld/.test(skeptic)) fail('plan skeptic: no grep of the ledger with the upheld-failure clause in one sentence')
    if (skeptic.includes('Read /abs/d.tsv first')) fail('plan skeptic: it reads the whole ledger')
  } catch (error) {
    fail(`plan skeptic reads: threw ${error.message}`)
  }
  // With a worktree, a relative ledger, prior file, or plan scope resolves in the worktree, which
  // has no .scratchpads: each throws. With no worktree, a relative ledger still works.
  await expectThrow('a relative ledger with a worktree', { target: 'diff', worktree: '/abs/wt', ledger: 'rel.tsv' }, /absolute path/)
  await expectThrow('a relative prior file with a worktree', { target: 'diff', worktree: '/abs/wt', round: 2, prior: ['rel.md'] }, /absolute path/)
  await expectThrow('a relative plan scope with a worktree', { target: 'plan', worktree: '/abs/wt', scope: 'rel/plan.md' }, /absolute path/)
  await expectKeys('a relative ledger with no worktree', { target: 'diff', ledger: 'rel.tsv' }, ['premortem', 'devils-advocate', 'architecture'])
  await expectKeys('absolute paths with a worktree', { target: 'plan', worktree: '/abs/wt', scope: '/abs/plan.md', ledger: '/abs/d.tsv' }, ['premortem', 'devils-advocate', 'architecture'])
  // A plan with a worktree and no scope does not throw: the default plan names the main checkout,
  // which holds .scratchpads (code gate item D).
  try {
    const got = await run({ target: 'plan', worktree: '/abs/wt', ledger: '/abs/d.tsv' })
    if (!got.prompts.some(p => p.includes('git -C /abs/wt rev-parse --path-format=absolute --git-common-dir'))) fail('a plan with a worktree and no scope: no prompt names the main checkout of the default plan')
  } catch (error) {
    fail(`a plan with a worktree and no scope: threw ${error.message}`)
  }
  // Each lens finding has a required evidence weight, and the skeptic list shows it.
  try {
    const got = await run({ target: 'diff', lenses: ['premortem'] }, ['a.sh'], { premortem: [finding('warning', 'warn one', 'demonstrated')] })
    const weight = (((got.options[got.labels.indexOf('review:premortem')] || {}).schema || {}).properties?.findings?.items) || {}
    if (JSON.stringify(weight.properties?.weight?.enum) !== JSON.stringify(['demonstrated', 'read', 'enumerated'])) fail(`weight: enum ${JSON.stringify(weight.properties?.weight?.enum)}`)
    if (!(weight.required || []).includes('weight')) fail('weight: not in required')
    const skeptic = got.prompts[got.labels.indexOf('verify:premortem')] || ''
    if (!skeptic.includes('[warning, demonstrated] warn one')) fail('weight: the skeptic list line has no weight')
  } catch (error) {
    fail(`weight: threw ${error.message}`)
  }
  // A refutation drops a finding only when the script can check it. Else the finding survives, and
  // `overruled` tells the lead why. [name, settled list, fields of the refutation, text of `overruled` or null for a dropped finding]
  const LIST = ['no vertical scroll', 'we accept  one more file in exchange for speed']
  const refutations = [
    ['settled with an empty list', [], { ground: 'settled', settledLine: 'no vertical scroll', source: 'd.tsv:4' }, 'settled list'],
    ['settled with a line that is not in the list', LIST, { ground: 'settled', settledLine: 'no horizontal scroll', source: 'd.tsv:4' }, 'settled list'],
    ['settled with a part of a line', LIST, { ground: 'settled', settledLine: 'scroll', source: 'd.tsv:4' }, 'settled list'],
    ['settled with no line', LIST, { ground: 'settled', settledLine: '', source: 'd.tsv:4' }, 'settled list'],
    ['settled with a line of the list and no source', LIST, { ground: 'settled', settledLine: LIST[0], source: '' }, 'no source'],
    ['handled with a blank source', [], { ground: 'handled', settledLine: '', source: ' \n' }, 'no source'],
    ['a refutation with no ground', [], { ground: 'none', settledLine: '', source: 'a.sh:1' }, 'no ground'],
    ['settled with a line of the list', LIST, { ground: 'settled', settledLine: LIST[0], source: 'd.tsv:4' }, null],
    ['settled with the bullet and the line of the list', LIST, { ground: 'settled', settledLine: '- we accept one more file in exchange for speed', source: 'd.tsv:4' }, null],
    ['handled with a source', [], { ground: 'handled', settledLine: '', source: 'a.sh:1' }, null],
  ]
  for (const [name, list, refutation, why] of refutations) {
    try {
      const got = await run({ target: 'diff', lenses: ['premortem'], settled: list }, ['a.sh'], { premortem: [finding('warning', 'warn one'), finding('warning', 'warn two')] }, false, [0], refutation)
      const { survived, refuted } = got.panel[0]
      if (titles(survived) !== JSON.stringify(why ? ['warn one', 'warn two'] : ['warn two'])) fail(`${name}: survived ${titles(survived)}`)
      if (titles(refuted) !== JSON.stringify(why ? [] : ['warn one'])) fail(`${name}: refuted ${titles(refuted)}`)
      const first = survived.find(f => f.title === 'warn one')
      if (why && !(first?.overruled || '').includes(why)) fail(`${name}: overruled [${first?.overruled}], want ${why}`)
      if (why && !(first?.overruled || '').includes('skeptic: stub')) fail(`${name}: overruled [${first?.overruled}] has no skeptic reason`)
      if (survived.find(f => f.title === 'warn two')?.overruled) fail(`${name}: an upheld finding has overruled`)
      const verdict = got.options[got.labels.indexOf('verify:premortem')].schema.properties.verdicts.items
      for (const key of ['ground', 'settledLine', 'source']) if (!verdict.required.includes(key)) fail(`${name}: ${key} is not required in the verdict`)
    } catch (error) {
      fail(`${name}: threw ${error.message}`)
    }
  }
  // panel-read.py reads the raw result of a run in each file shape of a Workflow output file.
  const READ = require('path').join(require('path').dirname(process.env.PANEL), '../skills/interrogate/scripts/panel-read.py')
  const dir = require('fs').mkdtempSync(require('path').join(require('os').tmpdir(), 'panel-read-'))
  const read = (name, text) => {
    const file = require('path').join(dir, `${name.replace(/\W+/g, '-')}.json`)
    if (text !== null) require('fs').writeFileSync(file, text)
    try {
      return { status: 0, stdout: require('child_process').execFileSync('python3', [READ, file], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }), stderr: '' }
    } catch (error) {
      return { status: error.status, stdout: String(error.stdout || ''), stderr: String(error.stderr || '') }
    }
  }
  const lines = got => got.stdout.split('\n')
  const errLines = got => got.stderr.trim() ? got.stderr.trim().split('\n').length : 0
  try {
    const found = { premortem: [
      { ...finding('warning', 'warn with suggestion'), suggestion: 'use the other path' },
      finding('warning', 'warn with no suggestion'),
      { ...finding('warning', 'warn refuted'), suggestion: 'drop it' },
      finding('nit', 'nit one'),
    ] }
    const raw = (await run({ target: 'diff', lenses: ['premortem'] }, ['a.sh'], found, false, [2])).raw
    const task = { summary: 'x', agentCount: 3, logs: ['a'], result: raw }
    const tail = JSON.stringify(task, null, 2)
    const want = [
      'premortem: raised 4, survived 2, refuted 1, nits 1, out of scope 0',
      'survived [warning, read] warn with suggestion | suggestion: use the other path',
      'survived [warning, read] warn with no suggestion',
      'refuted [warning, read] warn refuted | suggestion: drop it | ground: handled, source: a.sh:1 | skeptic: stub',
      'nit [nit, read] nit one',
      'missing: none',
    ]
    const base = read('result object', tail)
    if (base.status !== 0 || base.stderr) fail(`panel-read result object: exit ${base.status}, stderr [${base.stderr}]`)
    if (JSON.stringify(lines(base).filter(Boolean)) !== JSON.stringify(want)) fail(`panel-read result object: stdout ${JSON.stringify(lines(base).filter(Boolean))}, want ${JSON.stringify(want)}`)
    if (/None|undefined/.test(base.stdout)) fail('panel-read result object: the output has None')
    const shapes = {
      'result as a JSON string': JSON.stringify({ ...task, result: JSON.stringify(raw) }),
      'a bare object': JSON.stringify(raw),
      'a text prefix': `Workflow output follows:\n${tail}`,
      'a prefix with a brace': `a {note that is no JSON\n${tail}`,
      'a prefix with an object with no result': `before {"x": 1}\n${tail}`,
      'a prefix with an object whose result is no panel object': `log {"result": "ok"}\n${tail}`,
      'a prefix with an object whose panel is no list': `log {"panel": "starting"}\n${tail}`,
    }
    for (const [name, text] of Object.entries(shapes)) {
      const got = read(name, text)
      if (got.status !== 0 || got.stdout !== base.stdout) fail(`panel-read ${name}: exit ${got.status}, stdout differs from the result object shape: ${got.stderr || got.stdout}`)
    }
    // The line of a finding that came back shows why.
    const back = (await run({ target: 'diff', lenses: ['premortem'] }, ['a.sh'], { premortem: [finding('warning', 'warn back')] }, false, [0], { ground: 'handled', settledLine: '', source: '' })).raw
    const overruled = read('an overruled refutation', JSON.stringify({ ...task, result: back }))
    if (overruled.status !== 0 || !lines(overruled).includes('survived [warning, read] warn back | overruled: the refutation names no source; skeptic: stub')) fail(`panel-read an overruled refutation: exit ${overruled.status}, stdout ${JSON.stringify(overruled.stdout)}`)
    // A missing lens is exit 1 with the key; nothing else gives exit 1.
    const gone = read('a missing lens', JSON.stringify({ ...task, result: { ...raw, missing: ['premortem'] } }))
    if (gone.status !== 1 || !lines(gone).includes('missing: premortem')) fail(`panel-read a missing lens: exit ${gone.status}, want 1 with missing: premortem`)
    // A whitespace-only suggestion prints no suggestion part.
    const blank = JSON.parse(JSON.stringify(raw))
    blank.panel[0].survived[0].suggestion = '  \n '
    const spaced = read('a whitespace suggestion', JSON.stringify({ ...task, result: blank }))
    if (spaced.status !== 0 || !lines(spaced).includes('survived [warning, read] warn with suggestion')) fail(`panel-read a whitespace suggestion: exit ${spaced.status}, stdout ${JSON.stringify(spaced.stdout)}`)
    // A run that wrote no result is exit 3; a fault of the shape or of the script is exit 2. Each has one stderr line
    // and no traceback.
    const noLens = JSON.parse(JSON.stringify(raw))
    delete noLens.panel[0].lens
    const textField = JSON.parse(JSON.stringify(raw))
    textField.panel[0].survived = ''
    const hint = 'panel-read: the run wrote no result: read the error of the task notification'
    const faults = {
      'an empty file': ['', 3, hint],
      'a failed run': [JSON.stringify({ result: null, error: 'Error: x' }), 3, 'panel-read: the run wrote no result: Error: x'],
      'a failed run with a stack': [JSON.stringify({ result: null, error: 'Error: boom\n    at review-panel.js:146' }), 3, 'panel-read: the run wrote no result: Error: boom at review-panel.js:146'],
      'a failed run with a null error': [JSON.stringify({ result: null, error: null }), 3, hint],
      'a failed run with a blank error': [JSON.stringify({ result: null, error: '  \n  ' }), 3, hint],
      'a null result inside another object': [JSON.stringify({ logs: [{ result: null, error: 'substep' }], other: 1 }), 2, 'no JSON object with a panel result'],
      'a text with no JSON': ['the run printed no object', 2, 'panel-read: '],
      'a result string that is no JSON': [JSON.stringify({ result: 'not json' }), 2, 'panel-read: '],
      'an object with no panel': [JSON.stringify({ summary: 'x', logs: [] }), 2, 'panel-read: '],
      'a result with no panel': [JSON.stringify({ result: { summary: 'x' } }), 2, 'panel-read: '],
      'a panel of the wrong type': [JSON.stringify({ result: { panel: '', missing: [] } }), 2, 'panel list'],
      'a missing list that is no list': [JSON.stringify({ result: { panel: [], missing: 'premortem' } }), 2, 'missing'],
      'a finding list that is a string': [JSON.stringify({ ...task, result: textField }), 2, 'survived'],
      'a panel entry with no lens': [JSON.stringify({ ...task, result: noLens }), 2, 'panel-read: '],
      'no file': [null, 2, 'panel-read: no file '],
    }
    for (const [name, [text, status, mention]] of Object.entries(faults)) {
      const got = read(name, text)
      const count = errLines(got)
      if (got.status !== status || count !== 1 || got.stdout || /Traceback/.test(got.stderr) || !got.stderr.includes(mention)) fail(`panel-read ${name}: exit ${got.status}, ${count} stderr line(s) [${got.stderr}], stdout [${got.stdout}], want exit ${status}, one line with ${JSON.stringify(mention)}, no Traceback`)
    }
    // A convergence round: a warning with no priorItem is out of scope, and the lead needs its lens and title.
    const converge = (await run({ target: 'plan', round: 2, prior: ['x'], lenses: ['premortem'] }, ['a.sh'], { premortem: [
      { ...finding('warning', 'in scope warn'), priorItem: '1.1' },
      finding('warning', 'stray warn'),
    ] })).raw
    const got = read('a convergence round', JSON.stringify({ ...task, result: converge }))
    if (got.status !== 0 || !lines(got).includes('out of scope premortem [warning, read] stray warn')) fail(`panel-read a convergence round: exit ${got.status}, stdout ${JSON.stringify(got.stdout)}, want the out of scope line with the lens and the title`)
    if (!lines(got).includes('premortem: raised 2, survived 1, refuted 0, nits 0, out of scope 1')) fail(`panel-read a convergence round: no count line with out of scope 1: ${JSON.stringify(got.stdout)}`)
  } catch (error) {
    fail(`panel-read: threw ${error.message}`)
  } finally {
    require('fs').rmSync(dir, { recursive: true, force: true })
  }
  if (failures) { console.log(`${failures} failure(s)`); process.exit(1) }
  console.log('review-panel.test.sh: all cases pass')
})()
JS
