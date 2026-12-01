import { readFile, writeFile } from 'node:fs/promises';
import core from '../src/core.js';

const titleTag = /^<title>[^<]*<\/title>/;
const dataTag = /(<script type="application\/json" id="interview-data">)[\s\S]*?(<\/script>)/;

async function fill() {
  const args = process.argv.slice(2);
  if (args.length !== 2) throw new Error('Usage: node scripts/fill.mjs QUESTIONS_JSON OUT_HTML');
  const [input, output] = args;
  const raw = await readFile(input, 'utf8');

  let data;
  try {
    data = JSON.parse(raw);
  } catch (error) {
    throw new Error('Invalid JSON in ' + input + ': ' + error.message);
  }

  const errors = core.validateInterview(data);
  if (errors.length) throw new Error(errors.join('\n'));

  const template = await readFile(new URL('../template.html', import.meta.url), 'utf8');
  if (!titleTag.test(template) || !dataTag.test(template)) {
    throw new Error('Missing title or interview-data tag in template.html.');
  }

  const title = data.title.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
  const json = JSON.stringify(data, null, 2).replaceAll('<', '\\u003c');
  const html = template
    .replace(titleTag, () => '<title>' + title + '</title>')
    .replace(dataTag, (_, open, close) => open + '\n' + json + '\n' + close);

  await writeFile(output, html, 'utf8');
}

try {
  await fill();
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
