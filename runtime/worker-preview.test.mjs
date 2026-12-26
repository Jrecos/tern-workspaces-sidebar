import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { appendFileSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const plugin = fileURLToPath(new URL('../', import.meta.url));
const line = value => JSON.stringify(value) + '\n';
const message = content => line({ type: 'message', message: { role: 'assistant', content } });

function recording(parent) {
  const cards = [['Review', 'failed'], ['Survey', 'running'], ['Result', 'done'], ['Missing', 'stopped']]
    .map(([ref, status]) => ({ id: ref, k: 'row', p: { role: 'omp.tray.card', item: 'agent', ref, status } }));
  const ops = ['main', 'dock', 'layer'].map(id => ['add', id, 's:1', null, { id, k: 'col' }]);
  ops.push(['add', 'tray', 'dock', null, { id: 'tray', k: 'row', p: { role: 'omp.tray' }, c: cards }]);
  return [
    ['o', { id: 's:1', mode: 'inline', title: 'omp', role: 'omp.session' }],
    ['osc', `1337;SetUserVar=omp_session_file=${Buffer.from(parent).toString('base64')}`],
    ['f', { sf: 's:1', s: 1, ops }],
  ].map(([verb, body], t) => line({ t, dir: 'out', verb, body })).join('');
}

test('worker clicks replace one live preview, including failed and unavailable sessions', { timeout: 20000 }, async t => {
  const home = mkdtempSync(join(tmpdir(), 'worker-preview-'));
  const stem = join(home, '.omp/agent/sessions/-tmp/2026-01-01T00-00-00-000Z_11111111-1111-4111-8111-111111111111');
  mkdirSync(stem, { recursive: true });
  const parent = stem + '.jsonl';
  const header = line({ type: 'session', parentSession: parent });
  writeFileSync(parent, line({ type: 'session' }));
  writeFileSync(join(stem, 'Review.jsonl'), header + line({ type: 'message', message: { role: 'assistant', errorMessage: 'Invalid schema' } }));
  const live = join(stem, 'Survey.jsonl');
  writeFileSync(live, header + message([{ type: 'thinking', thinking: 'private' }, { type: 'toolCall', name: 'read' }]));
  const result = join(stem, 'Result.jsonl');
  const largeTool = line({ type: 'message', message: { role: 'toolResult', content: 'x'.repeat(65536) } });
  writeFileSync(result, header + largeTool.repeat(64) + message('Report ready'));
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
  click('.ws-failed');
  assert.match(tree('.wp-preview')[0].text, /Invalid schema/);
  assert.equal(tree('.wp-preview-retry').length, 1);
  click('.ws-running');
  assert.equal(tree('.wp-preview').length, 1);
  assert.deepEqual(tree('.wp-preview-text').map(row => row.text), ['read called']);
  assert.equal(tree('.wp-preview-retry').length, 0);
  appendFileSync(live, message('Progress') + '{"type":');
  ctl('wait', '2300');
  assert.equal(tree('.wp-preview-text').at(-1).text, 'Progress');
  click('.ws-done');
  ctl('wait', '2300');
  assert.match(tree('.wp-preview')[0].text, /Report ready/);
  ctl('key', 'Escape');
  ctl('wait', '200');
  assert.equal(tree('.wp-preview').length, 0);
  click('.ws-stopped');
  assert.equal(tree('.wp-preview-error').length, 1);
  click('.wp-preview-close');
  assert.equal(tree('.wp-preview').length, 0);
  assert.deepEqual(tree('.ws-worker'), workers);
  writeFileSync(result, line({ type: 'session', parentSession: 'different' }) + message('Other session'));
  click('.ws-done');
  assert.equal(tree('.wp-preview-error').length, 1);
  assert.doesNotMatch(tree('.wp-preview')[0].text, /Other session/);
  click('.ws-failed');
  click('.wp-preview-retry');
  assert.equal(tree('.wp-preview').length, 0);
  const exited = once(server, 'exit');
  ctl('quit');
  await exited;
});
