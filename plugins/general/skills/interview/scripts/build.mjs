import { readFile, writeFile } from 'node:fs/promises';

const coreTag = '<script src="core.js"></script>';
const url = (path) => new URL(path, import.meta.url);

async function build() {
  const [flag, ...extra] = process.argv.slice(2);
  const check = flag === '--check';
  if (extra.length || (flag !== undefined && !check)) {
    throw new Error('Usage: node scripts/build.mjs [--check]');
  }

  const [page, core] = await Promise.all([
    readFile(url('../src/page.html'), 'utf8'),
    readFile(url('../src/core.js'), 'utf8')
  ]);
  if (page.split(coreTag).length !== 2) throw new Error('Expected exactly one core.js script tag in src/page.html.');

  const html = page.replace(coreTag, () => '<script>\n' + core.trimEnd() + '\n</script>');
  const template = url('../template.html');
  if (check) {
    const current = await readFile(template, 'utf8').catch((error) => {
      if (error.code === 'ENOENT') return null;
      throw error;
    });
    if (html !== current) throw new Error('template.html is stale. Run node scripts/build.mjs.');
  } else {
    await writeFile(template, html, 'utf8');
  }
}

try {
  await build();
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
