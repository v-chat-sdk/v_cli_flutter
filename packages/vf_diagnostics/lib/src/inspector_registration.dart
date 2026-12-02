part of 'snapshot_registry.dart';

/// Disposable handle for an owner-scoped diagnostic snapshot inspector.
final class VfInspectorRegistration {
  VfInspectorRegistration._({
    required this.namespace,
    required this.ownerId,
    required this._onDispose,
    bool disposed = false,
  }) : _isDisposed = disposed;

  /// Returns an already-disposed handle for no-op diagnostics.
  factory VfInspectorRegistration.noop({
    required String namespace,
    required String ownerId,
  }) => VfInspectorRegistration._(
    namespace: namespace,
    ownerId: ownerId,
    onDispose: _noopDispose,
    disposed: true,
  );

  static void _noopDispose() {}

  final String namespace;
  final String ownerId;
  final void Function() _onDispose;
  bool _isDisposed;

  bool get isDisposed => _isDisposed;

  /// Unregisters this inspector. Idempotent.
  void dispose() {
    if (_isDisposed) {
      return;
    }
    _isDisposed = true;
    _onDispose();
  }

  void _markDisposed() {
    _isDisposed = true;
  }
}
