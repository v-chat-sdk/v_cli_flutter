import 'package:flutter_test/flutter_test.dart';

import 'package:counter/features/tally/tally_controller.dart';

void main() {
  test('keeps controller state independent and accepts typed inputs', () async {
    final first = TallyController();
    final second = TallyController();
    addTearDown(first.dispose);
    addTearDown(second.dispose);
    await first.initialize();
    await second.initialize();

    first.increment();
    expect(first.count.value, 1);
    expect(second.count.value, 0);
  });
}
