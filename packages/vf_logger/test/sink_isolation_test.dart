import 'dart:async';
import 'dart:convert';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart'
    show VfDiagnosticFieldKind, VfDiagnosticFieldPolicy, VfFailure;
import 'package:vf_logger/vf_logger.dart';

import 'logger_test.dart' show CallbackSink;

void main() {
  const secret = 'fixtureSecret-e18';
  const endpoint = 'https://private.example.invalid/profile?token=$secret';
  const privatePayload = 'fixturePrivatePayload-e18';
  const auth = 'fixtureAuth-e18';
  const card = 'fixtureCard-e18';
  const controller = 'controller-fixture-e18';
  const compoundCredentials = {
    'REFRESHTOKEN': 'fixtureRefreshToken-e18',
    'ReFrEsHToKeN': 'fixtureMixedRefreshToken-e18',
    'ACCESSTOKEN': 'fixtureAccessToken-e18',
    'AcCeSsToKeN': 'fixtureMixedAccessToken-e18',
    'CLIENTSECRET': 'fixtureClientSecret-e18',
    'ClIeNtSeCrEt': 'fixtureMixedClientSecret-e18',
    'SESSIONTOKEN': 'fixtureSessionToken-e18',
    'SESSIONKEY': 'fixtureSessionKey-e18',
    'SESSIONAPIKEY': 'fixtureSessionApiKey-e18',
    'SessionAPIKEY': 'fixtureMixedSessionApiKey-e18',
    'APIACCESSKEY': 'fixtureApiAccessKey-e18',
    'APICLIENTSECRET': 'fixtureApiClientSecret-e18',
  };

  test('console and custom sinks receive the same safe projection', () async {
    final lines = <String>[];
    final records = <VfLogRecord>[];
    final logger = VfLogger(
      identity: const VfDiagnosticIdentity(
        appId: 'dev.example.fixture',
        environment: 'dev',
        instanceId: 'instance-1',
        sessionId: endpoint,
      ),
      sinks: [
        VfConsoleLogSink(writeLine: lines.add),
        CallbackSink(records.add),
      ],
      sanitizeFields: (fields) => fields,
      sanitizeText: (text) => text,
    );
    addTearDown(logger.dispose);
    await logger.log(
      VfLogLevel.warning,
      'app',
      'The current account is $privatePayload',
      traceId: endpoint,
      fields: {
        'count': 12,
        'reason': 'offline',
        'controllerId': controller,
        'password': secret,
        'apiKey': secret,
        'auth': auth,
        'creditCard': card,
        'credit_card': card,
        ...compoundCredentials,
        'message': privatePayload,
        'endpoint': endpoint,
        'unknown': privatePayload,
      },
    );

    final console = jsonDecode(lines.single) as Map<String, Object?>;
    final custom = records.single;
    expect(console['fields'], {
      'count': 12,
      'reason': 'offline',
      'controllerId': controller,
    });
    expect(custom.fields, console['fields']);
    expect(custom.message, console['message']);
    expect(custom.traceId, isNull);
    expect(custom.identity, isNull);
    expect(lines.single, isNot(contains(privatePayload)));
    expect(lines.single, isNot(contains(secret)));
    expect(lines.single, isNot(contains(endpoint)));
    expect(lines.single, isNot(contains(auth)));
    expect(lines.single, isNot(contains(card)));
    for (final credential in compoundCredentials.values) {
      expect(lines.single, isNot(contains(credential)));
    }
    expect(
      () => custom.fields['reason'] = privatePayload,
      throwsUnsupportedError,
    );

    await logger.info(
      'fallback',
      fields: {
        'count': 1 << 54,
        'reason': privatePayload,
        'endpoint': endpoint,
      },
    );
    expect(records.last.fields, isEmpty);
  });

  group('private keys cannot declare otherwise valid identifiers', () {
    final identifier = VfDiagnosticFieldPolicy.rule(
      VfDiagnosticFieldKind.identifier,
    );
    for (final key in [
      'auth',
      'creditCard',
      'credit_card',
      ...compoundCredentials.keys,
    ]) {
      test(key, () {
        expect(
          () => VfDiagnosticFieldPolicy({
            'controllerId': identifier,
            key: identifier,
          }),
          throwsArgumentError,
        );
      });
    }
    test('safe identifier control', () {
      expect(VfDiagnosticFieldPolicy({'controllerId': identifier}).fieldNames, {
        'controllerId',
      });
    });
  });

  test(
    'a reentrant sink yields to a healthy sink and the event queue',
    () async {
      const recordCount = 64;
      final reentrant = <int>[];
      final healthy = <int>[];
      final reentrantDone = Completer<void>();
      final healthyDone = Completer<void>();
      int? reentrantCountAtHealthyStart;
      late final VfLogger logger;
      logger = VfLogger(
        maxPendingPerSink: recordCount,
        sinks: [
          CallbackSink((record) {
            final count = record.fields['count']! as int;
            reentrant.add(count);
            if (count + 1 == recordCount) {
              reentrantDone.complete();
            } else {
              unawaited(logger.info('fallback', fields: {'count': count + 1}));
            }
          }),
          CallbackSink((record) {
            reentrantCountAtHealthyStart ??= reentrant.length;
            healthy.add(record.fields['count']! as int);
            if (healthy.length == recordCount) healthyDone.complete();
          }),
        ],
      );
      addTearDown(logger.dispose);
      final unrelated = Future(() => reentrant.length);
      await logger.info('fallback', fields: {'count': 0});
      final reentrantCountAtEvent = await unrelated;
      await Future.wait([reentrantDone.future, healthyDone.future]);

      expect(
        reentrantCountAtHealthyStart,
        inInclusiveRange(1, recordCount - 1),
      );
      expect(reentrantCountAtEvent, inInclusiveRange(1, recordCount - 1));
      final expected = List<int>.generate(recordCount, (index) => index);
      expect(reentrant, expected);
      expect(healthy, expected);
      expect(logger.droppedWrites, 0);
    },
  );

  test(
    'alternating reentrant sinks cannot keep the event queue waiting',
    () async {
      const recordCount = 12;
      final even = <int>[];
      final odd = <int>[];
      final evenDone = Completer<void>();
      final oddDone = Completer<void>();
      late final VfLogger logger;
      logger = VfLogger(
        sinks: [
          CallbackSink((record) {
            final count = record.fields['count']! as int;
            even.add(count);
            if (count + 1 == recordCount) evenDone.complete();
            if (count.isEven) {
              unawaited(logger.info('fallback', fields: {'count': count + 1}));
            }
          }),
          CallbackSink((record) async {
            final count = record.fields['count']! as int;
            odd.add(count);
            if (count + 1 == recordCount) {
              oddDone.complete();
            } else if (count.isOdd) {
              await Future<void>.value();
              unawaited(logger.info('fallback', fields: {'count': count + 1}));
            }
          }),
        ],
      );
      addTearDown(logger.dispose);
      final unrelated = Future(() => (even.length, odd.length));
      await logger.info('fallback', fields: {'count': 0});
      final (evenBeforeEvent, oddBeforeEvent) = await unrelated;
      await Future.wait([evenDone.future, oddDone.future]);

      expect([
        evenBeforeEvent,
        oddBeforeEvent,
      ], everyElement(inInclusiveRange(1, recordCount - 1)));
      final expected = List<int>.generate(recordCount, (index) => index);
      expect(even, expected);
      expect(odd, expected);
    },
  );

  test('a slow sink keeps a bounded ordered queue of its own', () async {
    final release = Completer<void>();
    final slow = <Object?>[];
    final healthy = <Object?>[];
    final logger = VfLogger(
      maxPendingPerSink: 1,
      sinks: [
        CallbackSink((record) {
          slow.add(record.fields['count']);
          return release.future;
        }),
        CallbackSink((record) => healthy.add(record.fields['count'])),
      ],
    );
    addTearDown(logger.dispose);
    var admitted = false;
    final first = logger
        .info('fallback', fields: {'count': 1})
        .then((_) => admitted = true);
    try {
      await Future<void>.delayed(Duration.zero);
      expect(admitted, isTrue);
      expect(healthy, [1]);
      expect(slow, [1]);

      await logger.info('fallback', fields: {'count': 2});
      await logger.info('fallback', fields: {'count': 3});
      await Future<void>.delayed(Duration.zero);
      expect(healthy, [1, 2, 3]);
      expect(slow, [1]);
      expect(logger.droppedWrites, 1);
    } finally {
      release.complete();
      await first;
    }

    await Future<void>.delayed(Duration.zero);
    expect(slow, [1, 2]);
  });

  test(
    'disposal releases waiting records and stops future admission',
    () async {
      final release = Completer<void>();
      final writes = <Object?>[];
      final logger = VfLogger(
        sinks: [
          CallbackSink((record) {
            writes.add(record.fields['count']);
            return release.future;
          }),
        ],
      );

      try {
        await logger.info('fallback', fields: {'count': 1});
        await logger.info('fallback', fields: {'count': 2});
        logger.dispose();
        await logger.info('fallback', fields: {'count': 3});
      } finally {
        release.complete();
      }

      await Future<void>.delayed(Duration.zero);
      expect(writes, [1]);
    },
  );

  test(
    'a throwing sink has no recursive reporter, including late failures',
    () async {
      final release = Completer<void>();
      final fallbackStarted = Completer<void>();
      final firstError = StateError('failed sink');
      final reported = <Object>[];
      final healthy = <String>[];
      late final VfLogger logger;
      logger = VfLogger(
        sinks: [
          CallbackSink((record) {
            if (record.message == 'fallback') {
              fallbackStarted.complete();
              return release.future;
            }
            throw firstError;
          }),
          CallbackSink((record) => healthy.add(record.message)),
        ],
        onError: (error, _) async {
          reported.add(error);
          await logger.error('fallback');
        },
      );
      addTearDown(logger.dispose);

      await logger.error('operation failed');
      await fallbackStarted.future;
      await Future<void>.delayed(Duration.zero);
      release.completeError(StateError('delayed reporter-triggered failure'));
      await Future<void>.delayed(Duration.zero);

      expect(healthy, ['operation failed', 'fallback']);
      expect(reported, [firstError]);
    },
  );

  test(
    'scope and failures project approved metadata after filtering',
    () async {
      final records = <VfLogRecord>[];
      var clockCalls = 0;
      final logger = VfLogger(
        minimum: VfLogLevel.warning,
        allowedCategories: {'catalog'},
        declaredLabels: {'catalog_loaded'},
        clock: () {
          clockCalls++;
          return DateTime.utc(2026);
        },
        sinks: [CallbackSink(records.add)],
      );
      addTearDown(logger.dispose);
      final scoped = logger.scoped(
        category: 'catalog',
        owner: 'scope-1',
        operation: 'op-1',
        traceId: 'trace-1',
      );

      await logger.warn('catalog_loaded', category: 'other');
      await scoped.debug('catalog_loaded');
      await scoped.warn(
        'catalog_loaded',
        fields: {'count': 12, 'ownerId': 'scope-spoofed'},
      );
      await scoped.failure(
        VfFailure(
          code: 'cleanup_failed',
          operation: 'close',
          message: privatePayload,
          context: {'reason': 'offline', 'message': privatePayload},
        ),
      );
      scoped.dispose();
      await scoped.error('fallback');

      expect(clockCalls, 2);
      expect(records.map((record) => record.message), [
        'catalog_loaded',
        'failure',
      ]);
      expect(records.map((record) => record.category), ['catalog', 'catalog']);
      expect(records.map((record) => record.traceId), ['trace-1', 'trace-1']);
      expect(records.first.fields, {
        'count': 12,
        'ownerId': 'scope-1',
        'operationId': 'op-1',
      });
      expect(records.last.fields, {
        'ownerId': 'scope-1',
        'operationId': 'op-1',
        'code': 'cleanup_failed',
        'reason': 'offline',
      });
    },
  );

  test('scoped text console formats only admitted data', () async {
    final lines = <String>[];
    final records = <VfLogRecord>[];
    final logger = VfLogger(
      consoleText: true,
      declaredLabels: {'catalog_loaded'},
      clock: () => DateTime.utc(2026),
      sinks: [
        VfConsoleLogSink(writeLine: lines.add),
        CallbackSink(records.add),
      ],
    );
    addTearDown(logger.dispose);
    await logger
        .scoped(category: 'catalog', owner: 'scope-1', traceId: 'trace-1')
        .info('catalog_loaded', fields: {'count': 12, 'body': privatePayload});

    expect(lines, [
      '2026-01-01T00:00:00.000Z info [catalog] catalog_loaded '
          '{"traceId":"trace-1","fields":{"ownerId":"scope-1","count":12}}',
    ]);
    expect(records.single.fields, {'ownerId': 'scope-1', 'count': 12});
  });

  test('declared fields and scope metadata share the payload budget', () async {
    final records = <VfLogRecord>[];
    final fieldPolicy = VfDiagnosticFieldPolicy({
      for (var index = 0; index < 40; index++)
        'label$index': VfDiagnosticFieldPolicy.rule(
          VfDiagnosticFieldKind.identifier,
        ),
    });
    final logger = VfLogger(
      fieldPolicy: fieldPolicy,
      sinks: [CallbackSink(records.add)],
    );
    addTearDown(logger.dispose);
    final owner = 'owner-${'a' * 120}';
    await logger
        .scoped(category: 'catalog', owner: owner, operation: 'op-1')
        .info(
          'fallback',
          fields: {
            for (var index = 0; index < 40; index++) 'label$index': 'x' * 128,
          },
        );

    final fields = records.single.fields;
    expect(fields['ownerId'], owner);
    expect(fields['operationId'], 'op-1');
    expect(fields['label0'], 'x' * 128);
    expect(fields.length, lessThanOrEqualTo(32));
    expect(utf8.encode(jsonEncode(fields)).length, lessThanOrEqualTo(4096));
  });
}
