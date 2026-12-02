import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/src/flutter/flutter_launch_environment.dart';
import 'package:vf_cli/src/flutter/flutter_launch_plan.dart';
import 'package:vf_cli/src/flutter/flutter_machine_event.dart';
import 'package:vf_cli/src/inspection/inspection_exception.dart';
import 'package:vf_cli/src/inspection/session_descriptor.dart';
import 'package:vf_cli/src/inspection/session_protocol.dart';
import 'package:vf_cli/src/inspection/session_publisher.dart';
import 'package:vf_cli/src/inspection/session_reader.dart';
import 'package:vf_cli/src/inspection/session_selector.dart';
import 'package:vf_cli/src/inspection/session_store.dart';
import 'package:vf_cli/src/inspection/session_summary.dart';
import 'package:vf_cli/src/inspection/vm_service_session.dart';
import 'package:vf_cli/src/project/environment_manifest.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vm_service/vm_service.dart';

const _appId = 'com.example.vf_acceptance';
const _secretTokenA = 'secret-auth-token-alpha=';
const _secretTokenB = 'secret-auth-token-bravo=';
const _flutterAppId = 'flutter-app';
const _reconnectInterval = Duration(milliseconds: 10);
const _eventTimeout = Duration(seconds: 5);

void main() {
  late Directory project;
  late String canonicalProject;

  setUp(() async {
    project = await Directory.systemTemp.createTemp('vf-session-test-');
    addTearDown(() async {
      if (await project.exists()) {
        await project.delete(recursive: true);
      }
    });
    canonicalProject = await project.resolveSymbolicLinks();
    await _writeProjectManifest(project, projectName: 'vf_acceptance');
  });

  test('publishes after the initial attachment window expires', () async {
    final store = SessionStore(projectRoot: project.path);
    final endpoint = Uri.parse('ws://127.0.0.1:41003/$_secretTokenA/ws');
    final plan = await _makePlan(
      project.path,
      env: 'dev',
      target: FlutterLaunchTarget.android,
      deviceId: 'android-device-1',
    );
    final runtime = _FakeRuntime(
      target: plan.target,
      identity: const VfDiagnosticIdentity(
        appId: _appId,
        environment: 'dev',
        instanceId: 'inst-late',
        sessionId: 'sess-late',
        role: VfDiagnosticRole.development,
        buildMode: VfDiagnosticBuildMode.debug,
      ),
      mcpAllowed: true,
    )..inspectionRegistered = false;
    final harness = _FakeVmHarness({endpoint: runtime});
    final published = Completer<SessionSummary>();
    final publisher = SessionPublisher(
      plan: plan,
      appId: _appId,
      store: store,
      connector: harness.connect,
      attachmentTimeout: const Duration(milliseconds: 20),
      pollInterval: _reconnectInterval,
      reconnectInterval: _reconnectInterval,
      onPublished: published.complete,
    );
    addTearDown(publisher.close);

    _startPublisher(publisher, endpoint);
    expect(await publisher.publishFuture, isNull);
    expect(publisher.lastError?.code, InspectionErrorCode.sessionNotFound);
    expect((await store.scan()).active, isEmpty);

    runtime.inspectionRegistered = true;
    final summary = await published.future.timeout(_eventTimeout);
    expect(summary.identity.sessionId, 'sess-late');
    expect(publisher.publishedSummary?.recordId, summary.recordId);
    expect(publisher.lastError, isNull);
    expect((await store.scan()).active.single.identity.sessionId, 'sess-late');
  });

  for (final target in [FlutterLaunchTarget.android, FlutterLaunchTarget.web]) {
    test(
      'replaces a verified ${target.name} identity on the same endpoint',
      () async {
        final isWeb = target == FlutterLaunchTarget.web;
        final store = SessionStore(projectRoot: project.path);
        final endpoint = Uri.parse('ws://127.0.0.1:41004/$_secretTokenA/ws');
        final otherEndpoint = Uri.parse(
          'ws://127.0.0.1:41005/$_secretTokenB/ws',
        );
        final plan = await _makePlan(
          project.path,
          env: 'dev',
          target: target,
          deviceId: isWeb
              ? FlutterLaunchPlan.webServerDeviceId
              : 'android-device-1',
        );
        const initialIdentity = VfDiagnosticIdentity(
          appId: _appId,
          environment: 'dev',
          instanceId: 'inst-original',
          sessionId: 'sess-original',
          role: VfDiagnosticRole.development,
          buildMode: VfDiagnosticBuildMode.debug,
        );
        final changedIdentity = VfDiagnosticIdentity(
          appId: _appId,
          environment: 'dev',
          instanceId: isWeb ? 'inst-refreshed' : initialIdentity.instanceId,
          sessionId: isWeb ? initialIdentity.sessionId : 'sess-restarted',
          role: VfDiagnosticRole.development,
          buildMode: VfDiagnosticBuildMode.debug,
        );
        final runtime = _FakeRuntime(
          target: target,
          identity: initialIdentity,
          mcpAllowed: true,
        );
        final wrongTarget = _FakeRuntime(
          target: isWeb ? FlutterLaunchTarget.android : FlutterLaunchTarget.web,
          identity: initialIdentity,
          mcpAllowed: true,
        );
        final wrongEnvironment = _FakeRuntime(
          target: target,
          identity: const VfDiagnosticIdentity(
            appId: _appId,
            environment: 'staging',
            instanceId: 'inst-other-env',
            sessionId: 'sess-other-env',
            role: VfDiagnosticRole.staging,
            buildMode: VfDiagnosticBuildMode.debug,
          ),
          mcpAllowed: true,
        );
        final harness = _FakeVmHarness({
          endpoint: runtime,
          otherEndpoint: runtime,
        });
        final reader = SessionReader(store: store, connector: harness.connect);
        final attempts = <Uri>[];
        final unchangedCheckFinished = Completer<void>();
        final resumeChecks = Completer<void>();
        final replacement = Completer<SessionSummary>();
        final updates = <SessionSummary>[];
        final expectedErrors = {
          InspectionErrorCode.transportFailed: Completer<void>(),
          InspectionErrorCode.platformMismatch: Completer<void>(),
          InspectionErrorCode.sessionNotFound: Completer<void>(),
        };
        final wrongEnvironmentSeen =
            expectedErrors[InspectionErrorCode.sessionNotFound]!;
        final publisher = SessionPublisher(
          plan: plan,
          appId: _appId,
          store: store,
          connector: (candidate, {required timeout}) async {
            attempts.add(candidate);
            if (attempts.length == 3) unchangedCheckFinished.complete();
            if (wrongEnvironmentSeen.isCompleted) await resumeChecks.future;
            return harness.connect(candidate, timeout: timeout);
          },
          attachmentTimeout: Duration.zero,
          reconnectInterval: _reconnectInterval,
          onError: (error) {
            final signal = expectedErrors[error.code];
            if (signal != null && !signal.isCompleted) signal.complete();
          },
          onPublished: (summary) {
            updates.add(summary);
            if (updates.length == 2) replacement.complete(summary);
          },
        );
        addTearDown(() async {
          if (!resumeChecks.isCompleted) resumeChecks.complete();
          await publisher.close();
        });

        _startPublisher(publisher, endpoint);
        final first = (await publisher.publishFuture)!;
        await unchangedCheckFinished.future.timeout(_eventTimeout);
        expect(updates.single.recordId, first.recordId);
        publisher.onMachineEvent(
          FlutterMachineEvent.debugPort(_flutterAppId, otherEndpoint),
        );

        harness.runtimes.remove(endpoint);
        await expectedErrors[InspectionErrorCode.transportFailed]!.future
            .timeout(_eventTimeout);
        expect((await store.scan()).active.single.recordId, first.recordId);
        expect(await reader.listSessions(verifyLive: true), isEmpty);

        harness.runtimes[endpoint] = wrongTarget;
        await expectedErrors[InspectionErrorCode.platformMismatch]!.future
            .timeout(_eventTimeout);
        harness.runtimes[endpoint] = wrongEnvironment;
        await wrongEnvironmentSeen.future.timeout(_eventTimeout);
        expect((await store.scan()).active.single.recordId, first.recordId);
        expect(updates, hasLength(1));

        runtime.identity = changedIdentity;
        harness.runtimes[endpoint] = runtime;
        await expectLater(
          reader.readSnapshot(),
          throwsA(
            isA<InspectionException>().having(
              (error) => error.code,
              'code',
              InspectionErrorCode.staleSession,
            ),
          ),
        );
        resumeChecks.complete();
        final latest = await replacement.future.timeout(_eventTimeout);
        expect(latest.recordId, isNot(first.recordId));
        expect((await store.scan()).active.single.recordId, latest.recordId);
        expect(publisher.publishedSummary?.recordId, latest.recordId);
        expect(publisher.lastError, isNull);
        expect(latest.identity.toJson(), changedIdentity.toJson());
        expect(jsonEncode(latest.toJson()), isNot(contains(_secretTokenA)));
        expect(attempts.toSet(), {endpoint});
        expect(
          (await reader.readSnapshot()).identity.toJson(),
          changedIdentity.toJson(),
        );

        await publisher.close();
        expect((await store.scan()).active, isEmpty);
      },
    );
  }

  test(
    'stop shares cleanup and prevents an in-flight check from republishing',
    () async {
      final store = SessionStore(projectRoot: project.path);
      final endpoint = Uri.parse('ws://127.0.0.1:41006/$_secretTokenA/ws');
      final plan = await _makePlan(
        project.path,
        env: 'dev',
        target: FlutterLaunchTarget.android,
        deviceId: 'android-device-1',
      );
      final runtime = _FakeRuntime(
        target: plan.target,
        identity: const VfDiagnosticIdentity(
          appId: _appId,
          environment: 'dev',
          instanceId: 'inst-original',
          sessionId: 'sess-original',
          role: VfDiagnosticRole.development,
          buildMode: VfDiagnosticBuildMode.debug,
        ),
        mcpAllowed: true,
      );
      final harness = _FakeVmHarness({endpoint: runtime});
      final reconnectStarted = Completer<void>();
      final resumeCheck = Completer<void>();
      final updates = <SessionSummary>[];
      var checks = 0;
      final publisher = SessionPublisher(
        plan: plan,
        appId: _appId,
        store: store,
        connector: (candidate, {required timeout}) async {
          checks++;
          if (checks == 2) reconnectStarted.complete();
          if (checks > 1) await resumeCheck.future;
          return harness.connect(candidate, timeout: timeout);
        },
        attachmentTimeout: Duration.zero,
        reconnectInterval: _reconnectInterval,
        onPublished: updates.add,
      );
      addTearDown(() async {
        if (!resumeCheck.isCompleted) resumeCheck.complete();
        await publisher.close();
      });

      _startPublisher(publisher, endpoint);
      final first = (await publisher.publishFuture)!;
      await reconnectStarted.future.timeout(_eventTimeout);
      await Future<void>.delayed(_reconnectInterval * 3);
      expect(checks, 2);
      publisher.onMachineEvent(
        const FlutterMachineEvent.lifecycle(
          FlutterMachineEventKind.stop,
          _flutterAppId,
        ),
      );
      final stopping = publisher.close();
      expect(publisher.close(), same(stopping));
      expect((await store.scan()).active.single.recordId, first.recordId);
      runtime.identity = const VfDiagnosticIdentity(
        appId: _appId,
        environment: 'dev',
        instanceId: 'inst-restarted',
        sessionId: 'sess-restarted',
        role: VfDiagnosticRole.development,
        buildMode: VfDiagnosticBuildMode.debug,
      );
      resumeCheck.complete();
      await stopping.timeout(_eventTimeout);
      await Future<void>.delayed(_reconnectInterval * 3);
      expect(checks, 2);
      expect(updates.single.recordId, first.recordId);
      expect(publisher.publishedSummary, isNull);
      expect((await store.scan()).active, isEmpty);
    },
  );

  test(
    'loadProjectAppId resolves <app.org>.<app.name> and rejects symlinks',
    () async {
      expect(await loadProjectAppId(project.path), _appId);

      final external = await Directory.systemTemp.createTemp('vf-yaml-target-');
      addTearDown(() => external.delete(recursive: true));
      final realYaml = await File('${external.path}/vf.yaml').writeAsString(
        EnvironmentManifest.defaults(projectName: 'vf_acceptance')
            .renderVfYaml(),
      );
      await File('${project.path}/vf.yaml').delete();
      await Link('${project.path}/vf.yaml').create(realYaml.path);

      await expectLater(
        loadProjectAppId(project.path),
        throwsA(
          isA<InspectionException>().having(
            (e) => e.code,
            'code',
            InspectionErrorCode.symlinkRejected,
          ),
        ),
      );
    },
  );

  test('publishes Android VM Service and Web DWDS sessions with 0700/0600 perms and cleans up owned record only', () async {
    final now = DateTime.utc(2026, 11, 25, 12, 0);
    final store = SessionStore(projectRoot: project.path, clock: () => now);
    final androidEndpoint = Uri.parse('ws://127.0.0.1:41001/$_secretTokenA/ws');
    final webEndpoint = Uri.parse('ws://127.0.0.1:41002/$_secretTokenB');
    final androidIdentity = const VfDiagnosticIdentity(
      appId: _appId,
      environment: 'dev',
      instanceId: 'inst-android-1',
      sessionId: 'sess-android-1',
      role: VfDiagnosticRole.development,
      buildMode: VfDiagnosticBuildMode.debug,
    );
    final webIdentity = const VfDiagnosticIdentity(
      appId: _appId,
      environment: 'staging',
      instanceId: 'inst-web-1',
      sessionId: 'sess-web-1',
      role: VfDiagnosticRole.staging,
      buildMode: VfDiagnosticBuildMode.debug,
    );

    final harness = _FakeVmHarness({
      androidEndpoint: _FakeRuntime(
        target: FlutterLaunchTarget.android,
        identity: androidIdentity,
        mcpAllowed: true,
      ),
      webEndpoint: _FakeRuntime(
        target: FlutterLaunchTarget.web,
        identity: webIdentity,
        mcpAllowed: true,
      ),
    });

    final androidPlan = await _makePlan(
      project.path,
      env: 'dev',
      target: FlutterLaunchTarget.android,
      deviceId: 'android-device-1',
    );
    final webPlan = await _makePlan(
      project.path,
      env: 'staging',
      target: FlutterLaunchTarget.web,
      deviceId: FlutterLaunchPlan.webServerDeviceId,
    );

    final androidPub = SessionPublisher(
      plan: androidPlan,
      appId: _appId,
      store: store,
      connector: harness.connect,
      clock: () => now,
      attachmentTimeout: Duration.zero,
    );
    final webPub = SessionPublisher(
      plan: webPlan,
      appId: _appId,
      store: store,
      connector: harness.connect,
      clock: () => now,
      attachmentTimeout: Duration.zero,
    );

    // Native Android sequence: start -> debugPort -> started.
    androidPub
      ..onMachineEvent(
        const FlutterMachineEvent.lifecycle(
          FlutterMachineEventKind.start,
          'other-app',
        ),
      )
      ..onMachineEvent(FlutterMachineEvent.debugPort('other-app', webEndpoint))
      ..onMachineEvent(
        const FlutterMachineEvent.lifecycle(
          FlutterMachineEventKind.start,
          'android-app',
        ),
      )
      ..onMachineEvent(
        FlutterMachineEvent.debugPort('android-app', androidEndpoint),
      );
    // Still ignored because first start claimed 'other-app' — let's use fresh publisher.
    await androidPub.close();

    final cleanAndroidPub = SessionPublisher(
      plan: androidPlan,
      appId: _appId,
      store: store,
      connector: harness.connect,
      clock: () => now,
      attachmentTimeout: Duration.zero,
    );
    cleanAndroidPub
      ..onMachineEvent(
        const FlutterMachineEvent.lifecycle(
          FlutterMachineEventKind.start,
          'android-app',
        ),
      )
      ..onMachineEvent(FlutterMachineEvent.debugPort('wrong-app', webEndpoint))
      ..onMachineEvent(
        FlutterMachineEvent.debugPort('android-app', androidEndpoint),
      )
      ..onMachineEvent(
        const FlutterMachineEvent.lifecycle(
          FlutterMachineEventKind.started,
          'android-app',
        ),
      );

    // Web DWDS sequence: out-of-order debugPort before webLaunchUrl is ignored.
    webPub
      ..onMachineEvent(
        const FlutterMachineEvent.lifecycle(
          FlutterMachineEventKind.start,
          'web-app',
        ),
      )
      ..onMachineEvent(FlutterMachineEvent.debugPort('web-app', webEndpoint))
      ..onMachineEvent(
        FlutterMachineEvent.webLaunchUrl('web-app', webPlan.webOrigin!),
      )
      ..onMachineEvent(
        const FlutterMachineEvent.lifecycle(
          FlutterMachineEventKind.started,
          'web-app',
        ),
      )
      ..onMachineEvent(FlutterMachineEvent.debugPort('web-app', webEndpoint));

    final androidSummary = await cleanAndroidPub.publishFuture;
    final webSummary = await webPub.publishFuture;
    expect(androidSummary, isNotNull);
    expect(webSummary, isNotNull);
    expect(androidSummary!.identity.sessionId, 'sess-android-1');
    expect(webSummary!.identity.sessionId, 'sess-web-1');

    // Verify no debug token leaks into public summaries.
    final summaryText =
        '${jsonEncode(androidSummary.toJson())}$androidSummary'
        '${jsonEncode(webSummary.toJson())}$webSummary';
    expect(summaryText, isNot(contains(_secretTokenA)));
    expect(summaryText, isNot(contains(_secretTokenB)));

    // Verify POSIX 0700 directory and 0600 file permissions.
    if (!Platform.isWindows) {
      final sessionsDir = Directory('$canonicalProject/.vf/sessions');
      expect((await sessionsDir.stat()).mode & 0x1ff, 0x1c0);
      final files = sessionsDir.listSync().whereType<File>().toList();
      expect(files, hasLength(2));
      for (final file in files) {
        expect((await file.stat()).mode & 0x1ff, 0x180);
      }
    }

    // Ambiguous selection without filter rejects; explicit filters succeed.
    final reader = SessionReader(store: store, connector: harness.connect);
    await expectLater(
      reader.readSnapshot(),
      throwsA(
        isA<InspectionException>().having(
          (e) => e.code,
          'code',
          InspectionErrorCode.ambiguousSession,
        ),
      ),
    );

    final androidSnap = await reader.readSnapshot(
      filter: const SessionFilter(environment: 'dev'),
    );
    expect(androidSnap.identity.sessionId, 'sess-android-1');
    final webSnap = await reader.readSnapshot(
      filter: const SessionFilter(sessionId: 'sess-web-1'),
      client: SessionClientRole.mcp,
    );
    expect(webSnap.identity.sessionId, 'sess-web-1');

    // Stopping Android publisher removes only its owned descriptor, keeping Web.
    cleanAndroidPub.onMachineEvent(
      const FlutterMachineEvent.lifecycle(
        FlutterMachineEventKind.stop,
        'android-app',
      ),
    );
    await cleanAndroidPub.close();
    final remaining = await reader.listSessions();
    expect(remaining, hasLength(1));
    expect(remaining.single.identity.sessionId, 'sess-web-1');

    await webPub.close();
    expect(await reader.listSessions(), isEmpty);
  });

  test(
    'rejects insecure permissions and symlinks in .vf/sessions',
    () async {
      final now = DateTime.utc(2026, 11, 25, 12, 0);
      final store = SessionStore(projectRoot: project.path, clock: () => now);
      final owned = await store.write(
        _descriptor(
          projectRoot: canonicalProject,
          recordId: 'valid_record_01',
          endpoint: Uri.parse('ws://127.0.0.1:41100/$_secretTokenA/ws'),
          createdAt: now,
        ),
      );

      // Loose file permissions (0644) -> record rejected.
      await Process.run('/bin/chmod', ['644', owned.filePath]);
      final looseFileScan = await store.scan();
      expect(looseFileScan.active, isEmpty);
      expect(looseFileScan.rejectedCount, 1);

      // Restore 0600, then loosen directory to 0755 -> whole store rejected.
      await Process.run('/bin/chmod', ['600', owned.filePath]);
      final sessionsDir = '$canonicalProject/.vf/sessions';
      await Process.run('/bin/chmod', ['755', sessionsDir]);
      await expectLater(
        store.scan(),
        throwsA(
          isA<InspectionException>().having(
            (e) => e.code,
            'code',
            InspectionErrorCode.insecurePermissions,
          ),
        ),
      );
      await Process.run('/bin/chmod', ['700', sessionsDir]);

      // Symlinked record file inside .vf/sessions -> rejected and never read.
      final external = await Directory.systemTemp.createTemp(
        'vf-symlink-target-',
      );
      addTearDown(() => external.delete(recursive: true));
      final outsideFile = await File('${external.path}/fake.json')
          .writeAsString(
            jsonEncode(
              _descriptor(
                projectRoot: canonicalProject,
                recordId: 'symlink_record_01',
                endpoint: Uri.parse('ws://127.0.0.1:41101/$_secretTokenB/ws'),
                createdAt: now,
              ).toPrivateRecordJson(),
            ),
          );
      await Process.run('/bin/chmod', ['600', outsideFile.path]);
      await Link('$sessionsDir/symlink_record_01.json')
          .create(outsideFile.path);
      final symlinkFileScan = await store.scan();
      expect(symlinkFileScan.active.map((d) => d.recordId), [
        'valid_record_01',
      ]);
      expect(symlinkFileScan.rejectedCount, 1);

      // Symlinked .vf/sessions directory -> throws symlinkRejected.
      await Directory(sessionsDir).delete(recursive: true);
      await Link(sessionsDir).create(external.path);
      await expectLater(
        store.scan(),
        throwsA(
          isA<InspectionException>().having(
            (e) => e.code,
            'code',
            InspectionErrorCode.symlinkRejected,
          ),
        ),
      );
    },
    skip: Platform.isWindows
        ? 'Requires POSIX permissions and symlinks.'
        : false,
  );

  test('rejects malicious endpoints, malformed/oversize descriptors, and wrong project roots', () async {
    final badEndpoints = [
      'http://127.0.0.1:8181/$_secretTokenA/ws',
      'wss://127.0.0.1:8181/$_secretTokenA/ws',
      'ws://0.0.0.0:8181/$_secretTokenA/ws',
      'ws://192.168.1.10:8181/$_secretTokenA/ws',
      'ws://evil.example:8181/$_secretTokenA/ws',
      'ws://127.0.0.1:8181/ws',
      'ws://127.0.0.1:8181/short/ws',
      'ws://user:pass@127.0.0.1:8181/$_secretTokenA/ws',
      'ws://127.0.0.1:8181/$_secretTokenA/ws?foo=bar',
      'ws://127.0.0.1:8181/$_secretTokenA/extra/ws',
    ];
    for (final raw in badEndpoints) {
      expect(
        () => validateAuthenticatedLoopbackEndpoint(Uri.parse(raw)),
        throwsA(
          isA<InspectionException>().having(
            (e) => e.code,
            'code',
            InspectionErrorCode.invalidEndpoint,
          ),
        ),
        reason: raw,
      );
    }

    final now = DateTime.utc(2026, 11, 25, 12, 0);
    final store = SessionStore(projectRoot: project.path, clock: () => now);
    await store.write(
      _descriptor(
        projectRoot: canonicalProject,
        recordId: 'valid_anchor_01',
        endpoint: Uri.parse('ws://127.0.0.1:41200/$_secretTokenA/ws'),
        createdAt: now,
      ),
    );
    final sessionsDir = '$canonicalProject/.vf/sessions';

    Future<void> writeRawRecord(String name, String content) async {
      final file = File('$sessionsDir/$name');
      await file.writeAsString(content);
      if (!Platform.isWindows) {
        await Process.run('/bin/chmod', ['600', file.path]);
      }
    }

    // Malformed JSON
    await writeRawRecord('malformed_01.json', '{not json');
    // Oversize (> 16 KiB)
    await writeRawRecord('oversize_01.json', '{"pad":"${'x' * 20000}"}');
    // Wrong projectRoot
    final wrongRootJson = _descriptor(
      projectRoot: '/tmp/other-project',
      recordId: 'wrong_root_01',
      endpoint: Uri.parse('ws://127.0.0.1:41201/$_secretTokenB/ws'),
      createdAt: now,
    ).toPrivateRecordJson();
    await writeRawRecord('wrong_root_01.json', jsonEncode(wrongRootJson));
    // Non-loopback endpoint injected into file
    final badUriJson = Map<String, Object?>.from(
      _descriptor(
        projectRoot: canonicalProject,
        recordId: 'remote_uri_01',
        endpoint: Uri.parse('ws://127.0.0.1:41202/$_secretTokenB/ws'),
        createdAt: now,
      ).toPrivateRecordJson(),
    )..['endpoint'] = 'ws://10.0.0.9:41202/$_secretTokenB/ws';
    await writeRawRecord('remote_uri_01.json', jsonEncode(badUriJson));

    final scan = await store.scan();
    expect(scan.active.map((d) => d.recordId), ['valid_anchor_01']);
    expect(scan.rejectedCount, 4);
  });

  test('compares live identity on every read and rejects expired or restarted sessions', () async {
    var clockNow = DateTime.utc(2026, 11, 25, 12, 0);
    final store = SessionStore(
      projectRoot: project.path,
      clock: () => clockNow,
    );
    final endpoint = Uri.parse('ws://127.0.0.1:41300/$_secretTokenA/ws');
    final initialIdentity = const VfDiagnosticIdentity(
      appId: _appId,
      environment: 'dev',
      instanceId: 'inst-1',
      sessionId: 'sess-1',
      role: VfDiagnosticRole.development,
      buildMode: VfDiagnosticBuildMode.debug,
    );
    await store.write(
      _descriptor(
        projectRoot: canonicalProject,
        recordId: 'live_check_01',
        identity: initialIdentity,
        endpoint: endpoint,
        createdAt: clockNow,
        ttl: const Duration(minutes: 10),
      ),
    );

    final runtime = _FakeRuntime(
      target: FlutterLaunchTarget.android,
      identity: initialIdentity,
      mcpAllowed: true,
    );
    final harness = _FakeVmHarness({endpoint: runtime});
    final reader = SessionReader(store: store, connector: harness.connect);

    // Initial read succeeds.
    final snap1 = await reader.readSnapshot();
    expect(snap1.identity.sessionId, 'sess-1');

    // Runtime restarts on same port with a new sessionId -> live read rejects!
    runtime.identity = const VfDiagnosticIdentity(
      appId: _appId,
      environment: 'dev',
      instanceId: 'inst-1',
      sessionId: 'sess-restarted-2',
      role: VfDiagnosticRole.development,
      buildMode: VfDiagnosticBuildMode.debug,
    );
    await expectLater(
      reader.readSnapshot(),
      throwsA(
        isA<InspectionException>().having(
          (e) => e.code,
          'code',
          InspectionErrorCode.staleSession,
        ),
      ),
    );
    await expectLater(
      reader.readEvents(),
      throwsA(
        isA<InspectionException>().having(
          (e) => e.code,
          'code',
          InspectionErrorCode.staleSession,
        ),
      ),
    );

    // Restore identity, advance clock past TTL -> expired descriptor rejected!
    runtime.identity = initialIdentity;
    clockNow = clockNow.add(const Duration(minutes: 11));
    await expectLater(
      reader.readSnapshot(filter: const SessionFilter(sessionId: 'sess-1')),
      throwsA(
        isA<InspectionException>().having(
          (e) => e.code,
          'code',
          InspectionErrorCode.staleSession,
        ),
      ),
    );
  });

  test('explicit local production debug still denies production MCP and disabled MCP', () async {
    await _writeProjectManifest(
      project,
      projectName: 'vf_acceptance',
      allowProductionDebug: true,
    );
    final now = DateTime.utc(2026, 11, 25, 12, 0);
    final store = SessionStore(projectRoot: project.path, clock: () => now);
    final prodEndpoint = Uri.parse('ws://127.0.0.1:41400/$_secretTokenA/ws');
    final devNoMcpEndpoint = Uri.parse('ws://127.0.0.1:41401/$_secretTokenB');
    final prodIdentity = const VfDiagnosticIdentity(
      appId: _appId,
      environment: 'prod',
      instanceId: 'inst-prod',
      sessionId: 'sess-prod',
      role: VfDiagnosticRole.production,
      buildMode: VfDiagnosticBuildMode.debug,
    );
    final devIdentity = const VfDiagnosticIdentity(
      appId: _appId,
      environment: 'dev',
      instanceId: 'inst-dev-nomcp',
      sessionId: 'sess-dev-nomcp',
      role: VfDiagnosticRole.development,
      buildMode: VfDiagnosticBuildMode.debug,
    );

    await store.write(
      _descriptor(
        projectRoot: canonicalProject,
        recordId: 'prod_record_01',
        identity: prodIdentity,
        endpoint: prodEndpoint,
        mcpAllowed: true, // Forced false by SessionDescriptor for prod.
        allowProductionDebug: true,
        createdAt: now,
      ),
    );
    await store.write(
      _descriptor(
        projectRoot: canonicalProject,
        recordId: 'dev_nomcp_01',
        identity: devIdentity,
        target: FlutterLaunchTarget.web,
        endpoint: devNoMcpEndpoint,
        mcpAllowed: true, // Descriptor says true, but live runtime denies MCP.
        createdAt: now,
      ),
    );

    final harness = _FakeVmHarness({
      prodEndpoint: _FakeRuntime(
        target: FlutterLaunchTarget.android,
        identity: prodIdentity,
        mcpAllowed: true, // Even a misbehaving runtime cannot enable prod MCP.
      ),
      devNoMcpEndpoint: _FakeRuntime(
        target: FlutterLaunchTarget.web,
        identity: devIdentity,
        mcpAllowed: false,
      ),
    });
    final reader = SessionReader(store: store, connector: harness.connect);

    // Production CLI read allowed when registered; production MCP ALWAYS denied.
    final prodCliSnap = await reader.readSnapshot(
      filter: const SessionFilter(environment: 'prod'),
      client: SessionClientRole.cli,
    );
    expect(prodCliSnap.identity.environment, 'prod');
    await expectLater(
      reader.readSnapshot(
        filter: const SessionFilter(environment: 'prod'),
        client: SessionClientRole.mcp,
      ),
      throwsA(
        isA<InspectionException>().having(
          (e) => e.code,
          'code',
          InspectionErrorCode.mcpDenied,
        ),
      ),
    );

    // Dev runtime with live mcpAllowed: false denies MCP but allows CLI.
    final devCliSnap = await reader.readSnapshot(
      filter: const SessionFilter(environment: 'dev'),
      client: SessionClientRole.cli,
    );
    expect(devCliSnap.identity.sessionId, 'sess-dev-nomcp');
    await expectLater(
      reader.readEvents(
        filter: const SessionFilter(environment: 'dev'),
        client: SessionClientRole.mcp,
      ),
      throwsA(
        isA<InspectionException>().having(
          (e) => e.code,
          'code',
          InspectionErrorCode.mcpDenied,
        ),
      ),
    );
  });

  test('validates bounded events query, DWDS error-as-result, and concurrent independent reads', () async {
    // Bounded decimal parser checks.
    expect(parseBoundedEventsQuery(), (after: 0, limit: 50));
    expect(parseBoundedEventsQuery(after: '12', limit: '100'), (
      after: 12,
      limit: 100,
    ));
    for (final (after, limit) in [
      ('-1', '10'),
      ('abc', '10'),
      ('0', '0'),
      ('0', '101'),
      ('0', '-5'),
      ('1.5', '10'),
    ]) {
      expect(
        () => parseBoundedEventsQuery(after: after, limit: limit),
        throwsA(
          isA<InspectionException>().having(
            (e) => e.code,
            'code',
            InspectionErrorCode.invalidArguments,
          ),
        ),
      );
    }

    final now = DateTime.utc(2026, 11, 25, 12, 0);
    final projectB = await Directory.systemTemp.createTemp('vf-session-b-');
    addTearDown(() => projectB.delete(recursive: true));
    await _writeProjectManifest(projectB, projectName: 'other_app');
    final canonicalB = await projectB.resolveSymbolicLinks();

    final storeA = SessionStore(projectRoot: project.path, clock: () => now);
    final storeB = SessionStore(projectRoot: projectB.path, clock: () => now);
    final endpointA = Uri.parse('ws://127.0.0.1:41500/$_secretTokenA/ws');
    final endpointB = Uri.parse('ws://127.0.0.1:41501/$_secretTokenB');
    final idA = const VfDiagnosticIdentity(
      appId: _appId,
      environment: 'dev',
      instanceId: 'inst-A',
      sessionId: 'sess-A',
      role: VfDiagnosticRole.development,
      buildMode: VfDiagnosticBuildMode.debug,
    );
    final idB = const VfDiagnosticIdentity(
      appId: 'com.example.other_app',
      environment: 'staging',
      instanceId: 'inst-B',
      sessionId: 'sess-B',
      role: VfDiagnosticRole.staging,
      buildMode: VfDiagnosticBuildMode.debug,
    );
    await storeA.write(
      _descriptor(
        projectRoot: canonicalProject,
        recordId: 'scope_a_record_01',
        identity: idA,
        endpoint: endpointA,
        createdAt: now,
      ),
    );
    await storeB.write(
      _descriptor(
        projectRoot: canonicalB,
        recordId: 'scope_b_record_01',
        identity: idB,
        target: FlutterLaunchTarget.web,
        endpoint: endpointB,
        createdAt: now,
      ),
    );

    final runtimeA = _FakeRuntime(
      target: FlutterLaunchTarget.android,
      identity: idA,
      mcpAllowed: true,
    );
    final runtimeB = _FakeRuntime(
      target: FlutterLaunchTarget.web,
      identity: idB,
      mcpAllowed: true,
    );
    final harness = _FakeVmHarness({endpointA: runtimeA, endpointB: runtimeB});
    final readerA = SessionReader(store: storeA, connector: harness.connect);
    final readerB = SessionReader(store: storeB, connector: harness.connect);

    // Concurrent reads across independent project scopes and same session.
    final results = await Future.wait<Object>([
      readerA.readSnapshot(),
      readerA.readEvents(after: 0, limit: 10),
      readerB.readSnapshot(client: SessionClientRole.mcp),
      readerB.readEvents(after: 5, limit: 25, client: SessionClientRole.mcp),
      Future.value(
        readerA.asDiagnosticReader().readEvents(sessionId: 'sess-A', after: 0),
      ),
    ]);

    expect((results[0] as VfDiagnosticSnapshot).identity.sessionId, 'sess-A');
    final eventsA = results[1] as VfEventsResponse;
    expect(eventsA.status, VfCursorStatus.current);
    expect(eventsA.events, hasLength(1));
    expect(eventsA.nextSequence, 2);
    expect((results[2] as VfDiagnosticSnapshot).identity.sessionId, 'sess-B');
    final eventsB = results[3] as VfEventsResponse;
    expect(eventsB.identity.appId, 'com.example.other_app');
    expect((results[4] as VfDiagnosticPage).events, hasLength(1));

    // DWDS error-as-result `{version: 1, error: 'mcp_denied'}` maps cleanly
    // without leaking any token or raw transport details.
    runtimeB.forcedSnapshotError = 'mcp_denied';
    await expectLater(
      readerB.readSnapshot(client: SessionClientRole.mcp),
      throwsA(
        isA<InspectionException>()
            .having((e) => e.code, 'code', InspectionErrorCode.mcpDenied)
            .having((e) => e.remoteErrorCode, 'remoteErrorCode', 'mcp_denied')
            .having(
              (e) => e.toString(),
              'toString',
              isNot(contains(_secretTokenB)),
            ),
      ),
    );

    // Token sanitizer strips raw and URL-encoded tokens and transport URLs.
    final sanitized = sanitizeInspectionText(
      'Failed at ws://127.0.0.1:41500/$_secretTokenA/ws token=${Uri.encodeComponent(_secretTokenA)}',
      secrets: [_secretTokenA],
    );
    expect(sanitized, isNot(contains(_secretTokenA)));
    expect(sanitized, isNot(contains(Uri.encodeComponent(_secretTokenA))));
  });

  test(
    'debugger RPC failures report the operation without remote details',
    () async {
      final responses = StreamController<Object?>();
      final session = await VmServiceSession.connect(
        Uri.parse('ws://127.0.0.1:41500/$_secretTokenA'),
        connector: (_, {required timeout}) async =>
            VmService(responses.stream, (request) {
              final frame = jsonDecode(request) as Map<String, Object?>;
              responses.add(
                jsonEncode({
                  'jsonrpc': '2.0',
                  'id': frame['id'],
                  'error': {
                    'code': -32603,
                    'message': 'Remote detail $_secretTokenA',
                  },
                }),
              );
            }, disposeHandler: responses.close),
      );
      addTearDown(session.dispose);

      await expectLater(
        session.handshake(appId: _appId, environment: 'dev'),
        throwsA(
          isA<InspectionException>()
              .having(
                (error) => error.code,
                'code',
                InspectionErrorCode.transportFailed,
              )
              .having(
                (error) => error.message,
                'message',
                allOf(
                  contains('getVM (-32603)'),
                  isNot(contains(_secretTokenA)),
                ),
              ),
        ),
      );
    },
  );

  test('DWDS discovery can exceed the diagnostic payload limit', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final sockets = <WebSocket>[];
    final longName = List.filled(280, 'x').join();
    var oversizeSnapshot = false;
    addTearDown(() async {
      for (final socket in sockets) {
        await socket.close();
      }
      await server.close(force: true);
    });

    final identity = const VfDiagnosticIdentity(
      appId: _appId,
      environment: 'dev',
      instanceId: 'inst-ws-1',
      sessionId: 'sess-ws-1',
      role: VfDiagnosticRole.development,
      buildMode: VfDiagnosticBuildMode.debug,
    );
    server.listen((request) async {
      expect(request.uri.path, '/$_secretTokenA');
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      socket.cast<String>().map(jsonDecode).listen((raw) {
        final frame = raw as Map<String, Object?>;
        final method = frame['method'] as String;
        final Object result;
        if (method == 'getVM') {
          result = {
            'type': 'VM',
            'targetCPU': 'Web',
            'hostCPU': 'DWDS',
            'operatingSystem': 'macos',
            'isolates': [
              {'type': '@Isolate', 'id': 'isolates/main', 'name': 'main'},
            ],
          };
        } else if (method == 'getIsolate') {
          result = {
            'type': 'Isolate',
            'id': 'isolates/main',
            'libraries': [
              for (var index = 0; index < 850; index++)
                {
                  'type': '@Library',
                  'id': 'libraries/$index',
                  'name': 'lib$index',
                  'uri': 'package:fixture/lib$index/$longName.dart',
                },
            ],
            'extensionRPCs': [
              vfSessionExtension,
              vfSnapshotExtension,
              vfEventsExtension,
            ],
          };
        } else if (method == vfSessionExtension) {
          result = {
            ...VfDiagnosticHandshake(
              projectId: identity.appId,
              identity: identity,
              inspectionEnabled: true,
              mcpEnabled: true,
              automaticCaptureEnabled: true,
            ).toJson(),
          };
        } else if (method == vfSnapshotExtension) {
          result = VfDiagnosticSnapshot(
            identity: identity,
            sequence: 3,
            time: DateTime.utc(2026, 11, 25, 12, 0),
            sections: {
              'count': 2,
              'scopes': 2,
              if (oversizeSnapshot) 'large': List.filled(1000, longName),
            },
          ).toJson();
        } else {
          result = {'version': 1, 'error': 'unknown_method'};
        }
        socket.add(
          jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
        );
      });
    });

    final endpoint = Uri.parse('ws://127.0.0.1:${server.port}/$_secretTokenA');
    final now = DateTime.utc(2026, 11, 25, 12, 0);
    final store = SessionStore(projectRoot: project.path, clock: () => now);
    await store.write(
      _descriptor(
        projectRoot: canonicalProject,
        recordId: 'ws_real_record_01',
        identity: identity,
        target: FlutterLaunchTarget.web,
        endpoint: endpoint,
        createdAt: now,
      ),
    );

    final reader = SessionReader(store: store);
    final snapshot = await reader.readSnapshot();
    expect(snapshot.identity.sessionId, 'sess-ws-1');
    expect(snapshot.sequence, 3);
    expect(snapshot.sections['count'], 2);
    expect(snapshot.sections, isNot(contains('scopes')));
    oversizeSnapshot = true;
    await expectLater(
      reader.readSnapshot(),
      throwsA(
        isA<InspectionException>().having(
          (error) => error.code,
          'code',
          InspectionErrorCode.protocolError,
        ),
      ),
    );
  });
}

SessionDescriptor _descriptor({
  required String projectRoot,
  required String recordId,
  required Uri endpoint,
  required DateTime createdAt,
  VfDiagnosticIdentity identity = const VfDiagnosticIdentity(
    appId: _appId,
    environment: 'dev',
    instanceId: 'inst-default',
    sessionId: 'sess-default',
    role: VfDiagnosticRole.development,
    buildMode: VfDiagnosticBuildMode.debug,
  ),
  FlutterLaunchTarget target = FlutterLaunchTarget.android,
  bool mcpAllowed = true,
  Duration ttl = const Duration(hours: 1),
  bool allowProductionDebug = false,
}) => SessionDescriptor(
  recordId: recordId,
  projectRoot: projectRoot,
  identity: identity,
  target: target,
  endpoint: endpoint,
  mcpAllowed: mcpAllowed,
  allowProductionDebug: allowProductionDebug,
  createdAt: createdAt,
  expiresAt: createdAt.add(ttl),
);

Future<void> _writeProjectManifest(
  Directory project, {
  required String projectName,
  bool allowProductionDebug = false,
}) async {
  final manifest = EnvironmentManifest.defaults(projectName: projectName);
  var yaml = manifest
      .renderVfYaml()
      .replaceFirst('environments:', 'default_environment: dev\nenvironments:')
      .replaceFirst('\n  dev:\n', '\n  dev:\n    role: development\n')
      .replaceFirst('\n  staging:\n', '\n  staging:\n    role: staging\n')
      .replaceFirst('\n  prod:\n', '\n  prod:\n    role: production\n');
  if (allowProductionDebug) {
    yaml = yaml.replaceFirst(
      'debug_inspection: false',
      'debug_inspection: true',
    );
  }
  await File('${project.path}/vf.yaml').writeAsString(yaml);
  await Directory('${project.path}/config').create(recursive: true);
  for (final env in manifest.environments) {
    var dotenv = manifest.renderEnvFile(env);
    if (allowProductionDebug && env.name == 'prod') {
      dotenv = dotenv.replaceFirst(
        'VF_DEBUG_INSPECTION=false',
        'VF_DEBUG_INSPECTION=true',
      );
    }
    await File('${project.path}/${env.envFile}').writeAsString(dotenv);
  }
}

Future<FlutterLaunchPlan> _makePlan(
  String projectRoot, {
  required String env,
  required FlutterLaunchTarget target,
  required String deviceId,
}) async {
  final launchEnv = await FlutterLaunchEnvironment.load(projectRoot, env);
  return FlutterLaunchPlan.run(
    workingDirectory: projectRoot,
    environment: launchEnv,
    target: target,
    deviceId: deviceId,
  );
}

void _startPublisher(SessionPublisher publisher, Uri endpoint) {
  publisher.onMachineEvent(
    const FlutterMachineEvent.lifecycle(
      FlutterMachineEventKind.start,
      _flutterAppId,
    ),
  );
  final webOrigin = publisher.plan.webOrigin;
  if (webOrigin != null) {
    publisher.onMachineEvent(
      FlutterMachineEvent.webLaunchUrl(_flutterAppId, webOrigin),
    );
  }
  publisher
    ..onMachineEvent(FlutterMachineEvent.debugPort(_flutterAppId, endpoint))
    ..onMachineEvent(
      const FlutterMachineEvent.lifecycle(
        FlutterMachineEventKind.started,
        _flutterAppId,
      ),
    );
}

final class _FakeRuntime {
  _FakeRuntime({
    required this.target,
    required this.identity,
    required this.mcpAllowed,
  });

  final FlutterLaunchTarget target;
  VfDiagnosticIdentity identity;
  bool mcpAllowed;
  bool inspectionRegistered = true;
  String? forcedSnapshotError;
}

final class _FakeVmHarness {
  _FakeVmHarness(this.runtimes);

  final Map<Uri, _FakeRuntime> runtimes;

  Future<VmService> connect(Uri endpoint, {required Duration timeout}) async {
    final runtime = runtimes[endpoint];
    if (runtime == null) {
      throw const SocketException('No fake runtime bound to endpoint.');
    }
    final incoming = StreamController<Object?>();
    return VmService(
      incoming.stream,
      (String raw) {
        final frame = jsonDecode(raw) as Map<String, Object?>;
        final id = frame['id'];
        final method = frame['method'] as String;
        final params = (frame['params'] as Map<String, Object?>?) ?? const {};
        final Map<String, Object?> result = _handle(runtime, method, params);
        scheduleMicrotask(() {
          if (!incoming.isClosed) {
            incoming.add(
              jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}),
            );
          }
        });
      },
      disposeHandler: () async {
        await incoming.close();
      },
    );
  }

  Map<String, Object?> _handle(
    _FakeRuntime runtime,
    String method,
    Map<String, Object?> params,
  ) {
    final isWeb = runtime.target == FlutterLaunchTarget.web;
    if (method == 'getVM') {
      return {
        'type': 'VM',
        'targetCPU': isWeb ? 'Web' : 'arm64',
        'hostCPU': isWeb ? 'DWDS' : 'arm64',
        'operatingSystem': isWeb ? 'macos' : runtime.target.name,
        'isolates': [
          {'type': '@Isolate', 'id': 'isolates/main', 'name': 'main'},
        ],
      };
    }
    if (method == 'getIsolate') {
      return {
        'type': 'Isolate',
        'id': params['isolateId'],
        'extensionRPCs': [
          if (runtime.inspectionRegistered) ...[
            vfSessionExtension,
            vfSnapshotExtension,
            vfEventsExtension,
          ],
        ],
      };
    }
    if (method == vfSessionExtension) {
      if (params['appId'] != runtime.identity.appId ||
          params['environment'] != runtime.identity.environment) {
        return {'version': 1, 'error': 'session_not_found'};
      }
      return VfDiagnosticHandshake(
        projectId: runtime.identity.appId,
        identity: runtime.identity,
        inspectionEnabled: true,
        mcpEnabled: runtime.mcpAllowed,
        automaticCaptureEnabled: true,
      ).toJson();
    }
    if (method == vfSnapshotExtension) {
      if (runtime.forcedSnapshotError != null) {
        return {'version': 1, 'error': runtime.forcedSnapshotError};
      }
      if (!_matchesParams(runtime.identity, params)) {
        return {'version': 1, 'error': 'stale_session'};
      }
      if (params['client'] == 'mcp' &&
          (!runtime.mcpAllowed ||
              isProductionEnvironment(runtime.identity.environment))) {
        return {'version': 1, 'error': 'mcp_denied'};
      }
      return VfDiagnosticSnapshot(
        identity: runtime.identity,
        sequence: 1,
        time: DateTime.utc(2026, 11, 25, 12, 0),
        sections: {'client': params['client']},
      ).toJson();
    }
    if (method == vfEventsExtension) {
      if (!_matchesParams(runtime.identity, params)) {
        return {'version': 1, 'error': 'stale_session'};
      }
      if (params['client'] == 'mcp' &&
          (!runtime.mcpAllowed ||
              isProductionEnvironment(runtime.identity.environment))) {
        return {'version': 1, 'error': 'mcp_denied'};
      }
      final event = VfDiagnosticEvent(
        identity: runtime.identity,
        sequence: 1,
        time: DateTime.utc(2026, 11, 25, 12, 0),
        category: 'lifecycle',
        severity: 'info',
        operation: 'scope.created',
      );
      return {
        'version': vfDiagnosticProtocolVersion,
        'identity': runtime.identity.toJson(),
        'status': VfCursorStatus.current.name,
        'nextSequence': 2,
        'events': [event.toJson()],
      };
    }
    return {'version': 1, 'error': 'unknown_method'};
  }

  bool _matchesParams(
    VfDiagnosticIdentity identity,
    Map<String, Object?> params,
  ) =>
      params['appId'] == identity.appId &&
      params['environment'] == identity.environment &&
      params['instanceId'] == identity.instanceId &&
      params['sessionId'] == identity.sessionId;
}
