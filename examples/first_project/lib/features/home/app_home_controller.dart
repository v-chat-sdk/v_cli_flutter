import 'package:first_project/framework/vf.dart';
import 'package:first_project/models/demo_profile.dart';

import '../auth/login_route.dart';
import '../auth/services/demo_profile_store_service.dart';

enum DemoTab { home, chats, settings }

final class AppHomeController extends VfController {
  AppHomeController() {
    _tab = ownSignal(DemoTab.home.obs);
    _counter = ownSignal(0.obs);
    _error = ownSignal(vfSignal<String?>(null));
  }

  late final FlutterSignal<DemoTab> _tab;
  late final FlutterSignal<int> _counter;
  late final FlutterSignal<String?> _error;
  DemoProfile? _profile;

  ReadonlySignal<DemoTab> get tab => _tab;
  ReadonlySignal<int> get counter => _counter;
  ReadonlySignal<String?> get error => _error;
  DemoProfile? get profile => _profile;

  @override
  Future<void> onInit() async {
    try {
      final store = await scope!.findAsync(
        DemoProfileStoreService.key,
        cancellation: cancellation,
      );
      final profile = await store.load();
      if (isActive) _profile = profile;
    } on Object {
      writeIfActive(_error, 'Could not read the saved profile.');
    }
  }

  void select(DemoTab tab) => writeIfActive(_tab, tab);

  void addCheckIn() => updateIfActive(_counter, (value) => value + 1);

  Future<void> openLogin() async {
    await runGuarded<void>(
      task: (token) async {
        final router = await scope!.findAsync(VfOfficialModuleSet.routerKey);
        if (!token.isCancelled && isActive) {
          await router.go(const LoginRoute());
        }
      },
      onValue: (_) {},
      onError: (_, _) =>
          writeIfActive(_error, 'Could not open the login page.'),
    );
  }
}
