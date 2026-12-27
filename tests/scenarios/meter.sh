# tools/meter.mjs on made-up transcripts: duplicates, copies, subagents, foreign repos, human pauses
command -v node >/dev/null || { echo "  pass skipped: no node"; return 0; }
project; echo 'claude2 claude -image -' >> tools/lanes.conf; git commit -qam lane
export CLAUDE_CONFIG_DIR=$T/cc CODEX_HOME=$T/cx
cat > "$T/make.cjs" <<'JS'
const fs = require('fs'), path = require('path'), [, , cc, cx, app] = process.argv;
const at = s => new Date(Date.parse('2026-01-10T10:00:00Z') + s * 1000).toISOString();
const put = (cwd, rel, list) => { const f = path.join(cc, 'projects', cwd.replace(/[^a-zA-Z0-9]/g, '-'), rel); fs.mkdirSync(path.dirname(f), { recursive: true }); fs.writeFileSync(f, list.map(x => JSON.stringify({ cwd, ...x })).join('\n') + '\n{"broken'); };
const ask = (s, text, sdk) => ({ type: 'user', timestamp: at(s), entrypoint: sdk ? 'sdk-cli' : 'cli', message: { content: text } });
const tool = s => ({ type: 'user', timestamp: at(s), message: { content: [{ type: 'tool_result' }] } });
const ans = (s, id, out, stop, model = 'claude-opus-5-5', write = 1e5) => ({ type: 'assistant', timestamp: at(s), message: { id, model, stop_reason: stop, usage: { input_tokens: 0, cache_creation_input_tokens: write, cache_read_input_tokens: 1e6, output_tokens: out, cache_creation: { ephemeral_1h_input_tokens: write, ephemeral_5m_input_tokens: 0 } } } });
// interactive: 60 s of work, 600 s of a person thinking, 30 s of work; request a is written twice
const one = [ask(0, 'build it'), ans(20, 'a', 5, 'tool_use'), ans(21, 'a', 1e4, 'tool_use'), tool(50), ans(60, 'b', 1e4, 'end_turn'), ask(660, 'go on'), ans(690, 'c', 1e4, 'end_turn')];
put(app, 's1.jsonl', one);
put(app, 's1/subagents/agent-1.jsonl', [ans(30, 'd', 1e4, 'end_turn', 'claude-haiku-5-5', 0)]);
fs.writeFileSync(path.join(cc, 'projects', app.replace(/[^a-zA-Z0-9]/g, '-'), 's1/subagents/agent-1.meta.json'), '{"agentType":"test-runner"}');
// a worktree lane, at the same time for 30 s; it carries a copy of request a
put(app + '-claude2', 's2.jsonl', [ask(30, '<command-name>/next-task</command-name>', 1), one[2], ans(90, 'e', 1e4, 'end_turn', 'mystery-1')]);
put(app + '-other', 's3.jsonl', [ask(0, 'x'), ans(9, 'f', 1e4, 'end_turn')]);   // another repository with a similar name
put(app, 's4.jsonl', [ask(-900, 'x'), ans(-800, 'g', 1e4, 'end_turn')]);          // before the window
const n = (s, t) => ({ type: 'event_msg', timestamp: at(s), payload: { type: 'token_count', info: { total_token_usage: { total_tokens: t }, last_token_usage: { input_tokens: 100, cached_input_tokens: 60, output_tokens: 10 } } } });
const d = path.join(cx, 'sessions/2026/01/10'); fs.mkdirSync(d, { recursive: true });
fs.writeFileSync(path.join(d, 'rollout-1.jsonl'), [{ type: 'session_meta', timestamp: at(100), payload: { id: 'x1', cwd: app, source: 'exec' } }, { type: 'turn_context', payload: { model: 'gpt-x' } }, n(110, 110), n(111, 110), n(120, 220)].map(x => JSON.stringify(x)).join('\n'));
JS
app=$(node -p 'process.cwd()'); node "$T/make.cjs" "$CLAUDE_CONFIG_DIR" "$CODEX_HOME" "$app"
m() { node tools/meter.mjs "$@"; }
m show --json --since 2026-01-10T10:00:00Z --until 2026-01-10T11:00:00Z > "$T/r.json"
q() { node -e 'const r=JSON.parse(require("fs").readFileSync(process.argv[1])).result,t=r.total;console.log(eval(process.argv[2]))' "$T/r.json" "$1"; }
check "every request once, foreign and older ones not" '[ "$(q "[r.sessions,t.requests,t.output].join()")" = "3,7,50020" ]'
# 3 opus requests: 0.8 write + 0.2 read + 0.2 output; haiku prompt over 100k: 0.05 + 0.025
check "cost per kind of token, long haiku prompt" '[ "$(q "t.usd.toFixed(4)")" = 3.6750 ]'
check "unknown models are reported, not guessed" '[ "$(q "[r.byModel[\"mystery-1\"].usd,t.unpriced].join()")" = "0,1110220" ]'
check "a person thinking is no work, parallel work counts once" '[ "$(q "[r.time.busy,r.time.agents].map(x=>x/1000).join()")" = "140,170" ]'
check "by purpose" '[ "$(q "Object.keys(r.byKind).sort().join()")" = "other session,subagent test-runner,worker,worker (codex)" ]'
m start base >/dev/null; check "one measurement at a time" '! m start other 2>/dev/null'
mkdir -p src; echo x > src/a; git add -A; git commit -qm a; m stop --gate --check "exit 3" > "$T/stop.txt"
check "stop records the work and the checks" 'grep -q "1 commits, 1 files, +1 -0" "$T/stop.txt" && grep -q "^Gate *PASS" "$T/stop.txt" && grep -q "^Check *FAIL (exit 3)" "$T/stop.txt"'
for x in a:10 b:20 c:30 l1:5 l2:6; do node -e 'const fs=require("fs"),[,l,c]=process.argv,m=JSON.parse(fs.readFileSync("logs/meter/base.json"));m.label=l;m.quality={};m.result.total.usd=+c;fs.writeFileSync("logs/meter/"+l+".json",JSON.stringify(m))' ${x%:*} ${x#*:}; done
m compare a,b,c l1,l2 > "$T/cmp.txt"
check "compare: medians, change, warnings" 'grep -qE "cost.*20\.00.*5\.50.*-73%" "$T/cmp.txt" && grep -q "l1: no quality check" "$T/cmp.txt" && grep -q "fewer than 3" "$T/cmp.txt"'
