import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdtemp, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const script = fileURLToPath(new URL('./serve.mjs', import.meta.url));

test('serves the file at / and re-reads it, 404 elsewhere', async (t) => {
  const file = join(await mkdtemp(join(tmpdir(), 'serve-')), 'page.html');
  await writeFile(file, '<p>one</p>');
  const child = spawn(process.execPath, [script, file]);
  t.after(() => child.kill());

  const [line] = await once(child.stdout, 'data');
  const url = line.toString().trim();
  assert.match(url, /^http:\/\/127\.0\.0\.1:\d+\/$/);

  const page = await fetch(url);
  assert.equal(page.status, 200);
  assert.equal(page.headers.get('content-type'), 'text/html; charset=utf-8');
  assert.equal(await page.text(), '<p>one</p>');

  await writeFile(file, '<p>two</p>');
  assert.equal(await (await fetch(url)).text(), '<p>two</p>');

  const missing = await fetch(url + 'x');
  assert.equal(missing.status, 404);
  await missing.text();
});
