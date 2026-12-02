import '../../framework/vf.dart';
import '../day_pack/pack_draft.dart';

final class ReviewController extends VfController {
  late final PackDraft _draft;

  @override
  void onInit() => _draft = scope!.find(PackDraft.key);

  List<String> get packed =>
      PackDraft.items.where(_draft.packed.contains).toList();

  List<String> get remaining =>
      PackDraft.items.where((item) => !_draft.packed.contains(item)).toList();
}
