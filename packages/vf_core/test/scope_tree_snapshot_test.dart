import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

void main() {
  test(
    'tree reads detach local metadata without resolving a binding',
    () async {
      var creations = 0;
      final disposed = <String>[];
      const lazy = VfKey<int>(qualifier: 'synthetic-private-qualifier');
      final runtime = await VfRuntime.start(
        snapshotLimit: 16,
        registrations: [
          VfRegistration.singleton(lazy, (_) => ++creations),
          VfRegistration.value(
            const VfKey<Object>(),
            Object(),
            ownership: VfOwnership.scope,
            dispose: (_) => disposed.add('root'),
          ),
        ],
      );
      final child = runtime.root.openChild(
        registrations: [
          VfRegistration.value(
            const VfKey<Object>(),
            Object(),
            ownership: VfOwnership.scope,
            overrideInherited: true,
            dispose: (_) => disposed.add('child'),
          ),
        ],
      );
      final leaf = child.openChild();
      final snapshot = runtime.root.snapshotTree();
      expect(snapshot.scopes.map((s) => s['parentId']), [
        null,
        runtime.root.id,
        child.id,
      ]);
      expect(snapshot.scopes.last['scopeId'], leaf.id);
      expect(snapshot.registrations, hasLength(3));
      expect(snapshot.registrations[0], containsPair('state', 'registered'));
      expect(snapshot.registrations[0], containsPair('qualified', true));
      expect(
        snapshot.registrations[2]['overridesBindingId'],
        snapshot.registrations[1]['bindingId'],
      );
      expect(snapshot.registrations[2]['ownerScopeId'], child.id);
      for (final row in [...snapshot.scopes, ...snapshot.registrations]) {
        expect(
          row.values,
          everyElement(anyOf(isNull, isA<String>(), isA<int>(), isA<bool>())),
        );
      }
      final before = jsonEncode([snapshot.scopes, snapshot.registrations]);
      expect(before, isNot(contains('synthetic-private-qualifier')));
      expect(() => snapshot.registrations[0].clear(), throwsUnsupportedError);
      await child.close();
      expect(
        runtime.root.snapshotTree().scopes.single['scopeId'],
        runtime.root.id,
      );
      final closedChild = child.snapshotTree();
      expect(closedChild.scopes.single['state'], 'closed');
      expect(closedChild.registrations, isEmpty);
      await runtime.close();
      expect(runtime.root.snapshotTree().scopes.single['state'], 'closed');
      expect(runtime.root.snapshotTree().registrations, isEmpty);
      expect(jsonEncode([snapshot.scopes, snapshot.registrations]), before);
      expect(disposed, ['child', 'root']);
      expect(creations, 0);
    },
  );

  test(
    'bounds scopes and declarations independently across the whole tree',
    () async {
      final runtime = await VfRuntime.start(snapshotLimit: 3);
      addTearDown(runtime.close);
      for (var i = 0; i < 20; i++) {
        runtime.root.openChild(
          registrations: [
            for (var j = 0; j < 5; j++)
              VfRegistration.value(VfKey<int>(qualifier: '$j'), j),
          ],
        );
      }
      final snapshot = runtime.root.snapshotTree(
        maxScopes: 8,
        maxRegistrations: 2,
      );
      expect(snapshot.scopes, hasLength(3));
      expect(snapshot.registrations, hasLength(2));
      expect(snapshot.scopesTruncated, isTrue);
      expect(snapshot.registrationsTruncated, isTrue);
      final disabled = await VfRuntime.start(snapshotLimit: 0);
      addTearDown(disabled.close);
      expect(disabled.root.snapshotTree().scopes, isEmpty);
    },
  );

  test(
    'reports in-flight creation and the synchronous closure fence',
    () async {
      final pending = Completer<int>();
      final runtime = await VfRuntime.start(snapshotLimit: 8);
      final child = runtime.root.openChild(
        registrations: [
          VfRegistration.singleton(const VfKey<int>(), (_) => pending.future),
        ],
      );
      final resolving = child.resolve(const VfKey<int>());
      expect(
        runtime.root.snapshotTree().registrations.single['state'],
        'initializing',
      );
      pending.complete(1);
      await resolving;
      expect(
        runtime.root.snapshotTree().registrations.single['state'],
        'initialized',
      );
      final release = Completer<void>();
      child.own(Object(), dispose: (_) => release.future);
      final closing = child.close();
      expect(runtime.root.snapshotTree().scopes.last['state'], 'closing');
      expect(
        runtime.root.snapshotTree().registrations.single['state'],
        'closing',
      );
      release.complete();
      await closing;
      await runtime.close();
    },
  );
}
