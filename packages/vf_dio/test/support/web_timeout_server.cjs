const http = require('node:http');
const fs = require('node:fs');
const compiledFixture = process.argv[2];
if (!compiledFixture || !fs.existsSync(compiledFixture)) {
  throw new Error('Pass the compiled browser fixture JavaScript file.');
}
const observations = [];
const delay = 1450;

function probe(req, res, name) {
  const [mode, phase] = name.split('/');
  const entry = {
    name, auth: req.headers.authorization === 'Bearer synthetic-loopback',
    started: Date.now(), headersSent: false, bodyPrefixSent: false,
    releaseAttempted: false, closedBeforeFinish: false,
  };
  observations.push(entry);
  res.on('close', () => {
    if (!res.writableFinished) entry.closedBeforeFinish = true;
  });
  if (mode === 'fetch' && !entry.auth || mode === 'xhr' && entry.auth) {
    res.writeHead(400);
    res.end('unexpected fixture authentication');
    return;
  }
  if (phase === 'redirect') {
    res.writeHead(302, {Location: '/unexpected-redirect'});
    res.end();
    return;
  }
  res.setHeader('content-type', 'text/plain');
  res.setHeader('x-content-type-options', 'nosniff');
  if (phase === 'body') {
    const prefix = 'x'.repeat(4096);
    res.setHeader('content-length', prefix.length + 4);
    res.flushHeaders();
    entry.headersSent = true;
    res.write(prefix);
    entry.bodyPrefixSent = true;
    setTimeout(() => {
      entry.releaseAttempted = true;
      if (!res.destroyed) res.end('late');
    }, delay);
    return;
  }
  const deliver = () => {
    entry.releaseAttempted = true;
    if (res.destroyed) return;
    entry.headersSent = true;
    res.end(phase === 'fast' ? 'ok' : 'late');
  };
  if (phase === 'fast') deliver();
  else setTimeout(deliver, delay);
}

const server = http.createServer((req, res) => {
  const path = new URL(req.url, 'http://localhost').pathname;
  res.setHeader('cache-control', 'no-store');
  if (path.startsWith('/probe/')) return probe(req, res, path.slice(7));
  if (path === '/observations') {
    res.setHeader('content-type', 'application/json');
    res.end(JSON.stringify(observations));
    return;
  }
  if (path === '/unexpected-redirect') {
    observations.push({name: 'unexpected-redirect'});
    res.end('redirect followed');
    return;
  }
  if (path === '/favicon.ico') {
    res.writeHead(204);
    res.end();
    return;
  }
  if (path === '/timeout.js') {
    res.setHeader('content-type', 'application/javascript');
    fs.createReadStream(compiledFixture).pipe(res);
    return;
  }
  if (path === '/') {
    res.setHeader('content-type', 'text/html; charset=utf-8');
    res.end(`<!doctype html><html lang="en"><meta charset="utf-8">
<title>VF browser timeout fixture</title>
<h1>VF browser timeout fixture</h1><button id="start" disabled>Run timeout checks</button>
<pre id="result" aria-live="polite">Starting fixture</pre>
<script>
const start = document.querySelector('#start');
const result = document.querySelector('#result');
window.vfShowTimeoutResult = value => {
  const parsed = JSON.parse(value);
  result.textContent = parsed.state === 'ready' ? 'Fixture ready' : JSON.stringify(parsed, null, 2);
  start.disabled = parsed.state !== 'ready';
  document.body.dataset.state = parsed.state;
};
start.onclick = () => {
  start.disabled = true;
  result.textContent = 'Running timeout checks';
  window.vfStartTimeoutProbe();
};
</script><script defer src="/timeout.js"></script></html>`);
    return;
  }
  res.writeHead(404);
  res.end();
});
server.listen(0, '127.0.0.1', () => console.log(server.address().port));
