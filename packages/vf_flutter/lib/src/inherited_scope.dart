part of '../vf_flutter.dart';

final class _InheritedScope extends InheritedWidget {
  const _InheritedScope({
    required this.scope,
    required this.writer,
    required super.child,
  });

  final VfScope scope;
  final _FlutterDiagnosticWriter? writer;

  static _InheritedScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_InheritedScope>();

  @override
  bool updateShouldNotify(_InheritedScope oldWidget) =>
      !identical(oldWidget.scope, scope) || oldWidget.writer != writer;
}

VfScope _rootOf(VfScope scope) {
  var root = scope;
  for (var parent = root.parent; parent != null; parent = parent.parent) {
    root = parent;
  }
  return root;
}
