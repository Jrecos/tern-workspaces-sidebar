import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const plugin = fileURLToPath(new URL('../', import.meta.url));
const line = value => JSON.stringify(value) + '\n';

function recording(parent) {
  const cards = [['Review', 'failed'], ['Survey', 'running'], ['Result', 'done'], ['Missing', 'stopped']]
    .map(([ref, status]) => ({ id: ref, k: 'row', p: { role: 'omp.tray.card', item: 'agent', ref, status } }));
  const ops = ['main', 'dock', 'layer'].map(id => ['add', id, 's:1', null, { id, k: 'col' }]);
  ops.push(['add', 'tray', 'dock', null, { id: 'tray', k: 'row', p: { role: 'omp.tray' }, c: cards }]);
  ops.push(['add', 'composer', 'dock', null, { id: 'composer', k: 'col', p: { role: 'omp.editor' },
    c: [{ id: 'draft', k: 'editor', p: { text: 'Unsent draft' } }] }]);
  return [
    ['q', { q: 'hello', v: [1], app: 'omp', features: ['send'] }],
    ['o', { id: 's:1', mode: 'inline', title: 'omp', role: 'omp.session' }],
    ['osc', `1337;SetUserVar=omp_session_file=${Buffer.from(parent).toString('base64')}`],
    ['f', { sf: 's:1', s: 1, ops }],
  ].map(([verb, body], t) => line({ t, dir: 'out', verb, body })).join('');
}

test('worker clicks return to the existing OMP pane without creating another pane', { timeout: 30000 }, async t => {
  const home = mkdtempSync(join(tmpdir(), 'worker-summon-'));
  const parent = join(home, '2026-01-01T00-00-00-000Z_11111111-1111-4111-8111-111111111111.jsonl');
  const file = join(home, 'tray.jsonl');
  writeFileSync(file, recording(parent));
  const control = ['--control', join(home, 'socket')];
  const env = { ...process.env, HOME: home, XDG_CONFIG_HOME: join(home, 'config'), TERN_AGENT_RUNTIME_DIR: join(home, 'runtime') };
  for (const key of ['TERN_PANE', 'TERN_WINDOW_KEY', 'TERN_DAEMON_SOCKET']) delete env[key];
  const server = spawn('tern', ['serve', ...control, '--out', home], { env, cwd: home });
  t.after(() => { server.kill(); rmSync(home, { recursive: true, force: true }); });
  let startup = '';
  for await (const chunk of server.stderr.iterator({ destroyOnReturn: false })) {
    startup += chunk;
    if (startup.includes('serving')) break;
  }
  server.stderr.resume();
  const ctl = (...args) => JSON.parse(execFileSync('tern', ['ctl', ...control, ...args], { env, encoding: 'utf8', timeout: 4000 }));
  const tree = selector => ctl('tree', selector).nodes;
  const click = selector => { ctl('click', selector); ctl('wait', '350'); };
  symlinkSync(plugin, join(home, 'plugin'), 'dir');
  ctl('plugins', 'load', './plugin');
  ctl('tabs', 'vertical');
  ctl('surface-play', './tray.jsonl');
  ctl('wait', '800');
  const workers = tree('.ws-worker');
  assert.equal(workers.length, 4);
  const state = () => ctl('state');
  const before = state();
  const owner = before.focused.id;
  ctl('tab', 'new');
  ctl('wait', '300');
  const other = state();
  assert.notEqual(other.focused.id, owner);
  for (const row of ['.ws-running', '.ws-failed', '.ws-done', '.ws-stopped']) {
    ctl('tab', '2');
    ctl('wait', '300');
    assert.equal(state().focused.id, other.focused.id);
    click(row);
    const after = state();
    assert.equal(after.focused.id, owner);
    assert.equal(after.tabs.length, other.tabs.length);
    assert.deepEqual(after.tabs.map(tab => tab.panes), other.tabs.map(tab => tab.panes));
  }
  function updateSurvey(sequence, status) {
    const body = { sf: 's:1', s: sequence, ops: [['set', 'Survey', { status }]] };
    writeFileSync(file, line({ t: 0, dir: 'out', verb: 'f', body }));
    ctl('surface-play', './tray.jsonl');
    ctl('tab', '2');
    ctl('wait', '300');
    ctl('tab', '1');
    ctl('wait', '300');
  }
  updateSurvey(2, 'done');
  assert.equal(tree('.ws-worker').length, 0);
  click('.ws-toggle');
  assert.equal(tree('.ws-done').length, 2);
  updateSurvey(3, 'done');
  assert.equal(tree('.ws-worker').length, 4);
  click('.ws-toggle');
  updateSurvey(4, 'queued');
  assert.equal(tree('.ws-queued').length, 1);
  updateSurvey(5, 'failed');
  assert.equal(tree('.ws-worker').length, 0);
  click('.ws-toggle');
  assert.equal(tree('.ws-failed').length, 2);
  const exited = once(server, 'exit');
  ctl('quit');
  await exited;
});
