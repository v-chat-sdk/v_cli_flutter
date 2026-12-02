const shellPrefix = 'vf1-2.03-shell-';
const activeCache = shellPrefix + new URL(self.location.href).searchParams.get('build');
let publicPaths;

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const response = await fetch('/_probe/shell-manifest.json', {cache: 'no-store'});
    if (!response.ok) throw new Error('Public shell manifest unavailable');
    const manifest = await response.json();
    const cache = await caches.open(activeCache);
    await cache.addAll(manifest);
    await cache.put('/_probe/shell-manifest.json', new Response(JSON.stringify(manifest)));
    publicPaths = new Set(manifest);
    await self.skipWaiting();
  })());
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      if (key.startsWith(shellPrefix) && key !== activeCache) await caches.delete(key);
    }
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url);
  if (url.origin !== self.location.origin || event.request.method !== 'GET' ||
      url.pathname.startsWith('/auth/') || url.pathname.startsWith('/_probe/')) return;
  event.respondWith((async () => {
    const cache = await caches.open(activeCache);
    publicPaths ??= new Set(await (await cache.match('/_probe/shell-manifest.json')).json());
    if (!publicPaths.has(url.pathname)) return fetch(event.request);
    return await cache.match(url.pathname) ?? fetch(event.request);
  })());
});
