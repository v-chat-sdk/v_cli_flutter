import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vf_flutter/vf_flutter.dart';

const _identity = VfDiagnosticIdentity(
  appId: 'app',
  environment: 'dev',
  instanceId: 'instance',
  sessionId: 'session',
);

void main() {
  test(
    'registry exports four metadata sections without exposing app values',
    () async {
      var creations = 0;
      final policy = VfDiagnosticsConfig();
      final diagnostics = VfDiagnosticRegistry(
        identity: _identity,
        config: policy,
      );
      final runtime = await VfRuntime.start(
        snapshotLimit: 64,
        registrations: [
          VfRegistration.singleton(
            const VfKey<int>(qualifier: 'private-fixture'),
            (_) => ++creations,
          ),
        ],
      );
      final inspection = VfScopeInspection.register(
        root: runtime.root,
        diagnostics: diagnostics,
        policy: policy,
      );
      final child = runtime.root.openChild();
      final report = inspection.observeController(child)!;
      report((
        lifecycle: 'ready',
        signalCount: 2,
        computedCount: 1,
        writeCount: 3,
      ));
      final sections = (await diagnostics.snapshot()).sections;
      expect(sections.keys.toSet(), {
        'vf.scopes',
        'vf.dependencies',
        'vf.controllers',
        'vf.state',
      });
      List<dynamic> items(String key) =>
          (sections['vf.$key'] as Map)['items'] as List;
      expect(items('scopes').last['parentId'], runtime.root.id);
      expect(items('dependencies').single['state'], 'registered');
      final id = items('controllers').single['controllerId'];
      expect(items('controllers').single, {
        'controllerId': id,
        'scopeId': child.id,
        'lifecycle': 'ready',
      });
      expect(items('state').single, {
        'controllerId': id,
        'scopeId': child.id,
        'signalCount': 2,
        'computedCount': 1,
        'writeCount': 3,
      });
      expect(jsonEncode(sections), isNot(contains('private-fixture')));
      expect(creations, 0);
      final other = await VfRuntime.start();
      expect(inspection.observeController(other.root), isNull);
      await other.close();
      report((
        lifecycle: 'disposed',
        signalCount: 0,
        computedCount: 0,
        writeCount: 0,
      ));
      await child.close();
      final after = (await diagnostics.snapshot()).sections;
      expect((after['vf.controllers'] as Map)['items'], isEmpty);
      expect((after['vf.state'] as Map)['items'], isEmpty);
      expect((after['vf.scopes'] as Map)['items'], hasLength(1));
      await runtime.close();
      diagnostics.dispose();
    },
  );

  test(
    'caps rows and preserves complete JSON sections under byte limits',
    () async {
      final policy = VfDiagnosticsConfig(maxPayloadBytes: 520);
      final diagnostics = VfDiagnosticRegistry(
        identity: _identity,
        config: policy,
      );
      final runtime = await VfRuntime.start(
        snapshotLimit: 64,
        registrations: [
          for (var i = 0; i < 36; i++)
            VfRegistration.value(VfKey<int>(qualifier: 'private-$i'), i),
        ],
      );
      addTearDown(runtime.close);
      addTearDown(diagnostics.dispose);
      final inspection = VfScopeInspection.register(
        root: runtime.root,
        diagnostics: diagnostics,
        policy: policy,
      );
      final releases = <void Function(VfControllerInspectionUpdate)>[];
      for (var i = 0; i < 20; i++) {
        final child = runtime.root.openChild();
        releases.add(inspection.observeController(child)!);
      }
      final sections = (await diagnostics.snapshot()).sections;
      for (final section in sections.values.cast<Map>()) {
        expect(section['truncated'], isTrue);
        expect(section['items'], isNotEmpty);
        expect(utf8.encode(jsonEncode(section)).length, lessThanOrEqualTo(520));
      }
      for (final release in releases) {
        release((
          lifecycle: 'disposed',
          signalCount: 0,
          computedCount: 0,
          writeCount: 0,
        ));
      }
      final empty = (await diagnostics.snapshot()).sections;
      expect(empty['vf.controllers'], {'truncated': false, 'items': []});
      expect(empty['vf.state'], {'truncated': false, 'items': []});
    },
  );

  test(
    'respects available capacity and independently allowed namespaces',
    () async {
      final policy = VfDiagnosticsConfig(
        maxInspectors: 1,
        allowedNamespaces: {'vf.state'},
      );
      final diagnostics = VfDiagnosticRegistry(
        identity: _identity,
        config: policy,
      );
      final runtime = await VfRuntime.start(snapshotLimit: 16);
      addTearDown(runtime.close);
      addTearDown(diagnostics.dispose);
      final inspection = VfScopeInspection.register(
        root: runtime.root,
        diagnostics: diagnostics,
        policy: policy,
      );
      final child = runtime.root.openChild();
      final report = inspection.observeController(child)!;
      report((
        lifecycle: 'value-never-exported',
        signalCount: -1,
        computedCount: 0,
        writeCount: 0,
      ));
      final sections = (await diagnostics.snapshot()).sections;
      expect(sections.keys, ['vf.state']);
      expect(jsonEncode(sections), isNot(contains('value-never-exported')));
      await child.close();
      expect(
        ((await diagnostics.snapshot()).sections['vf.state'] as Map)['items'],
        isEmpty,
      );
      expect(inspection.observeController(child), isNull);
      final another = VfScopeInspection.register(
        root: runtime.root,
        diagnostics: diagnostics,
        policy: policy,
      );
      expect(another.observeController(runtime.root), isNull);
      diagnostics.unregisterOwner(runtime.root.id);
      expect(inspection.observeController(runtime.root), isNull);
    },
  );

  test(
    'reports incomplete rows when the string limit excludes a field',
    () async {
      final policy = VfDiagnosticsConfig(
        maxStringLength: 16,
        allowedNamespaces: {'vf.scopes'},
      );
      final diagnostics = VfDiagnosticRegistry(
        identity: _identity,
        config: policy,
      );
      final runtime = await VfRuntime.start(snapshotLimit: 16);
      addTearDown(runtime.close);
      addTearDown(diagnostics.dispose);
      VfScopeInspection.register(
        root: runtime.root,
        diagnostics: diagnostics,
        policy: policy,
      );
      expect((await diagnostics.snapshot()).sections['vf.scopes'], {
        'truncated': true,
        'items': [],
      });
    },
  );
}
