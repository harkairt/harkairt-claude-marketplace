#!/usr/bin/env node
import { readFileSync, writeFileSync, readdirSync, unlinkSync, realpathSync, mkdirSync } from 'node:fs';
import { basename, dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

export const TEMPLATE_PATH = fileURLToPath(new URL('../assets/board.html', import.meta.url));

const USAGE = [
  'usage: node build.mjs check <board.json>                validate the board',
  '       node build.mjs page <board.json> <out.html>      write the page to publish (data in the database)',
  '       node build.mjs preview <board.json> <out.html>   write a local page with the data embedded',
  '       node build.mjs fold <board.json> <inbox-dir>     apply the inbox entries to the board, then delete their files',
].join('\n');

export function extractScript(html, id) {
  const re = new RegExp(`<script\\b[^>]*\\bid="${id}"[^>]*>([\\s\\S]*?)</script>`);
  const m = re.exec(html);
  return m ? m[1] : null;
}

export function loadCore(html = readFileSync(TEMPLATE_PATH, 'utf8')) {
  const source = extractScript(html, 'board-core');
  if (source === null) throw new Error('no <script id="board-core"> in the template');
  const context = vm.createContext({});
  vm.runInContext(source, context, { filename: 'board-core.js' });
  const raw = context.BoardCore;
  const core = {};
  // Results come from another realm; cloning makes deepStrictEqual and instanceof work on them.
  for (const [name, fn] of Object.entries(raw)) {
    core[name] = (...args) => structuredClone(fn(...args));
  }
  return core;
}

export function findOverlaps(cards) {
  const pairs = [];
  cards.forEach((p, i) => {
    for (const q of cards.slice(i + 1)) {
      const apart = p.x + p.width <= q.x || q.x + q.width <= p.x || p.y + p.height <= q.y || q.y + q.height <= p.y;
      if (!apart) pairs.push([p.id, q.id]);
    }
  });
  return pairs;
}

function escapeHtml(text) {
  return String(text)
    .replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c])
    .replace(/[^\x00-\x7f]/gu, (c) => `&#x${c.codePointAt(0).toString(16)};`);
}

export function renderPage(template, board, data = board) {
  const json = JSON.stringify(data, null, 2)
    .replace(/<\//g, '<\\/')
    .replace(/<!--/g, '\\u003c!--')
    .replace(/[^\x00-\x7f]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`);
  return template
    .replace(/(<script\b[^>]*\bid="board-data"[^>]*>)[\s\S]*?(<\/script>)/, (_, open, close) => `${open}\n${json}\n${close}`)
    .replace(/<title>[\s\S]*?<\/title>/, () => `<title>${escapeHtml(board.title)} board</title>`);
}

export function checkBoard(board, core) {
  const errors = core.validate(board);
  if (errors.length) return { errors };
  const placed = core.layout(board);
  const overlaps = findOverlaps(placed.nodes).map(([a, b]) => `layout error: cards "${a}" and "${b}" overlap`);
  if (overlaps.length) return { errors: overlaps };
  const columns = placed.nodes.reduce((max, n) => Math.max(max, n.col), -1) + 1;
  const counts = [
    core.plural(board.nodes.length, 'node'),
    core.plural(board.edges.length, 'edge'),
    core.plural((board.lanes ?? []).length, 'lane'),
    core.plural(columns, 'column'),
  ].join(', ');
  return { errors: [], summary: `${counts} · ${core.progressText(core.summarize(board))}` };
}

function readJson(file, what) {
  let text;
  try {
    text = readFileSync(file, 'utf8');
  } catch (e) {
    return { error: `cannot read ${file}: ${e.message}` };
  }
  try {
    return { value: JSON.parse(text) };
  } catch (e) {
    return { error: `the ${what} in ${file} is not valid JSON: ${e.message}` };
  }
}

function readChecked(file, template) {
  const { value: board, error } = readJson(file, 'board');
  if (error) return { errors: [error] };
  const { errors, summary } = checkBoard(board, loadCore(template));
  return { board, errors, summary };
}

export function check(file, template = readFileSync(TEMPLATE_PATH, 'utf8')) {
  const { errors, summary } = readChecked(file, template);
  if (errors.length) return { code: 1, lines: errors };
  return { code: 0, lines: [`ok: ${summary}`] };
}

export function writePage(file, out, { embed }, template = readFileSync(TEMPLATE_PATH, 'utf8')) {
  const { board, errors, summary } = readChecked(file, template);
  if (errors.length) return { code: 1, lines: errors };
  mkdirSync(dirname(resolve(out)), { recursive: true });
  writeFileSync(out, renderPage(template, board, embed ? board : null));
  return { code: 0, lines: [`ok: ${summary} → ${out}`] };
}

function readInbox(dir) {
  let names;
  try {
    names = readdirSync(dir).filter((name) => name.endsWith('.json')).sort();
  } catch (e) {
    return { errors: [`cannot read the inbox folder ${dir}: ${e.message}`] };
  }
  const entries = [];
  const errors = [];
  for (const name of names) {
    const { value, error } = readJson(join(dir, name), 'inbox entry');
    if (error) errors.push(error);
    else entries.push({ ...value, id: basename(name, '.json') });
  }
  return { entries, errors };
}

function describe({ node, kind, value, note }) {
  return `${node} ${kind} = ${value}${typeof note === 'string' && note.trim() ? `; note = ${note}` : ''}`;
}

function withoutPending(board) {
  return { ...board, nodes: board.nodes.map(({ pending, ...node }) => node) };
}

export function fold(file, inboxDir, template = readFileSync(TEMPLATE_PATH, 'utf8')) {
  const { value: board, error } = readJson(file, 'board');
  if (error) return { code: 1, lines: [error] };
  const inbox = readInbox(inboxDir);
  if (inbox.errors.length) return { code: 1, lines: inbox.errors };

  const core = loadCore(template);
  const before = checkBoard(board, core);
  if (before.errors.length) return { code: 1, lines: [...before.errors, `not folded: ${file} is not valid`] };
  const entries = core.sortInbox(inbox.entries);
  const lines = entries.map((entry) => {
    const problem = core.inboxProblem(board, entry);
    return problem ? `ignored ${entry.id}: ${problem}` : `folded ${entry.id}: ${describe(entry)}`;
  });
  const next = withoutPending(core.applyInbox(board, entries));
  const { errors } = checkBoard(next, core);
  if (errors.length) return { code: 1, lines: [...lines, ...errors, `not written: ${file} would not be valid`] };

  if (entries.length) writeFileSync(file, `${JSON.stringify(next, null, 2)}\n`);
  for (const entry of entries) unlinkSync(join(inboxDir, `${entry.id}.json`));
  return { code: 0, lines: [...lines, `processed: ${entries.map((e) => e.id).join(' ')}`.trimEnd()] };
}

function main(args) {
  const [command, ...rest] = args;
  const paths = rest.map((p) => resolve(p));
  let result;
  if (command === 'check' && paths.length === 1) result = check(paths[0]);
  else if (command === 'page' && paths.length === 2) result = writePage(paths[0], paths[1], { embed: false });
  else if (command === 'preview' && paths.length === 2) result = writePage(paths[0], paths[1], { embed: true });
  else if (command === 'fold' && paths.length === 2) result = fold(paths[0], paths[1]);
  else {
    console.error(USAGE);
    return 2;
  }
  for (const line of result.lines) (result.code === 0 ? console.log : console.error)(line);
  return result.code;
}

if (process.argv[1] && realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url))) {
  process.exitCode = main(process.argv.slice(2));
}
