import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:v_cli_flutter/v_cli_flutter.dart';

import '../../vf_flutter/test/support/presentation_session_backend.dart';
import '../../vf_router/test/support/route_test_frames.dart'
    show completeWithFrames;

typedef _Session = ({
  String account,
  VfSessionGeneration owner,
  VfSessionVisibilityHost host,
  PageController pager,
});
typedef _Profile = ({VfScope scope, TextEditingController input});

void main() {
  testWidgets('a retained profile cannot deliver retired account work', (
    tester,
  ) async {
    final runtime = await VfRuntime.start();
    final backend = PresentationSessionBackend();
    final authority = backend.authority(runtime);
    final cancellations = <String>[];
    final inputsDisposed = <String>[];
    final delivered = <String>[];
    final errors = <Object>[];
    final profiles = <String, _Profile>{};
    final responses = {
      for (final account in ['A', 'B'])
        account: StreamController<String>.broadcast(
          sync: true,
          onCancel: () => cancellations.add(account),
        ),
    };
    final lateLoad = Completer<String>();
    Future<bool>? appliedLateLoad;
    Future<VfSessionGeneration>? switching;

    _Session session(String account, VfSessionGeneration owner) => (
      account: account,
      owner: owner,
      host: VfSessionVisibilityHost(owner),
      pager: owner.scope.own(
        PageController(),
        dispose: (pager) => pager.dispose(),
      ),
    );
    final first = session('A', await authority.switchTo('A'));
    final selected = ValueNotifier(first);
    final oldShell = find.byKey(
      const ValueKey('account-A'),
      skipOffstage: false,
    );
    backend.attachmentMounted = () => oldShell.evaluate().isNotEmpty;

    Widget profile(_Session session) {
      final account = session.account;
      final scope = session.owner.scope.openChild();
      final input = scope.own(
        TextEditingController(),
        dispose: (input) {
          input.dispose();
          inputsDisposed.add(account);
        },
      );
      profiles[account] = (scope: scope, input: input);
      final message = scope.own(
        ValueNotifier('Waiting for $account profile'),
        dispose: (message) => message.dispose(),
      );
      final controller = VfController(scope: scope);
      void accept(String value) {
        delivered.add(value);
        message.value = value;
      }

      void showError(Object error, StackTrace _) {
        errors.add(error);
        message.value = 'Account $account stream: $error';
      }

      final subscription = controller.ownedSubscription<String>(
        accept,
        onError: showError,
      );
      unawaited(subscription.replace(responses[account]!.stream));
      if (account == 'A') {
        appliedLateLoad = controller.runGuarded(
          task: (_) => lateLoad.future,
          onValue: accept,
          onError: showError,
        );
      }
      return VfScopeBinding(
        scope: scope,
        child: Column(
          children: [
            TextField(
              key: ValueKey('profile-input-$account'),
              controller: input,
              decoration: InputDecoration(labelText: 'Account $account draft'),
            ),
            ValueListenableBuilder(
              valueListenable: message,
              builder: (_, value, _) => Text(value),
            ),
          ],
        ),
      );
    }

    try {
      await tester.pumpWidget(
        VfApp.runtime(
          runtime: runtime,
          builder: (_) => MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: selected,
                builder: (_, session, _) => session.host.bind(
                  (_) => Column(
                    key: ValueKey('account-${session.account}'),
                    children: [
                      Row(
                        children: [
                          TextButton(
                            onPressed: () => session.pager.jumpToPage(0),
                            child: const Text('Home tab'),
                          ),
                          TextButton(
                            onPressed: () => session.pager.jumpToPage(1),
                            child: const Text('Profile tab'),
                          ),
                        ],
                      ),
                      Expanded(
                        child: PageView.builder(
                          controller: session.pager,
                          itemCount: 2,
                          itemBuilder: (_, index) => index == 0
                              ? Text('Account ${session.account} home')
                              : _RetainedProfile(
                                  create: () => profile(session),
                                ),
                        ),
                      ),
                    ],
                  ),
                  fallback: const Text('Public account selector'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(profiles, isEmpty);
      expect(find.text('Account A home'), findsOneWidget);

      await tester.tap(find.text('Profile tab'));
      await tester.pumpAndSettle();
      final profileA = profiles['A']!;
      final fieldA = find.byKey(const ValueKey('profile-input-A'));
      final originalField = tester.element(fieldA);
      final sourceA = responses['A']!;
      expect(sourceA.hasListener, isTrue);
      sourceA.add('Account A profile data');
      await tester.pump();
      expect(find.text('Account A profile data'), findsOneWidget);
      await tester.enterText(fieldA, 'Unsaved private A draft');

      await tester.tap(find.text('Home tab'));
      await tester.pumpAndSettle();
      expect(find.text('Account A home'), findsOneWidget);
      expect(profileA.scope.isOpen, isTrue);
      await tester.tap(find.text('Profile tab'));
      await tester.pumpAndSettle();
      expect(tester.element(fieldA), same(originalField));
      expect(find.text('Unsaved private A draft'), findsOneWidget);
      await tester.tap(find.text('Home tab'));
      await tester.pumpAndSettle();

      await Future<void>.microtask(() {
        switching = authority.switchTo('B');
        expect(profileA.scope.isOpen, isFalse);
        expect(sourceA.hasListener, isTrue);
        // Deliver while the source is still subscribed but A is fenced.
        sourceA.add('Stale A stream data');
        sourceA.addError(StateError('A permission denied after switch'));
        expect(delivered, ['Account A profile data']);
        expect(errors, isEmpty);
      });
      await tester.pump();
      expect(oldShell, findsNothing);
      expect(find.text('Public account selector'), findsOneWidget);
      final next = await completeWithFrames(tester, switching!);
      expect(next.id, isNot(first.owner.id));
      expect(cancellations, ['A']);
      expect(inputsDisposed, ['A']);
      expect(sourceA.hasListener, isFalse);
      expect(backend.purgeCalls.map((call) => call.$2), [false, false]);

      selected.value = session('B', next);
      await tester.pumpAndSettle();
      expect(find.text('Account B home'), findsOneWidget);
      expect(profiles.containsKey('B'), isFalse);
      await tester.tap(find.text('Profile tab'));
      await tester.pumpAndSettle();
      final profileB = profiles['B']!;
      final fieldB = find.byKey(const ValueKey('profile-input-B'));
      expect(profileB.scope.parent, same(next.scope));
      expect(profileB.scope, isNot(same(profileA.scope)));
      expect(profileB.input, isNot(same(profileA.input)));
      expect(profileB.input.text, isEmpty);
      expect(VfScopeBinding.of(tester.element(fieldB)), same(profileB.scope));

      lateLoad.complete('Stale A load completed after B mounted');
      await tester.pump();
      expect(await completeWithFrames(tester, appliedLateLoad!), isFalse);
      final sourceB = responses['B']!;
      expect(sourceB.hasListener, isTrue);
      final liveError = StateError('B temporary error');
      sourceB.addError(liveError);
      await tester.pump();
      expect(errors, [liveError]);
      expect(find.textContaining('B temporary error'), findsOneWidget);
      sourceB.add('Account B profile data');
      await tester.pump();
      await tester.enterText(fieldB, 'Fresh B draft');
      await tester.pump();
      expect(find.text('Fresh B draft'), findsOneWidget);
      expect(find.text('Account B profile data'), findsOneWidget);
      for (final stale in [
        'Unsaved private A draft',
        'Account A profile data',
        'Stale A stream data',
        'A permission denied',
        'Stale A load',
      ]) {
        expect(find.textContaining(stale, skipOffstage: false), findsNothing);
      }
      expect(delivered, ['Account A profile data', 'Account B profile data']);
      expect(tester.takeException(), isNull);
    } finally {
      if (!lateLoad.isCompleted) lateLoad.complete('unused fixture result');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      if (switching case final pending?) {
        await completeWithFrames(tester, pending);
      }
      await completeWithFrames(tester, authority.signOut());
      await completeWithFrames(tester, runtime.close());
      selected.dispose();
      for (final source in responses.values) {
        await source.close();
      }
    }
    expect(cancellations, ['A', 'B']);
    expect(inputsDisposed, ['A', 'B']);
  });
}

final class _RetainedProfile extends StatefulWidget {
  const _RetainedProfile({required this.create});

  final Widget Function() create;

  @override
  State<_RetainedProfile> createState() => _RetainedProfileState();
}

final class _RetainedProfileState extends State<_RetainedProfile>
    with AutomaticKeepAliveClientMixin<_RetainedProfile> {
  late final _child = widget.create();

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _child;
  }
}
