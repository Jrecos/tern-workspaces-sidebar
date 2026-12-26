import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { chmodSync, mkdirSync, mkdtempSync, rmSync, symlinkSync, watch, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const plugin = fileURLToPath(new URL('../', import.meta.url));
const lead = '11111111-1111-4111-8111-111111111111';
const workers = ['22222222-2222-4222-8222-222222222222', '33333333-3333-4333-8333-333333333333'];

const fixture = `#!${process.execPath}
if (process.stdin.isTTY) process.stdin.setRawMode(true);
const id = process.argv.find(arg => arg.startsWith('--session-id=')).slice(13);
const title = id.startsWith('1') ? 'Fixture lead' : 'Fixture worker ' + id[0];
const send = (verb, body) => process.stdout.write('\\x1b_tsp;' + verb + ';' + JSON.stringify(body) + '\\x1b\\\\');
process.stdout.write('\\x1b]2;' + title + '\\x07');
process.stdout.write('\\x1b]1337;SetUserVar=omp_session_file=' + Buffer.from(process.cwd() + '/2026-01-01T00-00-00-000Z_' + id + '.jsonl').toString('base64') + '\\x07');
send('q', {q: 'hello', v: [1], app: 'omp', features: ['send']});
send('o', {id: 's:1', mode: 'inline', title, role: 'omp.session'});
send('f', {sf: 's:1', s: 1, ops: [['add', 'main', 's:1', null, {id: 'main', k: 'col', c: [{id: 'body', k: 'text', p: {text: title + ' offline transcript'}}]}], ['add', 'dock', 's:1', null, {id: 'dock', k: 'col', c: [{id: 'composer', k: 'col', p: {role: 'omp.editor'}, c: [{id: 'draft', k: 'editor', p: {text: 'Unsent ' + title}}]}]}], ['add', 'layer', 's:1', null, {id: 'layer', k: 'col'}]]});
process.stdin.resume();
`;

test('linked workers in separate tabs return to their lead without creating panes', { timeout: 30000 }, async t => {
  const home = mkdtempSync(join(tmpdir(), 'linked-worker-'));
  const socket = join(home, 'daemon');
  const control = ['--control', join(home, 'control')];
  const env = { ...process.env, HOME: home, XDG_CONFIG_HOME: join(home, 'config'), TERN_AGENT_RUNTIME_DIR: join(home, 'runtime'), TERN_DAEMON_SOCKET: socket };
  for (const key of ['TERN_PANE', 'TERN_WINDOW_KEY', 'OMPCODE']) delete env[key];
  const run = (...args) => execFileSync('tern', args, { env, cwd: home, encoding: 'utf8', timeout: 5000, stdio: ['ignore', 'pipe', 'pipe'] });
  const ctl = (...args) => JSON.parse(run('ctl', ...control, ...args));
  let window, daemon;
  t.after(async () => {
    if (window && window.exitCode === null && window.signalCode === null) {
      const exited = once(window, 'exit');
      window.kill();
      await exited;
    }
    if (daemon && daemon.exitCode === null && daemon.signalCode === null) {
      const exited = once(daemon, 'exit');
      daemon.kill();
      await exited;
    }
    rmSync(home, { recursive: true, force: true });
  });
  const executable = join(home, 'omp');
  writeFileSync(executable, fixture);
  chmodSync(executable, 0o700);
  const packages = run('plugin', 'dir').trim();
  assert.ok(packages.startsWith(home + '/'), 'plugins must remain inside the isolated HOME');
  mkdirSync(packages, { recursive: true });
  symlinkSync(plugin, join(packages, 'sidebar'), 'dir');
  const ready = new Promise(resolve => {
    const watcher = watch(home, (_event, name) => {
      if (name === 'daemon') { watcher.close(); resolve(); }
    });
    t.after(() => watcher.close());
  });
  daemon = spawn('tern', ['daemon', '--socket', socket], { env, cwd: home, stdio: 'ignore' });
  await ready;
  const launches = [JSON.parse(run('new', 'session', 'Linked fixture', '--json', '--cwd', home, '--', executable, `--session-id=${lead}`))];
  for (const id of workers) {
    launches.push(JSON.parse(run('new', 'tab', String(launches[0].session), '--json', '--cwd', home, '--', 'env', '-u', 'OMPCODE', `TERN_LEAD_SESSION=${lead}`, executable, `--session-id=${id}`, 'offline-brief')));
  }
  window = spawn('tern', control, { env, cwd: home, stdio: 'ignore' });
  let initial;
  const deadline = Date.now() + 10000;
  while (!initial) {
    try { initial = ctl('state'); }
    catch (error) {
      if (Date.now() >= deadline) throw error;
      await delay(50);
    }
  }
  ctl('tabs', 'vertical');
  ctl('wait', '800');
  for (const selector of ['button.btn.accent', '.mdl-cancel']) {
    if (ctl('tree', selector).nodes.some(node => ['Sign in with Stencil', 'Done'].includes(node.text))) {
      ctl('key', 'Escape');
      ctl('wait', '350');
    }
  }
  const panes = launches.map(launch => launch.block);
  assert.equal(ctl('state').focused.id, panes[0], 'background launches keep lead focus');
  for (let index = 0; index < 3; index++) {
    ctl('tab', String(index + 1));
    ctl('plugins', 'expect', JSON.stringify(index === 0 ? 'Fixture lead offline transcript' : `Fixture worker ${index + 1} offline transcript`));
    assert.equal(ctl('state').focused.id, panes[index]);
  }
  initial = ctl('state');
  assert.equal(initial.tabs.length, 3);
  assert.deepEqual(initial.tabs.map(tab => tab.panes), [1, 1, 1]);
  const rows = ctl('tree', '.ws-lead').nodes;
  assert.equal(rows.length, 3);
  assert.match(rows[0].title, /Lead.*\n2 workers/s);
  assert.deepEqual(rows.slice(1).map(row => row.text), ['Fixture worker 2', 'Fixture worker 3']);
  const unchanged = () => {
    const state = ctl('state');
    assert.equal(state.tabs.length, initial.tabs.length);
    assert.deepEqual(state.tabs.map(tab => tab.panes), initial.tabs.map(tab => tab.panes));
    return state;
  };
  ctl('tab', '1');
  ctl('wait', '300');
  const visiblePane = () => ctl('tree', '.tn-pane.on').nodes.find(node => node.rect[0] >= 0).rect;
  const full = visiblePane();
  for (let index = 0; index < workers.length; index++) {
    assert.equal(unchanged().focused.id, panes[0]);
    const row = ctl('tree', '.ws-lead').nodes.find(node => node.text === `Fixture worker ${index + 2}`);
    assert.ok(row, 'linked worker remains visible under its lead');
    const [x, y, width, height] = row.rect;
    ctl('click', String(x + width / 2), String(y + height / 2));
    ctl('wait', '350');
    assert.equal(unchanged().focused.id, panes[index + 1], 'click focuses the existing worker');
    const floating = visiblePane();
    for (const axis of [0, 1]) {
      assert.ok(floating[axis + 2] < full[axis + 2]);
      assert.ok(Math.abs(2 * (floating[axis] - full[axis]) + floating[axis + 2] - full[axis + 2]) <= 2);
    }
    if (index === 0) ctl('click', '[aria-label="Return to lead"]');
    else ctl('key', 'Ctrl+Alt+l');
    ctl('wait', '350');
    assert.equal(unchanged().focused.id, panes[0], 'return restores the existing lead');
    assert.deepEqual(visiblePane(), full);
  }
});
