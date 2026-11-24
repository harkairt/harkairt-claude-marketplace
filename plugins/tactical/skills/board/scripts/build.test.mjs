import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, writeFileSync, mkdtempSync, mkdirSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { extractScript, loadCore } from './build.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const BUILD = join(HERE, 'build.mjs');
const example = JSON.parse(readFileSync(join(HERE, '../assets/example.json'), 'utf8'));
const EXAMPLE_OK = 'ok: 42 nodes, 64 edges, 3 lanes, 11 columns \u00b7 15/40 done \u00b7 3 active \u00b7 1 can start \u00b7 1 blocked \u00b7 3 open decisions \u00b7 1 unanswered';

function run(...args) {
  const r = spawnSync(process.execPath, [BUILD, ...args], { encoding: 'utf8' });
  return { code: r.status, out: r.stdout + r.stderr };
}

function boardFile(content) {
  const dir = mkdtempSync(join(tmpdir(), 'tactical-board-'));
  const file = join(dir, 'board.json');
  writeFileSync(file, typeof content === 'string' ? content : JSON.stringify(content));
  return { dir, file };
}

test('checks the example, then writes the publishable page and the local preview', () => {
  const data = structuredClone(example);
  data.nodes.find((n) => n.id === 'api-endpoint').detail = 'Ends with </script> on purpose \u2713';
  const { dir, file } = boardFile(data);

  const check = run('check', file);
  assert.equal(check.code, 0, check.out);
  assert.equal(check.out.trim(), EXAMPLE_OK);

  const page = join(dir, 'page.html');
  const built = run('page', file, page);
  assert.equal(built.code, 0, built.out);
  assert.equal(built.out.trim(), `${EXAMPLE_OK} \u2192 ${page}`);
  const pageHtml = readFileSync(page, 'utf8');
  assert.match(pageHtml, /<title>Offline notes board<\/title>/);
  assert.equal(extractScript(pageHtml, 'board-data').trim(), 'null');
  assert.match(pageHtml, /^[\x00-\x7f]*$/);

  const preview = join(dir, 'preview.html');
  const previewed = run('preview', file, preview);
  assert.equal(previewed.code, 0, previewed.out);
  const previewHtml = readFileSync(preview, 'utf8');
  assert.match(previewHtml, /<title>Offline notes board<\/title>/);
  const embedded = extractScript(previewHtml, 'board-data');
  assert.match(embedded, /Ends with <\\\/script> on purpose \\u2713/);
  assert.deepEqual(JSON.parse(embedded), data);
  assert.match(previewHtml, /^[\x00-\x7f]*$/);
});

test('accepts a clarify card that is asked but has no answer yet', () => {
  const { file } = boardFile({
    title: 'Ask',
    updated: '2026-11-24',
    nodes: [
      { id: 'start', type: 'start', title: 'Start' },
      { id: 'ask', type: 'clarify', title: 'Retention period', status: 'done', question: 'How long may notes stay?' },
      { id: 'goal', type: 'goal', title: 'Goal' },
    ],
    edges: [{ from: 'start', to: 'ask' }, { from: 'ask', to: 'goal' }],
  });

  const check = run('check', file);

  assert.equal(check.code, 0, check.out);
  assert.match(check.out, /1 unanswered/);
});

test('a pending card passes its id to every card downstream, but not to cards before or beside it', () => {
  const board = structuredClone(example);
  board.nodes.find((n) => n.id === 'app-queue').pending = true;

  const upstream = loadCore().pendingUpstream(board);

  assert.deepEqual(upstream['app-sync-client'], ['app-queue']);
  assert.deepEqual(upstream['api-endpoint'], []);
  assert.equal(upstream['app-queue'], undefined);
});

test('folds the inbox entries into the board and deletes their files, but changes nothing when the result is invalid', () => {
  const { dir, file } = boardFile(example);
  const inbox = join(dir, 'inbox');
  mkdirSync(inbox);
  const entry = (id, data) => writeFileSync(join(inbox, `${id}.json`), JSON.stringify(data));
  entry('b', { node: 'web-queue', kind: 'status', value: 'done', at: '2026-11-23T10:05:00.000Z' });
  entry('a', { node: 'storage-limit', kind: 'decision', value: 'Last 200 notes', note: 'Keeps IndexedDB small', at: '2026-11-23T10:00:00.000Z' });
  entry('c', { node: 'ghost', kind: 'status', value: 'active', at: '2026-11-23T09:00:00.000Z' });

  const folded = run('fold', file, inbox);

  assert.equal(folded.code, 0, folded.out);
  assert.equal(folded.out.trim(), [
    'ignored c: unknown node ghost',
    'folded a: storage-limit decision = Last 200 notes; note = Keeps IndexedDB small',
    'folded b: web-queue status = done',
    'processed: c a b',
  ].join('\n'));
  const expected = structuredClone(example);
  Object.assign(expected.nodes.find((n) => n.id === 'storage-limit'), { status: 'done', decision: 'Last 200 notes', note: 'Keeps IndexedDB small' });
  expected.nodes.find((n) => n.id === 'web-queue').status = 'done';
  assert.equal(readFileSync(file, 'utf8'), `${JSON.stringify(expected, null, 2)}\n`);
  assert.deepEqual(readdirSync(inbox), []);

  entry('d', { node: 'app-apply', kind: 'status', value: 'blocked', at: '2026-11-23T11:00:00.000Z' });
  const before = readFileSync(file, 'utf8');

  const failed = run('fold', file, inbox);

  assert.equal(failed.code, 1, failed.out);
  assert.match(failed.out, /node "app-apply": status is blocked, so add a "note"/);
  assert.equal(readFileSync(file, 'utf8'), before);
  assert.deepEqual(readdirSync(inbox), ['d.json']);
});
