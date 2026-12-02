part of '../vf_flutter.dart';

final class _OwnedDialogRoute<T> extends DialogRoute<T> {
  _OwnedDialogRoute({
    required super.context,
    required super.builder,
    required super.barrierColor,
    required super.barrierDismissible,
    required this._withdrawn,
  });

  final ValueListenable<bool> _withdrawn;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _withdrawableModalContent(
    _withdrawn,
    super.buildTransitions(context, animation, secondaryAnimation, child),
  );

  @override
  Widget buildModalBarrier() =>
      _withdrawableModalBarrier(_withdrawn, super.buildModalBarrier());
}
