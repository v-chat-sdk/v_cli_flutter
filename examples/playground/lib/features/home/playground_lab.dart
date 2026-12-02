import 'package:playground/framework/vf.dart';

import 'playground_batch_runner.dart';
import 'playground_fixture.dart';
import 'synthetic_batch_runner.dart';

final class PlaygroundLab {
  PlaygroundLab(this._diagnostics, this._runner)
    : _emitter = _fixtureEmitter(_diagnostics);

  static const namespace = 'playground.fixtures';
  static const event = 'batch.completed';
  static const eventLimit = 64;
  static const key = VfKey<PlaygroundLab>(qualifier: namespace);

  static VfDiagnosticsConfig diagnosticsPolicy() => VfDiagnosticsConfig(
    maxEvents: eventLimit,
    maxPageSize: eventLimit,
    approvedEvents: const {
      '$namespace/$event': {'code', 'completedCount', 'failedCount'},
    },
  );

  static VfModule declare() => VfModule(
    namespace,
    providedCapabilities: {
      PlaygroundBatchRunner.capability: PlaygroundBatchRunner.binding,
    },
    registrations: [
      VfRegistration<PlaygroundBatchRunner>.lazy(
        PlaygroundBatchRunner.binding,
        (_) => const SyntheticBatchRunner(),
        bindingId: '$namespace.runner',
      ),
      VfRegistration<PlaygroundLab>.lazy(
        key,
        (context) => PlaygroundLab(
          context.find(const VfKey<VfDiagnostics>()),
          context.find(PlaygroundBatchRunner.binding),
        ),
        dispose: (lab) => lab.dispose(),
      ),
    ],
  );

  final VfDiagnostics _diagnostics;
  final PlaygroundBatchRunner _runner;
  final VfEventEmitter _emitter;
  final _selected = vfSignal(PlaygroundFixture.cleanBatch);
  final _result = vfSignal<String?>(null);

  ReadonlySignal<PlaygroundFixture> get selected => _selected;
  ReadonlySignal<String?> get result => _result;
  bool get hasTimeline => _diagnostics.isEnabled;

  void select(PlaygroundFixture fixture) => _selected.value = fixture;

  void run() {
    final fixture = _selected.value;
    final (:accepted, :rejected) = _runner.run(fixture);
    _result.value = batchSummary(accepted, rejected);
    _emitter.emit(
      category: 'fixture',
      event: event,
      level: rejected == 0 ? VfLogLevel.info : VfLogLevel.warning,
      data: () => {
        'code': fixture.name,
        'completedCount': accepted,
        'failedCount': rejected,
      },
    );
  }

  Future<List<VfDiagnosticEvent>> readTimeline() async {
    final page = await _diagnostics.readEvents(
      sessionId: _diagnostics.identity.sessionId,
      limit: eventLimit,
    );
    return page.events.reversed
        .where(
          (entry) => entry.moduleId == namespace && entry.operation == event,
        )
        .toList(growable: false);
  }

  void dispose() {
    _selected.dispose();
    _result.dispose();
  }
}

VfEventEmitter _fixtureEmitter(VfDiagnostics diagnostics) =>
    diagnostics is VfEventEmitterFactory
    ? (diagnostics as VfEventEmitterFactory).emitter(PlaygroundLab.namespace)
    : const VfEventEmitter.noop();
