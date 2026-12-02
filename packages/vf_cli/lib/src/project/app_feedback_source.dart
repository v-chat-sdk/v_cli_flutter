/// Renders the app-owned utility for `lib/utils/app_feedback.dart`.
String renderAppFeedback() => '''
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../framework/vf.dart';

/// App feedback owned by the supplied route, session, or application scope.
final class AppFeedback {
  const AppFeedback(this._presentation, {required this.reportCleanupFailure});

  final VfScopedPresentation _presentation;

  /// Receives a loading dialog dismissal error when its task also fails.
  final FutureOr<void> Function(Object error, StackTrace stackTrace)
  reportCleanupFailure;

  VfSnackbarHandle showMessage(String message) =>
      _presentation.snackbar.show(message);

  /// Returns false when the user cancels or the dialog closes without a choice.
  Future<bool> confirm({
    required String title,
    required String message,
    String cancelLabel = 'Cancel',
    String confirmLabel = 'Confirm',
  }) async {
    final decision = Completer<bool>();
    late final VfModalHandle<bool> confirmation;

    void choose(bool value) {
      if (decision.isCompleted) return;
      decision.complete(() async {
        await confirmation.dismiss(value);
        return await confirmation.result ?? false;
      }());
    }

    confirmation = _presentation.dialog.open<bool>(
      (_) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => choose(false), child: Text(cancelLabel)),
          TextButton(onPressed: () => choose(true), child: Text(confirmLabel)),
        ],
      ),
    );

    unawaited(
      confirmation.result.then<void>(
        (value) {
          if (!decision.isCompleted) decision.complete(value ?? false);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!decision.isCompleted) decision.completeError(error, stackTrace);
        },
      ),
    );
    return decision.future;
  }

  /// Runs a task and awaits dismissal of its loading dialog.
  ///
  /// If dismissal is the only failure, it is thrown to the caller.
  /// If the task also fails, its original error and stack trace are preserved.
  Future<T> withLoading<T>(
    FutureOr<T> Function() run, {
    String message = 'Loading…',
  }) async {
    final loading = _presentation.dialog.open<void>(
      (_) => PopScope<void>(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Flexible(child: Text(message)),
            ],
          ),
        ),
      ),
      barrierDismissible: false,
    );

    var taskFailed = false;
    try {
      return await run();
    } catch (_) {
      taskFailed = true;
      rethrow;
    } finally {
      try {
        await loading.dismiss();
      } catch (error, stackTrace) {
        if (!taskFailed) rethrow;
        try {
          await reportCleanupFailure(error, stackTrace);
        } catch (_) {
          // Keep the task failure even if the diagnostic callback fails.
        }
      }
    }
  }
}
''';
