import 'package:playground/framework/vf.dart';

final class ActivityController extends VfController {
  ActivityController() {
    _warningsOnly = ownSignal(vfSignal(false));
  }

  late final FlutterSignal<bool> _warningsOnly;

  ReadonlySignal<bool> get warningsOnly => _warningsOnly;

  void filterWarnings(bool onlyWarnings) {
    writeIfActive(_warningsOnly, onlyWarnings);
  }
}
