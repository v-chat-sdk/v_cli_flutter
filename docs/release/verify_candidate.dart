import 'dart:convert';
import 'dart:io';

import '../../integration_tests/vf1/verify_evidence.dart';

Future<void> main(List<String> args) async {
  if (args.length != 4 || args[0] != '--evidence' || args[2] != '--out') {
    exitCode = 64;
    return;
  }
  final out = Directory(args[3]);
  if (out.existsSync()) {
    exitCode = 64;
    return;
  }
  final root = File.fromUri(Platform.script).parent.parent.parent;
  final result = verifyVfReleaseEvidence(
    File('${root.path}/integration_tests/vf1/cases.json'),
    Directory(args[1]),
  );
  await out.create(recursive: true);
  final receipt = File('${out.path}/candidate-review.json');
  await receipt.writeAsString(
    '${const JsonEncoder.withIndent('  ').convert(result)}\n',
  );
  stdout.writeln(receipt.path);
  if (result['status'] != 'pass') exitCode = 78;
}
