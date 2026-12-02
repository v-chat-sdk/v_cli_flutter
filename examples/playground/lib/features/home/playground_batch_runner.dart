import 'package:playground/framework/vf.dart';

import 'playground_fixture.dart';

abstract interface class PlaygroundBatchRunner {
  static const capability = VfCapabilityKey<PlaygroundBatchRunner>(
    'playground.batch_runner',
  );
  static const binding = VfKey<PlaygroundBatchRunner>(
    qualifier: 'playground.batch_runner',
  );

  ({int accepted, int rejected}) run(PlaygroundFixture fixture);
}
