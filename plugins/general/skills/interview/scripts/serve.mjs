import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';

const [file, port = '0', ...extra] = process.argv.slice(2);
if (!file || extra.length) {
  console.error('Usage: node scripts/serve.mjs OUT_HTML [PORT]');
  process.exit(1);
}

const server = createServer(async (req, res) => {
  if (new URL(req.url, 'http://x').pathname !== '/') {
    res.writeHead(404, { 'content-type': 'text/plain; charset=utf-8' }).end('Not found');
    return;
  }
  try {
    const html = await readFile(file);
    res.writeHead(200, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' }).end(html);
  } catch (error) {
    res.writeHead(500, { 'content-type': 'text/plain; charset=utf-8' }).end(error.message);
  }
});

server.listen(Number(port), '127.0.0.1', () => {
  console.log('http://127.0.0.1:' + server.address().port + '/');
});
