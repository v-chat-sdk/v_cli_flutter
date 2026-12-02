import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vf_commerce/features/session/session_module.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_storage/vf_storage.dart';

final class _FixturePreferences implements VfStorage {
  final values = <String, Object?>{};

  @override
  Object? read(String key) => values[key];
  @override
  void write(String key, Object? value) => values[key] = value;
  @override
  void remove(String key) => values.remove(key);
}

void main() {
  test('offline command survives reopen, drains once, and stays retired after logout', () async {
    final directory = await Directory.systemTemp.createTemp('vf-commerce-');
    addTearDown(() => directory.delete(recursive: true));
    final preferences = _FixturePreferences();
    Future<({VfRuntime runtime, CommerceSession session})> open() async {
      final runtime = await VfRuntime.start();
      addTearDown(runtime.close);
      final session = CommerceSession(
        runtime: runtime,
        store: openVfSqliteFencedStore(directory.path),
        environment: 'dev',
        preferences: preferences,
      );
      await session.initialize();
      return (runtime: runtime, session: session);
    }

    final first = await open();
    expect(first.session.signedIn, isFalse);
    await first.session.signIn();
    expect(first.session.error, isNull);
    expect(first.session.signedIn, isTrue);
    await first.session.changeOnline(false);
    await first.session.submit('commerce.add', 'mug');
    await first.session.submit('commerce.favorite', 'mug');
    await first.session.submit('commerce.checkout');
    expect(first.session.error, contains('online'));
    expect(first.session.pendingCount, 2);
    await first.session.swapLocale();
    await first.session.toggleTheme();
    await first.runtime.close();

    final reopened = await open();
    final session = reopened.session;
    expect(session.error, isNull);
    expect(session.signedIn, isTrue);
    expect(session.isOnline, isFalse);
    expect(session.locale, 'ar');
    expect(session.isDark, isTrue);
    expect(session.data['cart'], {'mug': 1});
    expect(session.data['favorites'], ['mug']);
    expect(session.pendingCount, 2);
    await session.changeOnline(true);
    await _until(() => session.snapshot?.base.revision == 2);
    await session.submit('commerce.checkout');
    await _until(() => session.snapshot?.base.revision == 3);
    expect(session.data['orders'], [
      {'number': 3, 'items': 1},
    ]);
    expect(session.snapshot!.records, hasLength(2));
    expect(session.snapshot!.records.map((row) => row.command!.type), [
      'commerce.add',
      'commerce.favorite',
    ]);
    expect(session.data['cart'], isEmpty);
    await session.changeOnline(false);
    await session.submit('commerce.add', 'notebook');
    expect(session.pendingCount, 1);
    await session.signIn('demo-b');
    expect(session.account, 'demo-b');
    expect(session.data, isEmpty);
    expect(session.pendingCount, 0);
    await session.submit('commerce.add', 'bag');
    expect(session.pendingCount, 1);
    await session.signIn();
    expect(session.account, 'demo-a');
    expect(session.data, isEmpty);
    expect(session.pendingCount, 0);
    await session.changeOnline(true);
    expect(session.snapshot!.records, isEmpty);
    await session.signOut();
    expect(session.error, isNull);
    expect(session.signedIn, isFalse);
    await session.signIn();
    expect(session.error, isNull);
    expect(session.data, isEmpty);
  });
}

Future<void> _until(bool Function() condition) async {
  final elapsed = Stopwatch()..start();
  while (!condition()) {
    if (elapsed.elapsed > const Duration(seconds: 2)) {
      fail('Expected the journal to settle.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
