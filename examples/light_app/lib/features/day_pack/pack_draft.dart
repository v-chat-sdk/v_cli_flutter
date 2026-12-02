import '../../framework/vf.dart';

/// One checklist for the current application runtime.
final class PackDraft {
  static const key = VfKey<PackDraft>();
  static const items = ['Water bottle', 'Rain layer', 'Trail snack'];

  static VfModule module() => VfModule(
    'day_pack.draft',
    registrations: [
      VfRegistration<PackDraft>.lazy(
        key,
        (_) => PackDraft(),
        bindingId: 'day_pack.draft',
        dispose: (draft) => draft._selection.dispose(),
      ),
    ],
  );

  final _selection = vfSignal<Set<String>>(const {});

  Set<String> get packed => _selection.value;

  void setPacked(String item, bool packed) {
    final next = {..._selection.peek()};
    if (packed ? next.add(item) : next.remove(item)) {
      _selection.value = Set.unmodifiable(next);
    }
  }
}
