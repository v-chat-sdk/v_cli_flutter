part of '../vf_flutter.dart';

final class _OwnedBottomSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _OwnedBottomSheetRoute({
    required super.builder,
    required super.isDismissible,
    required super.modalBarrierColor,
    required super.barrierLabel,
    required super.barrierOnTapHint,
    required this._withdrawn,
  }) : super(isScrollControlled: false);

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
