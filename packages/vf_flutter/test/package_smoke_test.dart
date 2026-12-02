import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vf_flutter/vf_flutter.dart';

void main() {
  testWidgets('loads the Flutter package in the host widget harness', (
    tester,
  ) async {
    await tester.pumpWidget(
      const SizedBox(key: ValueKey(vfFlutterPackageName)),
    );

    expect(find.byKey(const ValueKey('vf_flutter')), findsOneWidget);
  });
}
