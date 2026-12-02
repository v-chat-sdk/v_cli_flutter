part of '../vf_flutter.dart';

/// Provides an explicit scope to descendants, independent of navigation.
final class VfScopeBinding extends StatefulWidget {
  /// Makes an existing scope visible. The caller retains ownership.
  const VfScopeBinding({
    super.key,
    required VfScope this._scope,
    required this.child,
  }) : _parent = null,
       _registrations = const [];

  /// Owns a child of [_parent] or of the nearest bound scope.
  ///
  /// Declarations apply when the child scope is created. Use a new widget key
  /// to replace the declarations while keeping the same parent.
  const VfScopeBinding.child({
    super.key,
    this._parent,
    this._registrations = const [],
    required this.child,
  }) : _scope = null;

  final VfScope? _scope;
  final VfScope? _parent;
  final Iterable<VfRegistration<Object>> _registrations;
  final Widget child;

  static VfScope? maybeOf(BuildContext context) =>
      _InheritedScope.maybeOf(context)?.scope;

  static VfScope of(BuildContext context) =>
      maybeOf(context) ??
      (throw const VfFailure(
        code: 'scope_binding_missing',
        operation: 'scope_lookup',
        message: 'Use a context under VfApp or provide a VfScopeBinding.',
      ));

  @override
  State<VfScopeBinding> createState() => _VfScopeBindingState();
}

final class _VfScopeBindingState extends State<VfScopeBinding> {
  VfScope? _bound;
  VfScope? _owned;
  _FlutterDiagnosticWriter? _writer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bind();
  }

  @override
  void didUpdateWidget(VfScopeBinding oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bind();
  }

  void _bind() {
    final inherited = _InheritedScope.maybeOf(context);
    final supplied = widget._scope;
    final source = supplied ?? widget._parent ?? inherited?.scope;
    if (source == null) {
      _releaseOwned();
      _bound = null;
      throw const VfFailure(
        code: 'scope_binding_missing',
        operation: 'open_child',
        message: 'Provide a parent or place the child under a bound scope.',
      );
    }

    if (_owned != null &&
        (supplied != null || !identical(_owned!.parent, source))) {
      _releaseOwned();
    }
    _writer =
        inherited != null &&
            identical(_rootOf(inherited.scope), _rootOf(source))
        ? inherited.writer
        : null;
    try {
      _bound =
          supplied ??
          (_owned ??= source.openChild(registrations: widget._registrations));
    } on Object {
      _bound = null;
      _writer?.failure('scope_open_failed', 'scope_open_failed', source);
      rethrow;
    }
  }

  void _releaseOwned() {
    final owned = _owned;
    _owned = null;
    if (owned != null) unawaited(_closeFromWidget(owned, _writer));
  }

  @override
  void dispose() {
    _releaseOwned();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _bound;
    if (scope == null) return const SizedBox.shrink();
    return _InheritedScope(scope: scope, writer: _writer, child: widget.child);
  }
}
