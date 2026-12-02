import 'dart:async';

import 'package:test/test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';

Matcher _failure(String code) =>
    isA<VfFailure>().having((error) => error.code, 'code', code);

void main() {
  test(
    'one replacement must cover an entire provider activation unit',
    () async {
      const clock = VfCapability('test.clock');
      const log = VfCapability('test.log');
      final starts = <String>[];
      final starting = VfRuntime.start(
        modules: [
          VfModule(
            'original',
            capabilities: [clock, log],
            initialize: (_) => starts.add('original'),
          ),
          VfModule(
            'replacement',
            capabilities: [clock],
            replaces: {clock.id: 'original'},
            initialize: (_) => starts.add('replacement'),
          ),
        ],
      );
      await expectLater(
        starting.then((runtime) async {
          await runtime.close();
          return runtime;
        }),
        throwsA(_failure('provider_replacement_incomplete')),
      );
      expect(starts, isEmpty);
    },
  );
  group('typed composition', () {
    const capability = VfCapabilityKey<Object>('test.object');
    const selectedKey = VfKey<Object>(qualifier: 'provider');
    const appKey = VfKey<Object>();
    const hiddenKey = VfKey<Object>(qualifier: 'private');

    VfModule provider({
      String id = 'provider',
      Set<VfTarget> targets = const {VfTarget.web},
      Map<String, String> replaces = const {},
      VfProviderDescriptor? descriptor,
      void Function()? onCreate,
      void Function()? onStart,
    }) => VfModule(
      id,
      targets: targets,
      descriptor: descriptor,
      routeIds: const {'test.route'},
      replaces: replaces,
      providedCapabilities: {capability: selectedKey},
      registrations: [
        VfRegistration.lazy(selectedKey, (_) {
          onCreate?.call();
          return Object();
        }, bindingId: 'test.object.binding'),
        VfRegistration.lazy(hiddenKey, (_) => Object(), modulePrivate: true),
      ],
      initialize: (_) => onStart?.call(),
    );

    test(
      'discovery stays cold and require selects the exact qualified binding',
      () async {
        var creates = 0;
        final projected = provider().projectDescriptor();
        final selected = provider(
          descriptor: VfProviderDescriptor.fromJson(projected.toJson()),
          onCreate: () => creates++,
        );
        final appValue = Object();
        final runtime = await VfRuntime.start(
          modules: [selected],
          target: 'web',
          registrations: [VfRegistration.value(appKey, appValue)],
        );
        addTearDown(runtime.close);
        final observation = runtime.observeCapability(capability);
        expect(observation.providerId, 'provider');
        expect(observation.target, VfTarget.web);
        expect(observation.availability, VfCapabilityAvailability.available);
        expect(runtime.root.isRegistered(selectedKey), isTrue);
        expect(runtime.root.isRegistered(hiddenKey), isFalse);
        runtime.root.snapshot();
        expect(creates, 0);

        const wrongType = VfCapabilityKey<String>('test.object');
        expect(
          runtime.observeCapability(wrongType).availability,
          VfCapabilityAvailability.missing,
        );
        await expectLater(
          runtime.require(wrongType),
          throwsA(_failure('capability_missing')),
        );
        expect(creates, 0);
        final explicit = runtime.root.find(selectedKey);
        expect(await runtime.require(capability), same(explicit));
        expect(runtime.root.find(appKey), same(appValue));
        expect(creates, 1);
      },
    );

    test(
      'optional unavailable selections never install bindings or run callbacks',
      () async {
        var calls = 0;
        final selected = provider(
          targets: const {VfTarget.ios},
          onCreate: () => calls++,
          onStart: () => calls++,
        );
        final runtime = await VfRuntime.start(
          modules: [selected],
          target: 'web',
        );
        addTearDown(runtime.close);
        final observation = runtime.observeCapability(capability);
        expect(observation.availability, VfCapabilityAvailability.unsupported);
        expect(observation.providerId, 'provider');
        expect(runtime.root.isRegistered(selectedKey), isFalse);
        await expectLater(
          runtime.require(capability),
          throwsA(_failure('capability_unsupported')),
        );
        await expectLater(
          runtime.root.findAsync(selectedKey),
          throwsA(_failure('registration_missing')),
        );

        final disabled = await VfRuntime.start(
          modules: [selected],
          disabledModules: {'provider'},
          target: 'ios',
        );
        addTearDown(disabled.close);
        expect(
          disabled.observeCapability(capability).availability,
          VfCapabilityAvailability.disabled,
        );
        await expectLater(
          disabled.require(capability),
          throwsA(_failure('capability_missing')),
        );
        expect(calls, 0);
      },
    );

    test('an unsupported explicit replacement never falls back', () async {
      var callbacks = 0;
      final original = provider(onStart: () => callbacks++);
      final replacement = provider(
        id: 'replacement',
        targets: const {VfTarget.ios},
        replaces: const {'test.object': 'provider'},
        onStart: () => callbacks++,
      );
      final runtime = await VfRuntime.start(
        modules: [original, replacement],
        target: 'web',
      );
      addTearDown(runtime.close);
      expect(runtime.observeCapability(capability).providerId, 'replacement');
      await expectLater(
        runtime.require(capability),
        throwsA(_failure('capability_unsupported')),
      );
      expect(callbacks, 0);
    });

    test(
      'required capabilities govern readiness order and exact lookup',
      () async {
        final calls = <String>[];
        final runtime = await VfRuntime.start(
          target: 'web',
          modules: [
            VfModule(
              'before-provider-lexically',
              requiredCapabilities: {capability},
              initialize: (context) async {
                final service = await context.require(capability);
                expect(context.find(selectedKey), same(service));
                calls.add('consumer');
              },
            ),
            provider(onStart: () => calls.add('provider')),
          ],
        );
        addTearDown(runtime.close);
        expect(calls, ['provider', 'consumer']);
      },
    );

    test(
      'invalid plans fail before setup, acquisition, or readiness',
      () async {
        var effects = 0;
        final options =
            <(List<VfModule>, Set<VfCapabilityKey<Object>>, String)>[
              ([], {capability}, 'capability_missing'),
              (
                [
                  provider(targets: const {VfTarget.ios}),
                ],
                {capability},
                'capability_unsupported',
              ),
              (
                [provider(), provider(id: 'duplicate')],
                {},
                'capability_conflict',
              ),
              (
                [
                  provider(
                    descriptor: VfProviderDescriptor(
                      providerId: 'provider',
                      targets: const [VfTarget.web],
                      provides: const [
                        (id: 'test.object', bindingId: 'test.object.binding'),
                      ],
                      bindingIds: const ['test.object.binding'],
                    ),
                  ),
                ],
                {},
                'provider_descriptor_invalid',
              ),
              (
                [
                  VfModule(
                    'wrong-type',
                    providedCapabilities: {
                      VfCapabilityKey<String>('test.object'): selectedKey,
                    },
                    registrations: [
                      VfRegistration.lazy(selectedKey, (_) {
                        effects++;
                        return Object();
                      }, bindingId: 'test.wrong'),
                    ],
                  ),
                ],
                {},
                'provider_descriptor_invalid',
              ),
              (
                [
                  VfModule('left', dependencies: {'right'}),
                  VfModule('right', dependencies: {'left'}),
                ],
                {},
                'module_cycle',
              ),
            ];

        for (final (modules, requirements, code) in options) {
          await expectLater(
            VfRuntime.start(
              modules: [
                VfModule('first', initialize: (_) => effects++),
                ...modules,
              ],
              registrations: [
                VfRegistration.value(
                  appKey,
                  Object(),
                  ownership: VfOwnership.scope,
                  dispose: (_) => effects++,
                ),
              ],
              target: 'web',
              requiredCapabilities: requirements,
              register: (_) => effects++,
            ),
            throwsA(_failure(code)),
          );
          expect(effects, 0, reason: code);
        }
      },
    );

    test(
      'paired capabilities must select one activation owner before callbacks',
      () async {
        const companion = VfCapabilityKey<String>('test.companion');
        const companionKey = VfKey<String>(qualifier: 'mount');
        const pairs = [(trigger: capability, companion: companion)];
        var callbacks = 0;
        final mount = VfModule(
          'companion',
          providedCapabilities: {companion: companionKey},
          registrations: [
            VfRegistration<String>.lazy(
              companionKey,
              (_) => 'mount',
              bindingId: 'test.mount',
            ),
          ],
          initialize: (_) => callbacks++,
        );
        await expectLater(
          VfRuntime.start(
            target: 'web',
            modules: [
              provider(onStart: () => callbacks++),
              mount,
            ],
            sameOwnerCapabilities: pairs,
          ),
          throwsA(_failure('capability_conflict')),
        );
        await expectLater(
          VfRuntime.start(
            target: 'web',
            modules: [provider(onStart: () => callbacks++)],
            sameOwnerCapabilities: pairs,
          ),
          throwsA(_failure('capability_missing')),
        );
        expect(callbacks, 0);

        final skipped = await VfRuntime.start(
          target: 'web',
          modules: [
            provider(targets: const {VfTarget.ios}, onStart: () => callbacks++),
          ],
          sameOwnerCapabilities: pairs,
        );
        addTearDown(skipped.close);
        expect(callbacks, 0);

        final combined = await VfRuntime.start(
          target: 'web',
          modules: [
            VfModule(
              'combined',
              providedCapabilities: {
                capability: selectedKey,
                companion: companionKey,
              },
              registrations: [
                VfRegistration.lazy(
                  selectedKey,
                  (_) => Object(),
                  bindingId: 'test.object',
                ),
                VfRegistration<String>.lazy(
                  companionKey,
                  (_) => 'mount',
                  bindingId: 'test.mount',
                ),
              ],
              initialize: (_) => callbacks++,
            ),
          ],
          sameOwnerCapabilities: pairs,
        );
        addTearDown(combined.close);
        expect(await combined.require(companion), 'mount');
        expect(callbacks, 1);
      },
    );

    test(
      'a canonical callback cannot activate a hidden module dependency',
      () async {
        var creates = 0;
        final runtime = await VfRuntime.start(
          target: 'web',
          modules: [
            provider(onCreate: () => creates++),
            VfModule(
              'consumer',
              targets: const {VfTarget.web},
              registrations: [
                VfRegistration.lazy(
                  appKey,
                  (context) => context.find(selectedKey),
                ),
              ],
            ),
          ],
        );
        addTearDown(runtime.close);
        expect(
          () => runtime.root.find(appKey),
          throwsA(_failure('dependency_undeclared')),
        );
        expect(creates, 0);
        await expectLater(
          VfRuntime.start(
            target: 'web',
            modules: [
              provider(onCreate: () => creates++),
              VfModule(
                'raw-scope-consumer',
                targets: const {VfTarget.web},
                initialize: (context) => context.scope.findAsync(selectedKey),
              ),
            ],
          ),
          throwsA(_failure('dependency_undeclared')),
        );
        expect(creates, 0);
      },
    );
  });

  group('dependency owner lifetime', () {
    const serviceKey = VfKey<Object>(qualifier: 'root-service');
    const dependencyKey = VfKey<Object>(qualifier: 'dependency');

    Matcher invalidLifetime(VfScope consumer, VfScope dependency) =>
        isA<VfFailure>()
            .having((failure) => failure.code, 'code', 'invalid_lifetime')
            .having(
              (failure) => failure.context,
              'safe owner context',
              allOf(
                containsPair('scopeId', consumer.id),
                containsPair('dependencyScopeId', dependency.id),
                containsPair('dependencyBindingId', isNotEmpty),
              ),
            );

    test(
      'root sync creation cannot activate a captured child singleton',
      () async {
        var creates = 0;
        late VfScope child;
        final runtime = await VfRuntime.start(
          target: 'web',
          modules: [
            VfModule(
              'canonical',
              targets: {VfTarget.web},
              registrations: [
                VfRegistration.lazy(
                  serviceKey,
                  (_) => child.find(dependencyKey),
                ),
              ],
            ),
          ],
        );
        addTearDown(runtime.close);
        child = runtime.root.openChild(
          registrations: [
            VfRegistration.lazy(dependencyKey, (_) {
              creates++;
              return Object();
            }),
          ],
        );
        expect(
          () => runtime.root.find(serviceKey),
          throwsA(invalidLifetime(runtime.root, child)),
        );
        expect(creates, 0);
      },
    );

    test(
      'root async creation cannot activate a captured child singleton',
      () async {
        var creates = 0;
        late VfScope child;
        final runtime = await VfRuntime.start(
          target: 'web',
          modules: [
            VfModule(
              'canonical',
              targets: {VfTarget.web},
              registrations: [
                VfRegistration.lazyAsync(serviceKey, (_) async {
                  await Future<void>.value();
                  return child.findAsync(dependencyKey);
                }),
              ],
            ),
          ],
        );
        addTearDown(runtime.close);
        child = runtime.root.openChild(
          registrations: [
            VfRegistration.lazyAsync(dependencyKey, (_) async {
              creates++;
              return Object();
            }),
          ],
        );
        await expectLater(
          runtime.root.findAsync(serviceKey),
          throwsA(invalidLifetime(runtime.root, child)),
        );
        expect(creates, 0);
      },
    );

    test(
      'inherited factories use the requesting scope as their owner',
      () async {
        var creates = 0;
        late VfScope child;
        final runtime = await VfRuntime.start(
          target: 'web',
          registrations: [
            VfRegistration.factory(dependencyKey, (_) {
              creates++;
              return Object();
            }),
          ],
          modules: [
            VfModule(
              'canonical',
              targets: {VfTarget.web},
              registrations: [
                VfRegistration.lazyAsync(
                  serviceKey,
                  (_) => child.findAsync(dependencyKey),
                ),
              ],
            ),
          ],
        );
        addTearDown(runtime.close);
        child = runtime.root.openChild();
        expect(child.isRegistered(dependencyKey), isTrue);
        await expectLater(
          runtime.root.findAsync(serviceKey),
          throwsA(invalidLifetime(runtime.root, child)),
        );
        expect(creates, 0);
      },
    );

    test('child creation can depend on a longer-lived root binding', () async {
      var disposed = 0;
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.lazy(
            dependencyKey,
            (_) => Object(),
            dispose: (_) => disposed++,
          ),
        ],
      );
      addTearDown(runtime.close);
      final child = runtime.root.openChild(
        registrations: [
          VfRegistration.lazy(
            serviceKey,
            (context) => context.find(dependencyKey),
            prerequisites: {dependencyKey},
          ),
        ],
      );
      final dependency = runtime.root.find(dependencyKey);
      expect(child.find(serviceKey), same(dependency));
      expect(await child.findAsync(serviceKey), same(dependency));
      await child.close();
      expect(disposed, 0);
      expect(runtime.root.find(dependencyKey), same(dependency));
      await runtime.close();
      expect(disposed, 1);
    });
  });

  group('sync and async DI', () {
    const syncKey = VfKey<Object>(qualifier: 'sync');
    const asyncKey = VfKey<Object>(qualifier: 'async');
    const valueKey = VfKey<Object>();

    test(
      'setup seals and both entries share sync activation in either order',
      () async {
        late VfBindingBuilder setup;
        var creates = 0;
        final runtime = await VfRuntime.start(
          register: (bind) {
            setup = bind;
            bind.value<Object>(Object());
            bind.lazy<Object>((context) {
              creates++;
              return context.find(valueKey);
            }, key: syncKey);
            bind.lazy<Object>((_) {
              creates++;
              return Object();
            }, key: asyncKey);
          },
        );
        addTearDown(runtime.close);
        final root = runtime.root;
        expect(() => setup.value(1), throwsA(_failure('registration_closed')));
        expect(root.isRegistered(syncKey), isTrue);
        expect(root.isRegistered(asyncKey), isTrue);
        root.snapshot();
        expect(creates, 0);
        final sync = root.find(syncKey);
        expect(sync, same(root.find(valueKey)));
        expect(await root.findAsync(syncKey), same(sync));
        final pending = root.findAsync(asyncKey);
        expect(root.find(asyncKey), same(await pending));
        expect(creates, 2);
      },
    );

    test(
      'future-returning setup is rejected and its delayed error is handled',
      () async {
        final resume = Completer<void>();
        final observed = Completer<Object>();
        late VfBindingBuilder retained;
        var effects = 0;
        await expectLater(
          VfRuntime.start(
            modules: [VfModule('readiness', initialize: (_) => effects++)],
            register: (bind) async {
              retained = bind;
              bind.value<Object>(
                Object(),
                ownership: VfOwnership.scope,
                dispose: (_) => effects++,
              );
              await resume.future;
              try {
                bind.value(1);
              } catch (error) {
                observed.complete(error);
                rethrow;
              }
            },
          ),
          throwsA(_failure('registration_invalid')),
        );
        expect(
          () => retained.value(2),
          throwsA(_failure('registration_closed')),
        );
        resume.complete();
        expect(await observed.future, _failure('registration_closed'));
        expect(effects, 0);
      },
    );

    test(
      'nearest async override rejects sync access before and after activation',
      () async {
        var starts = 0;
        final result = Completer<Object>();
        final runtime = await VfRuntime.start(
          registrations: [VfRegistration.value(syncKey, Object())],
        );
        addTearDown(runtime.close);
        final child = runtime.root.openChild(
          registrations: [
            VfRegistration.lazyAsync(syncKey, (_) {
              starts++;
              return result.future;
            }, overrideInherited: true),
          ],
        );
        expect(
          () => child.find(syncKey),
          throwsA(_failure('async_resolution_required')),
        );
        expect(starts, 0);
        final a = child.findAsync(syncKey);
        final b = child.resolve(syncKey);
        expect(starts, 1);
        final service = Object();
        result.complete(service);
        expect(await a, same(service));
        expect(await b, same(service));
        expect(
          () => child.find(syncKey),
          throwsA(_failure('async_resolution_required')),
        );
        expect(runtime.root.find(syncKey), isNot(same(service)));
      },
    );

    test(
      'legacy FutureOr callbacks stay async even when they return inline',
      () async {
        var starts = 0;
        final runtime = await VfRuntime.start(
          registrations: [
            VfRegistration.singleton(syncKey, (_) {
              starts++;
              return Object();
            }),
            VfRegistration.factory(asyncKey, (_) {
              starts++;
              return Object();
            }),
          ],
        );
        addTearDown(runtime.close);
        expect(
          () => runtime.root.find(syncKey),
          throwsA(_failure('async_resolution_required')),
        );
        expect(
          () => runtime.root.find(asyncKey),
          throwsA(_failure('async_resolution_required')),
        );
        expect(starts, 0);
        await runtime.root.resolve(syncKey);
        expect(
          await runtime.root.resolve(asyncKey),
          isNot(same(await runtime.root.resolve(asyncKey))),
        );
        expect(starts, 3);
      },
    );

    test(
      'registration and key generic types must match before activation',
      () async {
        var effects = 0;
        await expectLater(
          VfRuntime.start(
            modules: [VfModule('readiness', initialize: (_) => effects++)],
            registrations: [
              VfRegistration<num>.lazy(const VfKey<int>(), (_) {
                effects++;
                return 1.5;
              }),
            ],
          ),
          throwsA(_failure('registration_invalid')),
        );
        expect(effects, 0);
      },
    );

    test(
      'erased transport preserves a Future used as the service value',
      () async {
        const wrapped = VfKey<Future<String>>();
        const asObject = VfKey<Object>(qualifier: 'async-future-object');
        final value = Completer<String>();
        final runtime = await VfRuntime.start(
          registrations: [
            VfRegistration.value(wrapped, value.future),
            VfRegistration.lazy(syncKey, (_) => value.future),
            VfRegistration<Future<String>>.lazyAsync(
              const VfKey<Future<String>>(qualifier: 'async'),
              (_) => Future<Future<String>>.value(value.future),
            ),
            VfRegistration.lazyAsync(
              asObject,
              (_) => Future<Object>.syncValue(value.future),
            ),
          ],
        );
        addTearDown(runtime.close);
        expect(runtime.root.find(wrapped), same(value.future));
        expect(await runtime.root.findAsync(wrapped), same(value.future));
        expect(await runtime.root.findAsync(syncKey), same(value.future));
        expect(
          await runtime.root.findAsync(
            const VfKey<Future<String>>(qualifier: 'async'),
          ),
          same(value.future),
        );
        expect(await runtime.root.findAsync(asObject), same(value.future));
        value.complete('completed');
      },
    );

    test('declared prerequisites fail before readiness and indirect async stays cold', () async {
      var effects = 0;
      final async = VfRegistration.lazyAsync(asyncKey, (_) async {
        effects++;
        return Object();
      });
      await expectLater(
        VfRuntime.start(
          modules: [VfModule('readiness', initialize: (_) => effects++)],
          register: (_) => effects++,
          registrations: [
            async,
            VfRegistration.lazy(
              syncKey,
              (_) => Object(),
              prerequisites: {asyncKey},
            ),
          ],
        ),
        throwsA(_failure('async_resolution_required')),
      );
      final runtime = await VfRuntime.start(
        registrations: [
          async,
          VfRegistration.lazy(syncKey, (context) => context.find(asyncKey)),
        ],
      );
      addTearDown(runtime.close);
      expect(
        () => runtime.root.find(syncKey),
        throwsA(_failure('async_resolution_required')),
      );
      await expectLater(
        runtime.root.findAsync(syncKey),
        throwsA(_failure('async_resolution_required')),
      );
      expect(effects, 0);

      final configured = await VfRuntime.start(
        registrations: [
          VfRegistration.lazy(
            syncKey,
            (context) => context.find(valueKey),
            prerequisites: {valueKey},
          ),
        ],
        register: (bind) => bind.value<Object>(Object()),
      );
      addTearDown(configured.close);
      expect(
        configured.root.find(syncKey),
        same(configured.root.find(valueKey)),
      );
    });

    test(
      'declared and dynamic sync cycles reject and leave no in-flight creation',
      () async {
        var callbacks = 0;
        await expectLater(
          VfRuntime.start(
            registrations: [
              VfRegistration.lazy(syncKey, (_) {
                callbacks++;
                return Object();
              }, prerequisites: {asyncKey}),
              VfRegistration.lazy(asyncKey, (_) {
                callbacks++;
                return Object();
              }, prerequisites: {syncKey}),
            ],
          ),
          throwsA(_failure('resolution_cycle')),
        );
        expect(callbacks, 0);
        final runtime = await VfRuntime.start(
          registrations: [
            VfRegistration.lazy(syncKey, (context) => context.find(asyncKey)),
            VfRegistration.lazy(asyncKey, (context) => context.find(syncKey)),
          ],
        );
        addTearDown(runtime.close);
        await expectLater(
          runtime.root.findAsync(syncKey),
          throwsA(_failure('resolution_cycle')),
        );
        expect(
          () => runtime.root.find(asyncKey),
          throwsA(_failure('resolution_cycle')),
        );
        expect(runtime.root.snapshot().pendingCreations, 0);
      },
    );

    test('failed sync acquisition rolls back inline, aggregates errors and retries', () async {
      final disposed = <String>[];
      var attempts = 0;
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.lazy(
            valueKey,
            (_) => Object(),
            dispose: (_) => disposed.add('dependency'),
          ),
          VfRegistration.lazy(syncKey, (context) {
            context.find(valueKey);
            if (++attempts == 1) {
              context.own(Object(), dispose: (_) => disposed.add('first'));
              context.own(
                Object(),
                dispose: (_) {
                  disposed.add('second');
                  throw StateError('private fixture text');
                },
              );
              throw StateError('private failure text');
            }
            return Object();
          }, dispose: (_) => disposed.add('result')),
        ],
      );
      addTearDown(runtime.close);
      expect(
        () => runtime.root.find(syncKey),
        throwsA(
          isA<VfFailure>()
              .having(
                (failure) => failure.code,
                'code',
                'initialization_failed',
              )
              .having(
                (failure) => failure.context['rollbackFailures'],
                'rollback failures',
                hasLength(1),
              ),
        ),
      );
      expect(disposed, ['second', 'first']);
      final value = await runtime.root.findAsync(syncKey);
      expect(runtime.root.find(syncKey), same(value));
      expect(attempts, 2);
      await runtime.close();
      expect(disposed, ['second', 'first', 'result', 'dependency']);
    });

    test('scopes and runtimes independently own sync lazies', () async {
      final disposed = <Object>[];
      VfRegistration<Object> binding() =>
          VfRegistration.lazy(valueKey, (_) => Object(), dispose: disposed.add);
      final a = await VfRuntime.start();
      final b = await VfRuntime.start(registrations: [binding()]);
      addTearDown(a.close);
      addTearDown(b.close);
      final left = a.root.openChild(registrations: [binding()]);
      final right = a.root.openChild(registrations: [binding()]);
      final leftValue = left.find(valueKey);
      final rightValue = await right.findAsync(valueKey);
      final other = b.root.find(valueKey);
      expect(leftValue, isNot(same(rightValue)));
      expect(other, isNot(same(rightValue)));
      await left.close();
      expect(disposed, [leftValue]);
      expect(right.find(valueKey), same(rightValue));
      await a.close();
      expect(disposed, [leftValue, rightValue]);
      expect(b.root.find(valueKey), same(other));
    });

    test('a pre-cancelled async lookup never starts a sync lazy', () async {
      var creates = 0;
      final runtime = await VfRuntime.start(
        registrations: [
          VfRegistration.lazy(syncKey, (_) {
            creates++;
            return Object();
          }),
        ],
      );
      addTearDown(runtime.close);
      final caller = VfCancellationSignal()..cancel();
      await expectLater(
        runtime.root.findAsync(syncKey, cancellation: caller),
        throwsA(_failure('cancelled')),
      );
      expect(creates, 0);
    });

    test(
      'diagnostics cannot deliver a sync result after closing its owner',
      () async {
        late VfRuntime runtime;
        Future<void>? closing;
        var disposals = 0;
        runtime = await VfRuntime.start(
          diagnostics: _OnResolve(() => closing = runtime.close()),
          registrations: [
            VfRegistration.lazy(
              syncKey,
              (_) => Object(),
              dispose: (_) => disposals++,
            ),
          ],
        );
        addTearDown(runtime.close);
        expect(
          () => runtime.root.find(syncKey),
          throwsA(_failure('cancelled')),
        );
        await closing!;
        expect(disposals, 1);
      },
    );

    test(
      'diagnostics cannot deliver a sync result after cancelling its caller',
      () async {
        final caller = VfCancellationSignal();
        final value = Object();
        final runtime = await VfRuntime.start(
          diagnostics: _OnResolve(caller.cancel),
          registrations: [VfRegistration.lazy(syncKey, (_) => value)],
        );
        addTearDown(runtime.close);
        await expectLater(
          runtime.root.findAsync(syncKey, cancellation: caller),
          throwsA(_failure('cancelled')),
        );
        expect(runtime.root.find(syncKey), same(value));
      },
    );
  });
}

final class _OnResolve implements VfDiagnosticWriter {
  _OnResolve(this.onResolve);
  final void Function() onResolve;

  @override
  void record({
    required String category,
    required String severity,
    required String operation,
    String? scopeId,
    String? moduleId,
    String? traceId,
    Map<String, Object?> data = const {},
  }) {
    if (operation == 'resolved') onResolve();
  }
}
