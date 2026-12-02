import 'dart:convert';

import 'package:first_project/framework/vf.dart';
import 'package:first_project/models/demo_profile.dart';

/// Reads and writes the non-secret profile in the active VF namespace.
final class DemoProfileStoreService {
  const DemoProfileStoreService(this._storage);

  static const key = VfKey<DemoProfileStoreService>();
  static const _profileKey = 'demo.profile';
  final VfStorage _storage;

  static VfModule module() => VfModule(
    'demo.profile',
    requiredCapabilities: {VfPreferencesModule.capability},
    registrations: [
      VfRegistration<DemoProfileStoreService>.singleton(
        key,
        (scope) async => DemoProfileStoreService(
          await scope.require(VfPreferencesModule.capability),
        ),
        bindingId: 'demo.profile',
      ),
    ],
  );

  Future<DemoProfile?> load() async {
    final value = await _storage.read(_profileKey);
    if (value is! String) return null;
    try {
      return DemoProfile.fromJson(jsonDecode(value));
    } on FormatException {
      return null;
    }
  }

  Future<void> save(DemoProfile profile) async {
    await _storage.write(_profileKey, jsonEncode(profile.toJson()));
  }
}
