import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// Adds a versioned, static-only app shell to a local Commerce release build.
void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln(
      'Usage: prepare_commerce_offline_web.dart <Commerce build/web>',
    );
    exitCode = 64;
    return;
  }
  final root = Directory(args.single).absolute;
  final index = File('${root.path}/index.html');
  final worker = File('${root.path}/vf-commerce-shell.js');
  final manifest = File('${root.path}/version.json');
  final version =
      jsonDecode(manifest.readAsStringSync()) as Map<String, Object?>;
  if (version['app_name'] != 'vf_commerce' ||
      !index.existsSync() ||
      worker.existsSync()) {
    throw StateError('Select a fresh built Commerce Web directory.');
  }

  final html = index.readAsStringSync();
  if (!html.contains('</body>') || html.contains('vf-commerce-shell.js')) {
    throw const FormatException('Unexpected Commerce entry document.');
  }
  final bootstrap = File('${root.path}/flutter_bootstrap.js')
      .readAsStringSync();
  if (RegExp(r'serviceWorkerSettings:\s*\{\s*serviceWorkerVersion:')
      .hasMatch(bootstrap)) {
    throw const FormatException(
      'Build with --pwa-strategy=none to use this shell.',
    );
  }
  final app = html.replaceFirst('</body>', '''  <script>
    if (window.isSecureContext && 'serviceWorker' in navigator) {
      navigator.serviceWorker.register('vf-commerce-shell.js');
    }
  </script>
</body>''');
  final files = <String, String>{};
  const roots = {'assets', 'canvaskit', 'icons'};
  const entries = {
    'index.html',
    'main.dart.js',
    'flutter_bootstrap.js',
    'flutter.js',
    'favicon.png',
    'manifest.json',
    'version.json',
  };
  for (final entry in root.listSync(recursive: true, followLinks: false)) {
    final relative = entry.path
        .substring(root.path.length + 1)
        .replaceAll(Platform.pathSeparator, '/');
    if (!entries.contains(relative) &&
        !roots.contains(relative.split('/').first)) {
      continue;
    }
    if (entry is Link) throw StateError('Offline assets cannot be links.');
    if (entry is! File || relative.endsWith('.map')) continue;
    if (!RegExp(r'^[-A-Za-z0-9._/]+$').hasMatch(relative) ||
        entry.lengthSync() > 64 * 1024 * 1024 ||
        files.length >= 512) {
      throw StateError('Unexpected offline asset path or size.');
    }
    files[relative] = sha256
        .convert(
          relative == 'index.html' ? utf8.encode(app) : entry.readAsBytesSync(),
        )
        .toString();
  }
  if (!files.keys.toSet().containsAll(entries)) {
    throw StateError('The compiled offline app shell is incomplete.');
  }
  final paths = files.keys.toList()..sort();
  final hash = sha256.convert(
    utf8.encode(
      jsonEncode([
        for (final path in paths) [path, files[path]],
      ]),
    ),
  );
  worker.writeAsStringSync('''
const paths = ${jsonEncode(paths)};
const scope = self.registration.scope;
const prefix = "vf-commerce-shell:" + scope + ":";
const cacheName = prefix + "$hash";
const assets = paths.map((path) => new URL(path, scope).href);
const known = new Set(assets);
const index = new URL("index.html", scope).href;

self.addEventListener("install", (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(cacheName);
    await cache.addAll(assets.map((url) => new Request(url, {cache: "reload"})));
  })());
});

self.addEventListener("activate", (event) => {
  event.waitUntil((async () => {
    const names = await caches.keys();
    await Promise.all(names.filter((name) =>
      name.startsWith(prefix) && name !== cacheName
    ).map((name) => caches.delete(name)));
    await self.clients.claim();
  })());
});

self.addEventListener("fetch", (event) => {
  if (event.request.method !== "GET") return;
  const url = new URL(event.request.url);
  // Only the shell navigation and exact compiled assets can be served here.
  // Requests for API data, auth, or any other URL use the browser network.
  const key = event.request.mode === "navigate" && url.href === scope
    ? index
    : event.request.url;
  if (!known.has(key)) return;
  event.respondWith((async () => {
    const cache = await caches.open(cacheName);
    return await cache.match(key) ?? await fetch(event.request);
  })());
});
''', flush: true);
  index.writeAsStringSync(app, flush: true);
  stdout.writeln(jsonEncode({'sha256': '$hash', 'files': files.length}));
}
