import 'package:dart_style/dart_style.dart';
import 'package:test/test.dart';

import 'package:vf_cli/src/project/app_feedback_source.dart';

void main() {
  test('renders a deterministic, format-clean scoped feedback utility', () {
    final source = renderAppFeedback();
    final formatter = DartFormatter(
      languageVersion: DartFormatter.latestLanguageVersion,
    );

    expect(renderAppFeedback(), source);
    expect(formatter.format(source), source);
    expect(source, contains("import 'package:material_ui/material_ui.dart';"));
    expect(source, contains("import '../framework/vf.dart';"));
    expect(source, contains('final class AppFeedback'));
    expect(source, contains('VfScopedPresentation'));
    expect(source, contains('VfSnackbarHandle showMessage('));
    expect(source, contains('Future<bool> confirm('));
    expect(source, contains('Future<T> withLoading<T>('));
  });
}
