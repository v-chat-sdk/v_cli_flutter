import 'playground_batch_runner.dart';
import 'playground_fixture.dart';

final class SyntheticBatchRunner implements PlaygroundBatchRunner {
  const SyntheticBatchRunner();

  @override
  ({int accepted, int rejected}) run(PlaygroundFixture fixture) {
    final accepted = fixture.records.where((record) => record).length;
    return (accepted: accepted, rejected: fixture.records.length - accepted);
  }
}
