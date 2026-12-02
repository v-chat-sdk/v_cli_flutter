part of '../vf_flutter.dart';

/// A specific modal. Native dismissal settles [result] before transitions end.
/// Calling [dismiss] requests exact removal and awaits owned cleanup. A
/// cleanup callback failure is reported on [dismiss] as a [VfFailure].
typedef VfModalHandle<T> = ({
  String id,
  Future<T?> result,
  Future<void> Function([T? value]) dismiss,
});

/// A specific notification. Owner retirement or host withdrawal yields null.
/// Dismissal waits for the host to remove the pending entry or for the native
/// messenger to acknowledge removing the active entry.
typedef VfSnackbarHandle = ({
  String id,
  Future<SnackBarClosedReason?> result,
  Future<void> Function() dismiss,
});

typedef VfShowSnackbar = VfSnackbarHandle Function(
  String message, {
  Duration duration,
  SnackBarAction? action,
});

typedef VfTargetModal = VfModalHandle<T> Function<T>(
  VfScope owner,
  WidgetBuilder builder, {
  required bool barrierDismissible,
  required FutureOr<void> Function()? onDispose,
});

/// The injectable Flutter presentation port. Replacements must honor the
/// supplied owner and settle and clean up only the entry in the returned handle.
typedef VfPresentationTarget = ({
  VfTargetModal openDialog,
  VfTargetModal openSheet,
  VfSnackbarHandle Function(VfScope owner, SnackBar snackBar) openSnackbar,
});

typedef VfModalPresentation = ({
  VfModalHandle<T> Function<T>(
    WidgetBuilder builder, {
    bool barrierDismissible,
    FutureOr<void> Function()? onDispose,
  })
  open,
  Future<T?> Function<T>(
    WidgetBuilder builder, {
    bool barrierDismissible,
    FutureOr<void> Function()? onDispose,
  })
  show,
});

typedef VfSnackbarPresentation = ({
  VfShowSnackbar show,
  VfSnackbarHandle Function(SnackBar) open,
});

/// Inject this handle into a feature with its explicit route or session scope.
/// An application can use the same API with its runtime's root scope.
final class VfScopedPresentation {
  const VfScopedPresentation({required this.owner, required this.target});

  final VfScope owner;
  final VfPresentationTarget target;

  VfModalPresentation get dialog => (open: _openDialog, show: _showDialog);

  VfModalPresentation get sheet => (open: _openSheet, show: _showSheet);

  VfSnackbarPresentation get snackbar =>
      (show: _showSnackbar, open: _openSnackbar);

  VfModalHandle<T> _openDialog<T>(
    WidgetBuilder builder, {
    bool barrierDismissible = true,
    FutureOr<void> Function()? onDispose,
  }) {
    _requirePresentationOwner(owner, 'dialog.open');
    return target.openDialog<T>(
      owner,
      builder,
      barrierDismissible: barrierDismissible,
      onDispose: onDispose,
    );
  }

  Future<T?> _showDialog<T>(
    WidgetBuilder builder, {
    bool barrierDismissible = true,
    FutureOr<void> Function()? onDispose,
  }) async => _openDialog<T>(
    builder,
    barrierDismissible: barrierDismissible,
    onDispose: onDispose,
  ).result;

  VfModalHandle<T> _openSheet<T>(
    WidgetBuilder builder, {
    bool barrierDismissible = true,
    FutureOr<void> Function()? onDispose,
  }) {
    _requirePresentationOwner(owner, 'sheet.open');
    return target.openSheet<T>(
      owner,
      builder,
      barrierDismissible: barrierDismissible,
      onDispose: onDispose,
    );
  }

  Future<T?> _showSheet<T>(
    WidgetBuilder builder, {
    bool barrierDismissible = true,
    FutureOr<void> Function()? onDispose,
  }) async => _openSheet<T>(
    builder,
    barrierDismissible: barrierDismissible,
    onDispose: onDispose,
  ).result;

  VfSnackbarHandle _showSnackbar(
    String message, {
    Duration duration = const Duration(seconds: 4),
    SnackBarAction? action,
  }) => _openSnackbar(
    SnackBar(content: Text(message), duration: duration, action: action),
  );

  VfSnackbarHandle _openSnackbar(SnackBar snackBar) {
    _requirePresentationOwner(owner, 'snackbar.open');
    return target.openSnackbar(owner, snackBar);
  }
}

void _requirePresentationOwner(VfScope owner, String operation) {
  if (!owner.isOpen) {
    throw VfFailure(
      code: 'presentation_owner_closed',
      operation: operation,
      message: 'Use a presentation handle belonging to an open scope.',
    );
  }
}
