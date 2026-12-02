import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef WebFixture = ({
  Future<void> Function() stop,
  Future<void> refreshArrived,
  void Function() releaseRefresh,
  int Function() ordinaryRequests,
});

Future<Map<String, Object?>> runWebRestart({
  required Directory root,
  required Directory evidence,
  required int originPort,
  required int apiPort,
}) async {
  final origin = 'http://127.0.0.1:$originPort';
  final profile = Directory('${evidence.path}/chrome-profile');
  final fixture = await serveWebFixture(root, originPort, apiPort);
  PlaywrightProbe? browser;
  WebFixture? reconnectedFixture;
  final observations = <String, Object?>{};
  void save(String name, Object? value) {
    observations[name] = value;
    File('${evidence.path}/observations.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(observations),
    );
  }

  try {
    browser = await PlaywrightProbe.start(profile, evidence, origin);
    await browser.navigate('$origin/');
    await browser
        .code('wait for release app', '''
      async (page) => {
        await page.waitForFunction(() => typeof window.vfProbe === 'function');
        await page.waitForFunction(() => !!navigator.serviceWorker.controller);
        return JSON.parse(await page.evaluate(() => window.vfProbe('status', '{}')));
      }
    ''')
        .then((status) {
          _expect(
            status['owner'] == 'applied' && status['workerControls'] == true,
            'public shell installed',
          );
          _expect(status['private'] == 'locked', 'private initially locked');
          save('releaseShell', status);
        });
    final firstPid = await _profilePid(profile);
    save('initialChromePid', firstPid);
    await browser.screenshot('release-shell.png');

    final old = await browser.action('prime');
    _expect(old['generation'] == 1, 'fixture A cookie installed');
    await browser.action('holdRefresh');
    await fixture.refreshArrived.timeout(const Duration(seconds: 15));
    final oracle = await browser.action('oracle');
    _expect(
      oracle['lateCredential'] == 'stale_generation' &&
          oracle['retiredRows'] == 0 &&
          oracle['atomicWrite'] == true,
      'shared transaction oracle',
    );
    save('oracle', oracle);
    final blocked = await browser.action('protected');
    final blockedReplay = await browser.action('replay');
    final mismatch = await browser.action('revalidateStale');
    _expect(
      blocked['result'] == 'reauthorization_required' &&
          blockedReplay['result'] == 'reauthorization_required' &&
          mismatch['serverGeneration'] == 1 &&
          mismatch['result'] == 'reauthorization_required' &&
          fixture.ordinaryRequests() == 0,
      'stale browser cookie and identity mismatch do not authorize requests or replay',
    );
    save('staleCookie', mismatch);
    final verified = await browser.action('revalidateActive');
    _expect(
      verified['serverGeneration'] == 2 && verified['result'] == 'applied',
      'configured origin confirms replacement',
    );

    fixture.releaseRefresh();
    final retired = await browser.action('finishRefresh');
    final active = await browser.action('protected');
    final replay = await browser.action('replay');
    _expect(
      retired['result'] == 'stale_epoch' &&
          retired['lateHttpStatus'] == 200 &&
          retired['oldChannelUpdated'] == true &&
          active['credential'] == 'replacement' &&
          replay['credential'] == 'replacement' &&
          fixture.ordinaryRequests() == 2,
      'retired Set-Cookie applied only to its isolated channel',
    );
    save('lateCredentialResponse', retired);
    save('activeCredentialAfterLateResponse', active);

    // A throwaway local user proof. The value never reaches the fixture API.
    const password = 'probe-only-synthetic-local-unlock';
    final sealed = await browser.action('seal', password: password);
    _expect(
      sealed['result'] == 'applied',
      'encrypted private fixture record stored',
    );

    final interrupted = await browser.code('compete and kill owner tab', '''
      async (owner) => {
        const action = async (page, name) =>
          JSON.parse(await page.evaluate(a => window.vfProbe(a, '{}'), name));
        const rival = await owner.context().newPage();
        await rival.goto('$origin/');
        await rival.waitForFunction(() => typeof window.vfProbe === 'function');
        const competitor = await action(rival, 'status');
        if (competitor.owner !== 'session_owner_conflict') throw Error('live competitor acquired lock');
        const barrier = await action(owner, 'startTabCrash');
        if (barrier.result !== 'write_submitted') throw Error('no submitted write');
        await owner.close();
        let takeover = await action(rival, 'takeover');
        const deadline = Date.now() + 5000;
        while (takeover.result === 'session_owner_conflict' && Date.now() < deadline) {
          // Tab close can return before Chrome releases that origin lock.
          await new Promise(resolve => setTimeout(resolve, 50));
          takeover = await action(rival, 'takeover');
        }
        const snapshot = await action(rival, 'snapshot');
        return {competitor, barrier, takeover, snapshot};
      }
    ''');
    save('tabCrash', interrupted);
    final barrier = interrupted['barrier'] as Map<String, dynamic>;
    final takeover = interrupted['takeover'] as Map<String, dynamic>;
    final snapshot = interrupted['snapshot'] as Map<String, dynamic>;
    _expect(
      takeover['epoch'] == (barrier['epoch'] as int) + 1 &&
          snapshot['journal'] == null &&
          snapshot['projection'] == null,
      'tab death rolls back actual IndexedDB requests and advances writer epoch',
    );

    await fixture.stop();
    final originStopped = await _unreachable(originPort);
    final apiStopped = await _unreachable(apiPort);
    _expect(originStopped && apiStopped, 'both loopback listeners stopped');
    save('listenersDown', {'origin': originStopped, 'api': apiStopped});

    await browser.call('browser_close', {});
    await _waitForExit(firstPid);
    save('originalChromeExited', true);
    await browser.navigate('$origin/');
    final restored = await browser.code(
      'load cached release after browser process restart',
      '''
      async (page) => {
        await page.waitForFunction(() => typeof window.vfProbe === 'function');
        await page.locator('flt-glass-pane').waitFor({state: 'attached'});
        const action = async name =>
          JSON.parse(await page.evaluate(a => window.vfProbe(a, '{}'), name));
        return {
          status: await action('status'),
          privateData: await action('private'),
          request: await action('protected'),
          replay: await action('replay'),
          offlineRevalidation: await action('revalidateActive'),
        };
      }
    ''',
    );
    final nextPid = await _profilePid(profile);
    final status = restored['status'] as Map<String, dynamic>;
    final initial = observations['releaseShell'] as Map<String, dynamic>;
    _expect(
      nextPid != firstPid &&
          status['nonce'] == initial['nonce'] &&
          status['workerControls'] == true &&
          status['private'] == 'locked' &&
          (restored['privateData'] as Map)['visible'] == false &&
          (restored['request'] as Map)['result'] ==
              'reauthorization_required' &&
          (restored['replay'] as Map)['result'] == 'reauthorization_required' &&
          (restored['offlineRevalidation'] as Map)['serverGeneration'] == null,
      'same profile boots public shell offline with private and online gates closed',
    );
    save('offlineRestart', {...restored, 'newChromePid': nextPid});
    await browser.screenshot('offline-locked.png');

    final rejected = await browser.action(
      'unlock',
      password: 'wrong-fixture-proof',
    );
    final unlocked = await browser.action('unlock', password: password);
    final current = await browser.action('private');
    final fenced = await browser.action('replay');
    _expect(
      rejected['result'] == 'local_proof_rejected' &&
          unlocked['result'] == 'local_proof_accepted' &&
          current['visible'] == true &&
          current['generation'] == 2 &&
          fenced['result'] == 'reauthorization_required',
      'only accepted local proof opens current generation, replay remains fenced',
    );
    save('offlineUnlock', {
      'rejected': rejected,
      'unlocked': unlocked,
      'private': current,
      'replay': fenced,
    });
    await browser.screenshot('offline-unlocked.png');

    final offlineRetirement = await browser.action('retireOffline');
    final retiredVisibility = await browser.action('private');
    _expect(
      offlineRetirement['retiredGeneration'] == 2 &&
          offlineRetirement['generation'] == 3 &&
          offlineRetirement['reconnectFence'] == true &&
          retiredVisibility['visible'] == false &&
          await _unreachable(originPort) &&
          await _unreachable(apiPort),
      'retirement committed offline and withdrew the unlocked generation',
    );
    save('offlineRetirement', offlineRetirement);
    reconnectedFixture = await serveWebFixture(root, originPort, apiPort);
    final staleAfterReconnect = await browser.action('revalidateStale');
    final blockedAfterReconnect = await browser.action('replay');
    _expect(
      staleAfterReconnect['serverGeneration'] == 2 &&
          staleAfterReconnect['serverHadCredential'] == true &&
          staleAfterReconnect['result'] == 'reauthorization_required' &&
          blockedAfterReconnect['result'] == 'reauthorization_required' &&
          reconnectedFixture.ordinaryRequests() == 0,
      'real stale HttpOnly cookie cannot open online replay after offline retirement',
    );
    final newAuthority = await browser.action('revalidateActive');
    final newReplay = await browser.action('replay');
    _expect(
      newAuthority['serverGeneration'] == 3 &&
          newAuthority['result'] == 'applied' &&
          newReplay['credential'] == 'replacement-3' &&
          newReplay['status'] == 200 &&
          reconnectedFixture.ordinaryRequests() == 1,
      'only confirmation of the new generation opens replay',
    );
    save('reconnect', {
      'staleRevalidation': staleAfterReconnect,
      'replayWhileFenced': blockedAfterReconnect,
      'activeRevalidation': newAuthority,
      'replayAfterValidation': newReplay,
    });
    return observations;
  } finally {
    await fixture.stop();
    await reconnectedFixture?.stop();
    await browser?.close();
  }
}

Future<WebFixture> serveWebFixture(
  Directory root,
  int originPort,
  int apiPort,
) async {
  final files = {
    for (final file in root.listSync(recursive: true).whereType<File>())
      '/${file.path.substring(root.path.length + 1)}': file,
  }..removeWhere((path, _) => path.endsWith('.map') || path.contains('/.'));
  if (!files.containsKey('/main.dart.js') ||
      !files.containsKey('/index.html') ||
      !files.containsKey('/probe_service_worker.js')) {
    throw StateError('Expected the staged Flutter release bundle');
  }
  files['/'] = files['/index.html']!;
  final manifest = jsonEncode(files.keys.toList()..sort());
  final refreshArrived = Completer<void>();
  final releaseRefresh = Completer<void>();
  var ordinaryRequests = 0;
  final api = await HttpServer.bind(InternetAddress.loopbackIPv4, apiPort);
  final proxy = HttpClient()..findProxy = (_) => 'DIRECT';
  HttpServer origin;
  try {
    origin = await HttpServer.bind(InternetAddress.loopbackIPv4, originPort);
  } catch (_) {
    await api.close(force: true);
    proxy.close(force: true);
    rethrow;
  }

  api.listen((request) async {
    final response = request.response;
    final parts = request.uri.pathSegments;
    response.headers.contentType = ContentType.json;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (request.method != 'GET' ||
        parts.length != 3 ||
        parts[0] != 'auth' ||
        !['1', '2', '3'].contains(parts[1])) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    final channel = parts[1];
    final name = 'vf_probe_$channel';
    final expected = channel == '2' ? 'replacement' : 'replacement-3';
    void credential(String value) => response.cookies.add(
      Cookie(name, value)
        ..httpOnly = true
        ..maxAge = 3600
        ..sameSite = SameSite.strict
        ..path = '/auth/$channel/',
    );
    final received = request.cookies
        .where((item) => item.name == name)
        .firstOrNull
        ?.value;
    Map<String, Object?> result;
    switch (parts[2]) {
      case 'prime' when channel == '1':
        credential('retired-initial');
        result = {'generation': 1};
      case 'held-refresh' when channel == '1' && received == 'retired-initial':
        if (!refreshArrived.isCompleted) refreshArrived.complete();
        await releaseRefresh.future;
        credential('retired-late');
        result = {'generation': 1};
      case 'observe' when channel == '1':
        result = {'credential': received};
      case 'revalidate' when channel == '1' && received != null:
        result = {'generation': 1, 'hadCredential': true};
      case 'revalidate' when channel != '1' && received == expected:
        result = {'generation': int.parse(channel), 'hadCredential': true};
      case 'confirm' when channel != '1':
        credential(expected);
        result = {'generation': int.parse(channel)};
      case 'protected' || 'replay':
        ordinaryRequests++;
        if (channel == '1' || received != expected) {
          response.statusCode = HttpStatus.unauthorized;
        }
        result = {'credential': received};
      default:
        response.statusCode = HttpStatus.unauthorized;
        result = {'result': 'unauthorized'};
    }
    response.write(jsonEncode(result));
    await response.close();
  });

  origin.listen((request) async {
    final response = request.response;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    final path = request.uri.path;
    try {
      if (path.startsWith('/auth/')) {
        final forwarded = await proxy.getUrl(
          Uri.http('127.0.0.1:$apiPort', path),
        );
        forwarded.cookies.addAll(request.cookies);
        final incoming = await forwarded.close();
        response.statusCode = incoming.statusCode;
        response.headers.contentType = ContentType.json;
        for (final cookie
            in incoming.headers[HttpHeaders.setCookieHeader] ??
                const <String>[]) {
          response.headers.add(HttpHeaders.setCookieHeader, cookie);
        }
        await response.addStream(incoming);
      } else if (path == '/_probe/shell-manifest.json') {
        response.headers.contentType = ContentType.json;
        response.write(manifest);
      } else if (files[path] case final file?) {
        response.headers.contentType = _contentType(path);
        await response.addStream(file.openRead());
      } else {
        response.statusCode = HttpStatus.notFound;
      }
    } on IOException {
      response.statusCode = HttpStatus.serviceUnavailable;
    } finally {
      await response.close();
    }
  });

  var stopped = false;
  return (
    stop: () async {
      if (stopped) return;
      stopped = true;
      if (!releaseRefresh.isCompleted) releaseRefresh.complete();
      proxy.close(force: true);
      await Future.wait([origin.close(force: true), api.close(force: true)]);
    },
    refreshArrived: refreshArrived.future,
    releaseRefresh: () {
      if (!releaseRefresh.isCompleted) releaseRefresh.complete();
    },
    ordinaryRequests: () => ordinaryRequests,
  );
}

ContentType _contentType(String path) => switch (path.split('.').last) {
  '/' || 'html' => ContentType.html,
  'js' || 'mjs' => ContentType('text', 'javascript'),
  'wasm' => ContentType('application', 'wasm'),
  'json' => ContentType.json,
  'css' => ContentType('text', 'css'),
  'png' => ContentType('image', 'png'),
  'woff2' => ContentType('font', 'woff2'),
  _ => ContentType.binary,
};

class PlaywrightProbe {
  PlaywrightProbe._(this._process, this._lines, this.evidence);

  final Process _process;
  final StreamIterator<String> _lines;
  final Directory evidence;
  int _nextId = 1;

  static Future<PlaywrightProbe> start(
    Directory profile,
    Directory evidence,
    String origin,
  ) async {
    final home = Platform.environment['HOME']!;
    final installed = '$home/.local/share/playwright-mcp';
    final cli = File('$installed/node_modules/@playwright/mcp/cli.js');
    if (!cli.existsSync() || !File('/opt/homebrew/bin/node').existsSync()) {
      throw StateError(
        'Installed named Playwright MCP launcher is unavailable',
      );
    }
    if (profile.existsSync()) {
      throw StateError('Expected a new task-owned Chrome profile');
    }
    final arguments = [
      cli.path,
      '--browser',
      'chrome',
      '--headless',
      '--caps=vision',
      '--config',
      '$installed/config.json',
      '--ignore-roots',
      '--user-data-dir',
      profile.path,
      '--allowed-origins',
      origin,
      '--output-dir',
      evidence.path,
    ];
    final process = await Process.start(
      '/opt/homebrew/bin/node',
      arguments,
      workingDirectory: evidence.path,
    );
    final sink = File('${evidence.path}/playwright-stderr.log').openWrite();
    unawaited(
      process.stderr
          .transform(utf8.decoder)
          .forEach(sink.write)
          .whenComplete(sink.close),
    );
    final lines = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    final browser = PlaywrightProbe._(process, lines, evidence);
    try {
      final initialized = await browser._request('initialize', {
        'protocolVersion': '2025-06-18',
        'capabilities': <String, Object?>{},
        'clientInfo': {'name': 'vf1-session-fence', 'version': '1'},
      });
      _expect(
        '${initialized['serverInfo']['name']}'.toLowerCase() == 'playwright',
        'named Playwright MCP server',
      );
      File('${evidence.path}/playwright-server.json').writeAsStringSync(
        jsonEncode({
          'server': initialized['serverInfo'],
          'arguments': arguments,
        }),
      );
      browser._send({'method': 'notifications/initialized'});
      return browser;
    } catch (_) {
      await browser.close();
      rethrow;
    }
  }

  void _send(Map<String, Object?> message) {
    _process.stdin.writeln(jsonEncode({'jsonrpc': '2.0', ...message}));
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Map<String, Object?> params,
  ) async {
    final id = _nextId++;
    _send({'id': id, 'method': method, 'params': params});
    while (await _lines.moveNext().timeout(const Duration(seconds: 60))) {
      final response = jsonDecode(_lines.current) as Map<String, dynamic>;
      if (response['id'] == id && !response.containsKey('method')) {
        if (response['error'] != null) {
          throw StateError('$method failed: ${response['error']}');
        }
        return response['result'] as Map<String, dynamic>;
      }
      if (response['method'] == 'ping' && response['id'] != null) {
        _send({'id': response['id'], 'result': <String, Object?>{}});
      }
    }
    throw StateError('Playwright MCP disconnected during $method');
  }

  Future<List<dynamic>> call(
    String tool,
    Map<String, Object?> arguments,
  ) async {
    final result = await _request('tools/call', {
      'name': tool,
      'arguments': arguments,
    });
    final content = result['content'] as List<dynamic>;
    final text = content
        .where((item) => item['type'] == 'text')
        .map((item) => item['text'])
        .join('\n');
    File('${evidence.path}/playwright-results.jsonl').writeAsStringSync(
      '${jsonEncode({'tool': tool, 'ok': result['isError'] != true, 'output': text.split('### Ran Playwright code').first.trimRight()})}\n',
      mode: FileMode.append,
    );
    if (result['isError'] == true || text.startsWith('### Error')) {
      throw StateError('Playwright MCP $tool: $text');
    }
    return content;
  }

  Future<void> navigate(String url) async {
    await call('browser_navigate', {'url': url});
  }

  Future<Map<String, dynamic>> action(String action, {String? password}) {
    final command = jsonEncode(action);
    final data = jsonEncode(jsonEncode({'password': ?password}));
    return code(action, '''
      async (page) => JSON.parse(await page.evaluate(
        ([command, data]) => window.vfProbe(command, data), [$command, $data]))
    ''');
  }

  Future<Map<String, dynamic>> code(String label, String script) async {
    // Prefix a compact JSON result so it is distinct from MCP snapshots.
    final content = await call('browser_run_code_unsafe', {
      'code':
          'async (page) => "VF_PROBE:" + JSON.stringify(await ($script)(page))',
    });
    for (final part in content.where((item) => item['type'] == 'text')) {
      for (final line in LineSplitter.split(part['text'] as String)) {
        final trimmed = line.trim();
        if (trimmed.startsWith('VF_PROBE:')) {
          return jsonDecode(trimmed.substring('VF_PROBE:'.length))
              as Map<String, dynamic>;
        }
        if (trimmed.startsWith('"VF_PROBE:')) {
          final decoded = jsonDecode(trimmed) as String;
          return jsonDecode(decoded.substring('VF_PROBE:'.length))
              as Map<String, dynamic>;
        }
      }
    }
    throw StateError('No fixture state returned by Playwright MCP for $label');
  }

  Future<void> screenshot(String name) async {
    await call('browser_take_screenshot', {
      'type': 'png',
      'scale': 'css',
      'filename': name,
    });
  }

  Future<void> close() async {
    await _process.stdin.close();
    try {
      await _process.exitCode.timeout(const Duration(seconds: 8));
    } on TimeoutException {
      _process.kill();
      await _process.exitCode;
    }
    await _lines.cancel();
  }
}

Future<int> _profilePid(Directory profile) async {
  final target = Link('${profile.path}/SingletonLock').targetSync();
  final pid = int.parse(target.split('-').last);
  final process = await Process.run('/bin/ps', [
    '-ww',
    '-p',
    '$pid',
    '-o',
    'command=',
  ]);
  _expect(
    process.exitCode == 0 &&
        '${process.stdout}'.contains('--user-data-dir=${profile.path}'),
    'Chrome process uses the dedicated persistent profile',
  );
  return pid;
}

Future<void> _waitForExit(int pid) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (DateTime.now().isBefore(deadline)) {
    final result = await Process.run('/bin/ps', ['-p', '$pid', '-o', 'pid=']);
    if (result.exitCode != 0 && '${result.stdout}'.trim().isEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Dedicated Playwright Chrome process $pid did not exit');
}

Future<bool> _unreachable(int port) async {
  try {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      timeout: const Duration(seconds: 2),
    );
    socket.destroy();
    return false;
  } on SocketException {
    return true;
  }
}

void _expect(bool condition, String description) {
  if (!condition) {
    throw StateError('Web fixture assertion failed: $description');
  }
}
