import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';

void main() {
  test('command bytes canonically bind nested payload regardless of order', () {
    final first = VfSyncCommand(
      type: 'cart.add',
      payload: {
        'z': 2,
        'a': {'c': 4, 'b': 3},
      },
    );
    final second = VfSyncCommand(
      type: 'cart.add',
      payload: {
        'a': {'b': 3, 'c': 4},
        'z': 2,
      },
    );
    expect(first.canonical, second.canonical);
    expect(
      VfSyncCommand.fromCanonical(first.canonical).payload,
      second.payload,
    );
    final detached = first.payload as Map;
    detached.clear();
    expect(first.payload, second.payload);
  });

  test('rejects cycles, malformed values and noncanonical bytes', () {
    final cycle = <Object?>[];
    cycle.add(cycle);
    expect(
      () => VfSyncCommand(type: 'cart.add', payload: cycle),
      throwsFormatException,
    );
    expect(
      () => VfSyncCommand(type: 'cart.add', payload: double.infinity),
      throwsFormatException,
    );
    expect(
      () => VfSyncCommand(type: 'cart.add', payload: 'x' * 17000),
      throwsFormatException,
    );
    expect(
      () => VfSyncCommand.fromCanonical(
        '{"v":1, "type":"cart.add","payload":null}',
      ),
      throwsFormatException,
    );
  });
}
