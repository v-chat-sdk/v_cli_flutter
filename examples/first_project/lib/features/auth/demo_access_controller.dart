import 'dart:async';

import 'package:first_project/framework/vf.dart';
import 'package:first_project/models/demo_profile.dart';

import '../home/app_home_route.dart';
import 'services/demo_profile_store_service.dart';

/// Owns the simulated submission shared by the two demo entry pages.
class DemoAccessController extends VfController {
  DemoAccessController() {
    _error = ownSignal(vfSignal<String?>(null));
    _submission = ownedAction(_saveAndOpen);
  }

  late final FlutterSignal<String?> _error;
  late final VfOwnedAction<DemoProfile> _submission;
  DemoProfile? _savedProfile;

  ReadonlySignal<bool> get busy => _submission.busy;
  ReadonlySignal<String?> get error => _error;
  DemoProfile? get savedProfile => _savedProfile;

  @override
  Future<void> onInit() async {
    try {
      final store = await scope!.findAsync(
        DemoProfileStoreService.key,
        cancellation: cancellation,
      );
      final profile = await store.load();
      if (isActive) _savedProfile = profile;
    } on Object {
      _showError('Could not read the saved profile.');
    }
  }

  Future<void> submit(DemoProfile profile) async {
    if (!isActive || busy.peek()) return;
    writeIfActive(_error, null);
    try {
      await _submission.run(profile);
    } on Object {
      _showError('Could not save the profile. Try again.');
    }
  }

  Future<void> _saveAndOpen(
    DemoProfile profile,
    VfCancellationSignal cancellation,
  ) async {
    final owner = scope!;
    final store = await owner.findAsync(
      DemoProfileStoreService.key,
      cancellation: cancellation,
    );
    final router = await owner.findAsync(
      VfOfficialModuleSet.routerKey,
      cancellation: cancellation,
    );
    if (cancellation.isCancelled) return;

    await _submissionDelay(cancellation);
    if (cancellation.isCancelled || !isActive) return;
    await store.save(profile);

    if (!cancellation.isCancelled && isActive) {
      await router.go(const AppHomeRoute());
    }
  }

  Future<void> openAlternate(String path) async {
    if (!isActive || busy.peek()) return;
    await runGuarded<void>(
      task: (token) async {
        final router = await scope!.findAsync(VfOfficialModuleSet.routerKey);
        if (!token.isCancelled && isActive) {
          await router.go(VfRoute<void>(uri: Uri(path: path)));
        }
      },
      onValue: (_) {},
      onError: (_, _) =>
          _showError('Could not open that page. Please try again.'),
    );
  }

  void _showError(String message) {
    writeIfActive(_error, message);
  }
}

Future<void> _submissionDelay(VfCancellationSignal cancellation) async {
  final done = Completer<void>();
  void finish() {
    if (!done.isCompleted) done.complete();
  }

  final timer = Timer(const Duration(seconds: 2), finish);
  final subscription = cancellation.onCancel(finish);
  try {
    await done.future;
  } finally {
    timer.cancel();
    unawaited(subscription.cancel());
  }
}
