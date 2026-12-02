const http = require('node:http');
const fs = require('node:fs');

const compiledFixture = process.argv[2];
if (!compiledFixture || !fs.existsSync(compiledFixture)) {
  throw new Error('Pass the compiled CORS fixture JavaScript file.');
}

const observed = [];
let pageOrigin;

function allowCors(res) {
  res.setHeader('access-control-allow-origin', pageOrigin);
  res.setHeader('vary', 'origin');
}

function json(res, status, body) {
  res.writeHead(status, {'content-type': 'application/json'});
  res.end(JSON.stringify(body));
}

const api = http.createServer(async (req, res) => {
  const path = new URL(req.url, 'http://localhost').pathname;
  const [, prefix, mode, phase] = path.split('/');
  if (prefix !== 'probe' || req.headers.origin !== pageOrigin) {
    json(res, 400, {error: 'unexpected fixture origin or path'});
    return;
  }
  const entry = {
    mode,
    phase,
    method: req.method,
    origin: req.headers.origin,
    requestedMethod: req.headers['access-control-request-method'] ?? null,
    requestedHeaders: req.headers['access-control-request-headers'] ?? null,
    contentType: req.headers['content-type'] ?? null,
    authenticated: req.headers.authorization === 'Bearer synthetic-cors',
    corsAllowed: req.method === 'OPTIONS' || phase !== 'blocked',
  };
  observed.push(entry);
  if (entry.corsAllowed) allowCors(res);
  if (req.method === 'OPTIONS') {
    res.setHeader('access-control-allow-methods', 'GET, POST, PATCH');
    res.setHeader('access-control-allow-headers', 'authorization, content-type');
    entry.status = 204;
    res.writeHead(entry.status);
    res.end();
    return;
  }
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const body = Buffer.concat(chunks).toString('utf8');
  const mediaType = entry.contentType?.split(';')[0].trim().toLowerCase();
  if (entry.authenticated !== (mode === 'fetch')) {
    entry.status = 400;
    json(res, entry.status, {error: 'unexpected fixture authorization'});
  } else if (phase === 'unauthorized' || phase === 'blocked') {
    entry.status = 401;
    json(res, entry.status, {error: 'fixture authorization rejected'});
  } else if (mediaType !== 'application/json') {
    entry.status = 415;
    json(res, entry.status, {error: 'fixture media type rejected'});
  } else if (phase === 'patch' && req.method === 'PATCH') {
    try {
      entry.body = JSON.parse(body);
    } catch {
      entry.status = 400;
      json(res, entry.status, {error: 'fixture expected a JSON body'});
      return;
    }
    entry.status = 200;
    json(res, entry.status, {accepted: true});
  } else {
    entry.status = 400;
    json(res, entry.status, {error: 'unexpected fixture method'});
  }
});

const page = http.createServer((req, res) => {
  const path = new URL(req.url, 'http://localhost').pathname;
  res.setHeader('cache-control', 'no-store');
  if (path === '/observations') {
    json(res, 200, {pageOrigin, apiOrigin: origin(api), requests: observed});
  } else if (path === '/cors.js') {
    res.setHeader('content-type', 'application/javascript');
    fs.createReadStream(compiledFixture).pipe(res);
  } else if (path === '/favicon.ico') {
    res.writeHead(204);
    res.end();
  } else if (path === '/') {
    res.setHeader('content-type', 'text/html; charset=utf-8');
    res.end(`<!doctype html><html lang="en"><meta charset="utf-8">
<title>VF cross-origin HTTP fixture</title>
<h1>VF cross-origin HTTP fixture</h1>
<button id="start" disabled>Run cross-origin checks</button>
<pre id="result" aria-live="polite">Starting fixture</pre>
<script>
const start = document.querySelector('#start');
const result = document.querySelector('#result');
window.vfCorsApiOrigin = ${JSON.stringify(origin(api))};
window.vfShowCorsResult = value => {
  const parsed = JSON.parse(value);
  result.textContent = parsed.state === 'ready' ? 'Fixture ready' : JSON.stringify(parsed, null, 2);
  start.disabled = parsed.state !== 'ready';
};
start.onclick = () => {
  start.disabled = true;
  result.textContent = 'Running cross-origin checks';
  window.vfStartCorsProbe();
};
</script><script defer src="/cors.js"></script></html>`);
  } else {
    res.writeHead(404);
    res.end();
  }
});

function origin(server) {
  return 'http://127.0.0.1:' + server.address().port;
}

api.listen(0, '127.0.0.1', () => {
  page.listen(0, '127.0.0.1', () => {
    pageOrigin = origin(page);
    console.log(JSON.stringify({pageOrigin, apiOrigin: origin(api)}));
  });
});
