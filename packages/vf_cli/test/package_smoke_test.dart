import 'package:test/test.dart';
import 'package:vf_cli/vf_cli.dart';

void main() {
  test('public library exposes the CLI package marker', () {
    expect(vfCliPackageName, 'vf_cli');
  });
}
