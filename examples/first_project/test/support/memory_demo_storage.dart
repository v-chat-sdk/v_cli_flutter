import 'package:first_project/framework/vf.dart';

final class MemoryDemoStorage implements VfStorage {
  final _values = <String, Object?>{};
  bool failNextWrite = false;

  VfModule module() => VfModule(
    'fixture.preferences',
    replaces: {VfPreferencesModule.capability.id: VfPreferencesModule.id},
    providedCapabilities: {
      VfPreferencesModule.capability: VfPreferencesModule.key,
    },
    registrations: [
      VfRegistration<VfStorage>.value(
        VfPreferencesModule.key,
        this,
        bindingId: 'fixture.preferences',
      ),
    ],
  );

  @override
  Object? read(String key) => _values[key];

  @override
  void write(String key, Object? value) {
    if (failNextWrite) {
      failNextWrite = false;
      throw StateError('Controlled fixture write failure.');
    }
    _values[key] = value;
  }

  @override
  void remove(String key) => _values.remove(key);
}
