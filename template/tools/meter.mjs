#!/usr/bin/env node
// Meter of tokens, cost and working time for this repository, all its worktree lanes included.
// It reads the transcripts that Claude Code and Codex keep on this machine, so it measures the loop, a
// single interactive session and `claude -p` in the same way and costs no tokens itself. Needs Node 18+.
//
//   node tools/meter.mjs start <label>            begin a measurement
//   node tools/meter.mjs stop [label] [--gate] [--check "<command>"]
//                                                 end it, save logs/meter/<label>.json and print it;
//                                                 --gate / --check record whether the result is any good
//   node tools/meter.mjs show [label]             a saved or running one; without a label: the last 7 days
//        [--days N] [--since <time>] [--until <time>]
//   node tools/meter.mjs compare <base> <other>   labels or paths of saved .json files. Several runs of
//                                                 one kind, comma-separated, count by their median:
//                                                 compare single-1,single-2 loop-1,loop-2
//   Options: --json (raw data)   --repo <path> (measure another checkout)
//
// Prices are API list prices from tools/prices.json: a weight that makes token kinds and models
// comparable, not your bill on a subscription. Models missing there are shown as unpriced.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import { execFileSync, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const fail = msg => { console.error(`meter: ${msg}`); process.exit(2); };

// --- arguments ---
const VALUE = ['check', 'days', 'since', 'until', 'repo'], FLAG = ['gate', 'json'];
const opt = {}, args = [];
for (let i = 2; i < process.argv.length; i++) {
  const a = process.argv[i];
  if (!a.startsWith('--')) { args.push(a); continue; }
  const name = a.slice(2);
  if (FLAG.includes(name)) opt[name] = true;
  else if (VALUE.includes(name) && i + 1 < process.argv.length) opt[name] = process.argv[++i];
  else fail(`unknown option or missing value: ${a}`);
}
const cmd = args.shift() ?? 'help';

// --- repository ---
const git = (cwd, ...a) => execFileSync('git', ['-C', cwd, ...a], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).trim();
const slash = p => p.replace(/\\/g, '/').replace(/\/+$/, '');
const norm = p => (process.platform === 'win32' ? slash(p).toLowerCase() : slash(p));
const start = path.resolve(opt.repo ?? path.join(HERE, '..'));
let MAIN;
try { MAIN = path.dirname(path.resolve(start, git(start, 'rev-parse', '--git-common-dir'))); } catch { fail(`${start} is not a git repository`); }
const METER = path.join(MAIN, 'logs', 'meter');
const fileOf = label => path.join(METER, `${label}.json`);

function roots() {   // main checkout + every lane worktree, also those already detached
  const r = new Set([MAIN]);
  for (const l of git(MAIN, 'worktree', 'list', '--porcelain').split('\n')) if (l.startsWith('worktree ')) r.add(l.slice(9));
  try {
    for (const l of fs.readFileSync(path.join(MAIN, 'tools', 'lanes.conf'), 'utf8').split('\n')) {
      const f = l.replace(/#.*/, '').trim().split(/\s+/);
      if (f.length > 1 && f[0] !== 'claude') r.add(`${MAIN}-${f[0]}`);
    }
  } catch { /* no lanes */ }
  return [...r].map(slash);
}

// --- prices ---
const PRICES = JSON.parse(fs.readFileSync(path.join(HERE, 'prices.json'), 'utf8')).models;
function price(model, u) {   // USD of one request, null = model unknown
  let p = PRICES[model] ?? PRICES[model.replace(/-\d{8}$/, '')];
  if (!p) return null;
  const prompt = u.input + u.write5m + u.write1h + u.read;
  if (p.over && prompt > p.over.tokens) p = p.over;
  const usd = (u.input * p.input + u.write5m * p.write5m + u.write1h * p.write1h + u.read * p.read + u.output * p.output) / 1e6;
  return usd * (u.fast ? 2 : 1) * (u.us ? 1.1 : 1) + (u.searches ?? 0) * 0.01;
}

// --- transcripts ---
async function* lines(file) {
  const rl = readline.createInterface({ input: fs.createReadStream(file, 'utf8'), crlfDelay: Infinity });
  for await (const l of rl) { if (l) { try { yield JSON.parse(l); } catch { /* a line still being written */ } } }
}
function* walk(dir) {
  let e; try { e = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
  for (const x of e) { const p = path.join(dir, x.name); if (x.isDirectory()) yield* walk(p); else if (x.name.endsWith('.jsonl')) yield p; }
}
const recent = (f, from) => { try { return fs.statSync(f).mtimeMs >= from; } catch { return false; } };

const textOf = c => (typeof c === 'string' ? c : Array.isArray(c) ? c.filter(x => x.type === 'text').map(x => x.text).join('\n') : '');
function kindOf(prompt) {   // what a session was for
  const m = prompt.match(/<command-name>\/?([\w-]+)/) ?? prompt.match(/^\/([\w-]+)/);
  const k = { 'next-task': 'worker', plan: 'plan', triage: 'triage', 'milestone-review': 'review', 'judge-stories': 'judge' }[m?.[1]];
  return k ?? (/^A git merge of /.test(prompt) ? 'merge' : 'other session');
}

async function readClaude(where, from, to) {
  const base = path.join(process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), '.claude'), 'projects');
  const enc = where.map(r => norm(r).replace(/[^a-z0-9]/gi, '-').toLowerCase());
  const inside = cwd => cwd && where.some(r => norm(cwd) === norm(r) || norm(cwd).startsWith(`${norm(r)}/`));
  let dirs = []; try { dirs = fs.readdirSync(base); } catch { /* never used */ }
  dirs = dirs.filter(d => enc.some(e => { const x = d.toLowerCase(), y = e.slice(0, 180); return x === y || x.startsWith(y); }));
  const requests = new Map(), sessions = new Map();
  // Oldest first: a resumed or forked session starts with a copy of the history, which is not its work.
  const files = dirs.flatMap(d => [...walk(path.join(base, d))].filter(f => recent(f, from)).map(file => ({ d, file, m: fs.statSync(file).mtimeMs })));
  const owner = new Map();
  for (const { d, file } of files.sort((a, b) => a.m - b.m)) {
    const rel = path.relative(path.join(base, d), file).split(path.sep);
    const id = rel[0].replace(/\.jsonl$/, ''), sub = rel.length > 1;
    let agent = null;
    if (sub) { try { agent = JSON.parse(fs.readFileSync(file.replace(/\.jsonl$/, '.meta.json'), 'utf8')).agentType; } catch { agent = 'subagent'; } }
    const s = sessions.get(id) ?? { id, engine: 'claude', kind: null, cwd: null, headless: false, events: [] };
    const seen = []; let cwd = null;
    for await (const l of lines(file)) {
      cwd ??= l.cwd ?? null;
      if (cwd && !inside(cwd)) break;
      const t = Date.parse(l.timestamp ?? ''), key = l.message?.id ?? l.uuid;
      if (key && !owner.has(key)) owner.set(key, id);
      const copy = key && owner.get(key) !== id;
      if (l.type === 'user' && !sub) {
        const text = textOf(l.message?.content).trim();
        const result = Array.isArray(l.message?.content) && l.message.content.some(x => x.type === 'tool_result');
        if (!s.kind && !l.isMeta && text) s.kind = kindOf(text);
        if (l.entrypoint?.startsWith('sdk')) s.headless = true;
        if (t && !copy) seen.push({ t, what: result ? 'tool' : 'prompt' });
      } else if (l.type === 'assistant' && l.message?.usage) {
        const u = l.message.usage, model = l.message.model;
        if (t && !sub && !copy) seen.push({ t, what: 'model', end: l.message.stop_reason === 'end_turn' || model === '<synthetic>' });
        if (model === '<synthetic>' || !t || t < from || t > to) continue;
        // One request is written once per content block, and copied into resumed or forked sessions.
        const old = requests.get(l.message.id);
        if (old && old.output >= (u.output_tokens ?? 0)) continue;
        const w = u.cache_creation_input_tokens ?? 0, h1 = u.cache_creation?.ephemeral_1h_input_tokens ?? 0;
        requests.set(l.message.id, {
          engine: 'claude', session: old?.session ?? id, agent: old ? old.agent : agent, model,
          input: u.input_tokens ?? 0, write5m: Math.max(0, w - h1), write1h: h1, read: u.cache_read_input_tokens ?? 0,
          output: u.output_tokens ?? 0, thinking: u.output_tokens_details?.thinking_tokens ?? 0,
          searches: u.server_tool_use?.web_search_requests ?? 0, fast: u.speed === 'fast', us: u.inference_geo === 'us',
        });
      }
    }
    if (cwd && inside(cwd)) { if (!sub) { s.cwd = slash(cwd); s.events.push(...seen); } sessions.set(id, s); }
  }
  return { requests: [...requests.values()], sessions: [...sessions.values()] };
}

async function readCodex(where, from, to) {
  const base = path.join(process.env.CODEX_HOME || path.join(os.homedir(), '.codex'), 'sessions');
  const requests = [], sessions = [];
  for (const file of walk(base)) {
    if (!recent(file, from)) continue;
    let s = null, model = 'codex', total = -1;
    for await (const l of lines(file)) {
      const p = l.payload ?? {}, t = Date.parse(l.timestamp ?? '');
      if (l.type === 'session_meta') {
        if (!where.some(r => norm(p.cwd ?? '') === norm(r) || norm(p.cwd ?? '').startsWith(`${norm(r)}/`))) break;
        s ??= { id: p.id, engine: 'codex', kind: 'worker', cwd: slash(p.cwd), headless: p.source === 'exec', events: [] };
      }
      if (!s) continue;
      if (l.type === 'turn_context' && p.model) model = p.model;
      if (t) s.events.push({ t, what: /output$/.test(p.type ?? '') ? 'tool' : p.type === 'user_message' ? 'prompt' : 'model', end: p.type === 'task_complete' });
      const i = p.type === 'token_count' && p.info;
      if (!i || !i.last_token_usage || i.total_token_usage.total_tokens === total) continue;   // repeated without a new request
      total = i.total_token_usage.total_tokens;
      if (!t || t < from || t > to) continue;
      const u = i.last_token_usage, read = u.cached_input_tokens ?? 0, w = u.cache_write_input_tokens ?? 0;
      requests.push({
        engine: 'codex', session: s.id, agent: null, model, input: Math.max(0, u.input_tokens - read - w), write5m: w, write1h: 0, read,
        output: u.output_tokens, thinking: u.reasoning_output_tokens ?? 0,
      });
    }
    if (s) sessions.push(s);
  }
  return { requests, sessions };
}

// --- time ---
// Work = the time between two events of a session, except between the end of a turn and the next
// prompt of an interactive session: there the agent waits for a person.
function spans(s, from, to) {
  const ev = s.events.sort((a, b) => a.t - b.t), out = [];
  for (let i = 1; i < ev.length; i++) {
    const a = Math.max(ev[i - 1].t, from), b = Math.min(ev[i].t, to);
    if (b <= a || (!s.headless && ev[i - 1].end && ev[i].what === 'prompt')) continue;
    // A resumed headless session: the pause between its runs is no work either.
    if (s.headless && ev[i - 1].end && ev[i].what === 'prompt') continue;
    out.push({ a, b, what: ev[i].what === 'tool' ? 'tool' : 'model' });
  }
  return out;
}
function union(list) {
  let sum = 0, end = -Infinity;
  for (const { a, b } of [...list].sort((x, y) => x.a - y.a)) { if (b > end) { sum += b - Math.max(a, end); end = b; } }
  return sum;
}
const length = list => list.reduce((n, x) => n + x.b - x.a, 0);
function limitWaits(from, to) {   // written by the loop: start, end, lane
  try {
    return fs.readFileSync(path.join(MAIN, 'logs', 'waits.tsv'), 'utf8').split('\n').filter(Boolean).map(l => l.split('\t'))
      .map(([a, b]) => ({ a: Math.max(a * 1000, from), b: Math.min(b * 1000, to) })).filter(x => x.b > x.a);
  } catch { return []; }
}

// --- measuring ---
const KINDS = ['input', 'write5m', 'write1h', 'read', 'output', 'thinking'];
const empty = () => ({ requests: 0, input: 0, write5m: 0, write1h: 0, read: 0, output: 0, thinking: 0, usd: 0, unpriced: 0 });
function add(o, r) {
  o.requests++; for (const k of KINDS) o[k] += r[k] ?? 0;
  if (r.usd === null) o.unpriced += r.input + r.write5m + r.write1h + r.read + r.output; else o.usd += r.usd;
}
const group = (list, key) => { const g = {}; for (const r of list) add(g[key(r)] ??= empty(), r); return g; };
const allTokens = t => t.input + t.write5m + t.write1h + t.read + t.output;

async function measure(from, to) {
  const where = roots();
  const parts = await Promise.all([readClaude(where, from, to), readCodex(where, from, to)]);
  const requests = parts.flatMap(p => p.requests); for (const r of requests) r.usd = price(r.model, r);
  const used = new Set(requests.map(r => r.session));
  const sessions = parts.flatMap(p => p.sessions).filter(s => used.has(s.id));
  const kind = new Map(sessions.map(s => [s.id, s.engine === 'codex' ? 'worker (codex)' : s.kind ?? 'other session']));
  const work = sessions.map(s => spans(s, from, to)), flat = work.flat();
  const waits = limitWaits(from, to), busy = union(flat);
  const total = empty(); requests.forEach(r => add(total, r));
  return {
    sessions: sessions.length, total,
    time: {
      wall: to - from, busy, agents: length(flat),
      model: length(flat.filter(x => x.what === 'model')), tools: length(flat.filter(x => x.what === 'tool')),
      limit: Math.max(0, union([...flat, ...waits]) - busy),   // waiting for a usage limit while no agent worked
    },
    byModel: group(requests, r => r.model),
    byKind: group(requests, r => (r.agent ? `subagent ${r.agent}` : kind.get(r.session) ?? 'other session')),
    bySession: group(requests, r => r.session),
    byPlace: group(requests, r => path.basename(sessions.find(s => s.id === r.session)?.cwd ?? '?')),
  };
}

// --- printing ---
const num = n => (n >= 1e6 ? `${(n / 1e6).toFixed(2)}M` : n >= 1e4 ? `${(n / 1e3).toFixed(0)}k` : n >= 1e3 ? `${(n / 1e3).toFixed(1)}k` : String(Math.round(n)));
const usd = n => `$${n.toFixed(2)}`;
const dur = ms => { const m = Math.round(ms / 60000); return ms < 60000 ? `${Math.round(ms / 1000)} s` : m < 60 ? `${m} min` : `${Math.floor(m / 60)} h ${String(m % 60).padStart(2, '0')} min`; };
function table(head, rows) {
  const w = head.map((h, i) => Math.max(h.length, ...rows.map(r => String(r[i]).length)));
  for (const r of [head, ...rows]) console.log('  ' + r.map((c, i) => (i ? String(c).padStart(w[i]) : String(c).padEnd(w[i]))).join('  ').trimEnd());
}
function breakdown(title, g) {
  const rows = Object.entries(g).sort((a, b) => b[1].usd - a[1].usd || allTokens(b[1]) - allTokens(a[1]));
  console.log(`\n${title}`);
  table(['', 'requests', 'fresh in', 'cache write', 'cache read', 'output', 'cost'],
    rows.map(([k, t]) => [k, t.requests, num(t.input), num(t.write5m + t.write1h), num(t.read), num(t.output), t.unpriced ? (t.usd ? `${usd(t.usd)}+?` : 'unpriced') : usd(t.usd)]));
}
function print(m) {
  if (opt.json) { console.log(JSON.stringify(m, null, 2)); return; }
  const r = m.result, t = r.total, at = ms => new Date(ms).toLocaleString('sv').slice(0, 16);
  console.log(`${m.label ? `${m.label}: ` : ''}${at(m.from)} -> ${m.running ? 'now (still running)' : at(m.to)}, ${r.sessions} sessions`);
  const checks = () => {
    if (m.work) console.log(`Work    ${m.work.commits} commits, ${m.work.files} files, +${m.work.added} -${m.work.removed} lines (docs and tasks not counted)${m.work.done !== null ? `, ${m.work.done} tasks done` : ''}`);
    for (const [k, v] of Object.entries(m.quality ?? {})) console.log(`${k.padEnd(7)} ${v.ok ? 'PASS' : `FAIL (exit ${v.exit})`}  ${v.command}`);
  };
  if (!t.requests) { console.log('  no agent activity found for this repository in that time'); checks(); return; }
  console.log(`\nTokens  ${num(allTokens(t))} = fresh input ${num(t.input)} + cache write ${num(t.write5m + t.write1h)} + cache read ${num(t.read)} + output ${num(t.output)} (${num(t.thinking)} of it thinking)`);
  console.log(`Cost    ${usd(t.usd)} at API list prices${t.unpriced ? ` + ${num(t.unpriced)} tokens of models without a price in tools/prices.json` : ''}`);
  const x = r.time, other = Math.max(0, x.wall - x.busy - x.limit);
  console.log(`Time    ${dur(x.wall)} from start to end: agents at work ${dur(x.busy)}, waiting for a usage limit ${dur(x.limit)}, neither ${dur(other)} (gate, merges, you)`);
  console.log(`        agent hours ${dur(x.agents)} = model ${dur(x.model)} + tools ${dur(x.tools)}${x.busy ? `; ${(x.agents / x.busy).toFixed(2)} agents at a time` : ''}`);
  checks();
  breakdown('By model', r.byModel); breakdown('By purpose', r.byKind);
  if (Object.keys(r.byPlace).length > 1) breakdown('By checkout', r.byPlace);
}

// --- commands ---
const read = f => { try { return JSON.parse(fs.readFileSync(f, 'utf8')); } catch { return null; } };
const write = (label, m) => { fs.mkdirSync(METER, { recursive: true }); fs.writeFileSync(fileOf(label), JSON.stringify(m, null, 2) + '\n'); };
const head = () => { try { return git(MAIN, 'rev-parse', 'HEAD'); } catch { return null; } };
const doneTasks = () => { try { return fs.readdirSync(path.join(MAIN, 'tasks', 'done')).filter(f => /^M\d+-\d+/.test(f)).length; } catch { return null; } };
function workSince(m) {   // committed or not
  if (!m.commit) return null;
  try {
    const w = { commits: Number(git(MAIN, 'rev-list', '--count', `${m.commit}..HEAD`)), files: 0, added: 0, removed: 0, done: null };
    for (const l of git(MAIN, 'diff', '--numstat', m.commit, '--', '.', ':!docs', ':!tasks').split('\n').filter(Boolean)) {
      const [a, d] = l.split('\t'); w.files++; w.added += Number(a) || 0; w.removed += Number(d) || 0;
    }
    if (doneTasks() !== null && m.done !== null) w.done = doneTasks() - m.done;
    return w;
  } catch { return null; }
}
const time = (s, d) => { if (s === undefined) return d; const t = Date.parse(s); return Number.isNaN(t) ? fail(`cannot read the time '${s}' (use e.g. 2026-01-31T14:00)`) : t; };
function quality(command, argv) {
  const r = argv ? spawnSync(argv[0], argv.slice(1), { cwd: MAIN, stdio: ['ignore', 'ignore', 'inherit'] })
    : spawnSync(command, { cwd: MAIN, shell: true, stdio: ['ignore', 'ignore', 'inherit'] });
  return { command, ok: r.status === 0, exit: r.status ?? String(r.error?.code ?? r.signal) };
}

const median = v => { const s = [...v].sort((a, b) => a - b), h = s.length >> 1; return s.length % 2 ? s[h] : (s[h - 1] + s[h]) / 2; };
function compare(a, b) {
  const load = list => list.split(',').map(x => {
    const m = read(x.endsWith('.json') ? x : fileOf(x)); if (!m?.result) fail(`no finished measurement '${x}' (run stop first)`); return m;
  });
  const A = load(a), B = load(b);
  const get = [
    ['cost (list price)', usd, m => m.result.total.usd], ['tokens, all', num, m => allTokens(m.result.total)],
    ['  fresh input', num, m => m.result.total.input], ['  cache write', num, m => m.result.total.write5m + m.result.total.write1h],
    ['  cache read', num, m => m.result.total.read], ['  output', num, m => m.result.total.output],
    ['time, without limit waits', dur, m => m.result.time.wall - m.result.time.limit], ['  agents at work', dur, m => m.result.time.busy],
    ['agent hours', dur, m => m.result.time.agents], ['requests', num, m => m.result.total.requests],
  ];
  const rows = get.map(([name, f, g]) => {
    const x = A.map(g), y = B.map(g), p = median(x), q = median(y);
    const cell = (v, mid) => (v.length > 1 ? `${f(mid)} (${f(Math.min(...v))}..${f(Math.max(...v))})` : f(mid));
    return [name, cell(x, p), cell(y, q), p ? `${q <= p ? '-' : '+'}${Math.abs((q / p - 1) * 100).toFixed(0)}%` : '-'];
  });
  if (opt.json) { console.log(JSON.stringify({ base: A, other: B }, null, 2)); return; }
  table(['', a, b, 'change'], rows);
  const warn = [];
  for (const m of [...A, ...B]) {
    const q = Object.values(m.quality ?? {});
    if (!q.length) warn.push(`${m.label}: no quality check recorded (stop --gate --check "..."): fewer tokens may only mean less work`);
    else if (q.some(v => !v.ok)) warn.push(`${m.label}: its quality check FAILED, its figures are not a saving`);
    if (m.result.total.unpriced) warn.push(`${m.label}: ${num(m.result.total.unpriced)} tokens have no price and are missing in the cost`);
  }
  const from = new Set([...A, ...B].map(m => m.tree));
  if (from.size > 1) warn.push('the runs did not start from the same files');
  if (Math.min(A.length, B.length) < 3) warn.push('fewer than 3 runs per side: the difference may be chance');
  if (warn.length) console.log(`\nMind:\n${warn.map(w => `  - ${w}`).join('\n')}`);
}

const label = l => (/^[\w.-]+$/.test(l ?? '') ? l : fail('give a label of letters, digits, "-", "_" or "."'));
const open = () => { try { return fs.readdirSync(METER).filter(f => f.endsWith('.json')).map(f => read(path.join(METER, f))).filter(m => m && !m.to); } catch { return []; } };
switch (cmd) {
  case 'start': {
    const l = label(args[0]);
    if (fs.existsSync(fileOf(l))) fail(`'${l}' exists already (${fileOf(l)}): choose another label`);
    if (open().length) fail(`'${open()[0].label}' is still running and would count the same work: stop it first`);
    const tree = head() && git(MAIN, 'rev-parse', 'HEAD^{tree}');
    write(l, { label: l, repo: slash(MAIN), from: Date.now(), to: null, commit: head(), tree, done: doneTasks() });
    console.log(`measuring '${l}' in ${slash(MAIN)}; end it with: node tools/meter.mjs stop`); break;
  }
  case 'stop': {
    const o = open(), l = args[0] ? label(args[0]) : o.length === 1 ? o[0].label : fail('no measurement is running');
    const m = read(fileOf(l)) ?? fail(`no measurement '${l}'`); if (m.to) fail(`'${l}' has already ended`);
    m.to = Date.now(); m.result = await measure(m.from, m.to); m.work = workSince(m); m.quality = {};
    if (opt.gate) m.quality.Gate = quality('tools/gate.sh --all', ['bash', 'tools/gate.sh', '--all']);
    if (opt.check) m.quality.Check = quality(opt.check);
    write(l, m); print(m); break;
  }
  case 'show': {
    if (args[0]) {
      const m = read(fileOf(label(args[0]))) ?? fail(`no measurement '${args[0]}'`);
      if (!m.to) { m.running = true; m.to = Date.now(); m.result = await measure(m.from, m.to); m.work = workSince(m); }
      print(m); break;
    }
    const to = time(opt.until, Date.now()), days = Number(opt.days ?? 7);
    if (!(days > 0)) fail('--days needs a number');
    const from = time(opt.since, to - days * 86400000);
    print({ from, to, result: await measure(from, to) }); break;
  }
  case 'compare': if (args.length !== 2) fail('compare needs two sides: compare <base> <other>'); compare(args[0], args[1]); break;
  default: {
    const src = fs.readFileSync(fileURLToPath(import.meta.url), 'utf8').split('\n').slice(1);
    console.log(src.slice(0, src.findIndex(l => !l.startsWith('//'))).map(l => l.slice(3)).join('\n')); process.exit(cmd === 'help' ? 0 : 2);
  }
}
