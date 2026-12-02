import 'dart:io';

/// Places the generated-app and Commerce scenarios in a disposable consumer.
Future<void> main(List<String> args) async {
  if (args.length != 1 || !Directory(args.single).isAbsolute) {
    stderr.writeln('Usage: prepare_android_fixture.dart <absolute-app-path>');
    exitCode = 64;
    return;
  }
  final suite = File.fromUri(Platform.script).parent;
  final repo = suite.parent.parent;
  final project = Directory(args.single);
  if (!project.existsSync() ||
      project.resolveSymbolicLinksSync().startsWith(
        '${repo.resolveSymbolicLinksSync()}${Platform.pathSeparator}',
      ) ||
      !File('${project.path}/lib/features/checks/checks_route.dart')
          .existsSync()) {
    stderr.writeln(
      'Use a disposable full native app with the connected checks route.',
    );
    exitCode = 64;
    return;
  }
  final tests = Directory('${project.path}/integration_test');
  final overlay = Directory('${tests.path}/vf_android_fixture');
  final target = File('${tests.path}/vf_android_acceptance_test.dart');
  if (overlay.existsSync() || target.existsSync()) {
    stderr.writeln('The Android acceptance overlay already exists.');
    exitCode = 64;
    return;
  }
  final commerce = Directory('${repo.path}/examples/ecommerce');
  final files = <String, String>{
    'framework_journey.dart': 'test/framework_journey_test.dart',
    'features/session/session_module.dart':
        'lib/features/session/session_module.dart',
    'features/cart/cart_module.dart': 'lib/features/cart/cart_module.dart',
    'features/catalog/catalog_module.dart':
        'lib/features/catalog/catalog_module.dart',
  };
  for (final MapEntry(:key, :value) in files.entries) {
    final content = File('${commerce.path}/$value').readAsStringSync();
    final output = File('${overlay.path}/$key');
    output.parent.createSync(recursive: true);
    output.writeAsStringSync(
      '// Fixture uses the consumer package graph for transitive VF imports.\n'
      '// ignore_for_file: depend_on_referenced_packages\n\n'
      '${content.replaceAll('package:vf_commerce/', '')}',
    );
  }
  await File('${suite.path}/android_acceptance_test.dart.template')
      .copy(target.path);
  stdout.writeln(target.path);
}
