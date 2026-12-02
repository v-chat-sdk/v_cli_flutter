import 'dart:async';

/// A physical acquisition whose test controls completion separately from delivery.
class ControlledAcquisition {
  ControlledAcquisition(this.value);

  final String value;
  final _result = Completer<String>();
  int starts = 0;
  final disposed = <String>[];

  Future<String> start() {
    starts++;
    return _result.future;
  }

  void succeed() => _result.complete(value);

  void fail(Object error) => _result.completeError(error);

  void dispose(String value) => disposed.add(value);
}
