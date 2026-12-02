import 'dart:async';

import 'package:first_project/framework/vf.dart';

import '../auth/login_route.dart';

final class SplashController extends VfController {
  SplashController() {
    _message = ownSignal(_messages.first.obs);
    _canRetry = ownSignal(false.obs);
  }

  static const _messages = [
    'Opening your workspace',
    'Preparing your workspace',
    'Almost ready',
  ];

  late final FlutterSignal<String> _message;
  late final FlutterSignal<bool> _canRetry;

  ReadonlySignal<String> get message => _message;
  ReadonlySignal<bool> get canRetry => _canRetry;

  @override
  void onReady() {
    final timer = Timer.periodic(const Duration(milliseconds: 1670), (timer) {
      if (timer.tick < _messages.length) {
        writeIfActive(_message, _messages[timer.tick]);
        return;
      }
      timer.cancel();
      unawaited(openLogin());
    });
    ownDisposer(timer.cancel);
  }

  Future<void> openLogin() async {
    if (!writeIfActive(_canRetry, false)) return;
    await runGuarded<void>(
      task: (token) async {
        final router = await scope!.findAsync(VfOfficialModuleSet.routerKey);
        if (!token.isCancelled && isActive) await router.go(const LoginRoute());
      },
      onValue: (_) {},
      onError: (_, _) {
        writeIfActive(_message, 'Could not open the demo.');
        writeIfActive(_canRetry, true);
      },
    );
  }
}
