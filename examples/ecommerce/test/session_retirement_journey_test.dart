import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:v_cli_flutter/v_cli_flutter.dart'
    show VfController, VfControllerLifecycle, VfDioHttpClient, VfHttpResponse;
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_storage/vf_storage.dart';

void main() {
  test(
    'a late HTTP response cannot cross account retirement and reopen',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'vf-commerce-retirement-',
      );
      addTearDown(() => directory.delete(recursive: true));

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final incoming = Completer<HttpRequest>();
      final requests = server.listen(incoming.complete);
      addTearDown(requests.cancel);
      final client = VfDioHttpClient();
      addTearDown(client.close);
      final endpoint = Uri(
        scheme: 'http',
        host: server.address.address,
        port: server.port,
        path: '/held',
      );

      final first = await _open(directory);
      final accountA = await first.authority.switchTo('demo-a');
      final queueA = _offlineQueue(accountA, first.journal);
      final retiredTicketA = await _enqueue(queueA, 'retired-a');

      final route = accountA.scope.openChild();
      final routeController = VfController(scope: route);
      await routeController.initialize();
      final updates = StreamController<void>.broadcast();
      addTearDown(updates.close);
      routeController.ownDisposer(updates.stream.listen((_) {}).cancel);

      VfHttpResponse? networkResponse;
      final applied = <Object?>[];
      final errors = <Object>[];
      final load = routeController.runGuarded<VfHttpResponse>(
        // Deliberately model a transport that does not observe cancellation.
        // The HTTP request must finish, and its retired caller must ignore it.
        task: (_) async =>
            networkResponse = await client.request('GET', endpoint),
        onValue: (response) => applied.add(response.data),
        onError: (error, _) => errors.add(error),
      );
      final request = await incoming.future.timeout(const Duration(seconds: 5));
      expect(request.uri.path, '/held');
      expect(updates.hasListener, isTrue);

      final accountB = await first.authority.switchTo('demo-b');
      final queueB = _offlineQueue(accountB, first.journal);
      final retiredTicketB = await _enqueue(queueB, 'retired-b');
      final accountAAgain = await first.authority.switchTo('demo-a');
      final currentQueue = _offlineQueue(accountAAgain, first.journal);

      expect(accountAAgain.id.sameNamespace(accountA.id), isFalse);
      expect((await currentQueue.status()).records, isEmpty);
      expect(routeController.lifecycle, VfControllerLifecycle.disposed);
      expect(updates.hasListener, isFalse);
      expect(
        first.runtime.root.snapshotTree().scopes.map((row) => row['scopeId']),
        unorderedEquals([first.runtime.root.id, accountAAgain.scope.id]),
      );

      request.response.write('retired-response');
      await request.response.close();
      expect(await load, isFalse);
      expect(networkResponse?.statusCode, 200);
      expect(applied, isEmpty);
      expect(errors, isEmpty);
      expect((await currentQueue.status()).records, isEmpty);

      final currentTicket = await _enqueue(currentQueue, 'current-a');
      await first.runtime.close();

      final reopened = await _open(directory);
      final restored = await reopened.authority.restore('demo-a');
      expect(restored, isNotNull);
      expect(restored!.id.sameNamespace(accountAAgain.id), isTrue);
      final recovery = _offlineQueue(restored, reopened.journal);
      final records = (await recovery.status()).records;
      expect(records.map((row) => row.ticket), [currentTicket]);
      expect(records.map((row) => row.ticket), isNot(contains(retiredTicketA)));
      expect(records.map((row) => row.ticket), isNot(contains(retiredTicketB)));
      expect(records.single.status, VfSyncStatus.pending);
      expect(records.single.command?.payload, {'sku': 'current-a'});
    },
  );
}

Future<
  ({
    VfRuntime runtime,
    VfSessionAuthority<String> authority,
    VfTransactionalJournal journal,
  })
>
_open(Directory directory) async {
  final runtime = await VfRuntime.start(snapshotLimit: 16);
  addTearDown(runtime.close);
  final store = openVfSqliteFencedStore(directory.path);
  final authority = VfSessionAuthority<String>(
    runtime: runtime,
    storeId: (appId: 'com.example.vf_commerce', environmentId: 'dev'),
    store: store,
    credentials: VfSessionCredentialStore(store: store),
    prepare: (_, _) {},
  );
  return (
    runtime: runtime,
    authority: authority,
    journal: VfTransactionalJournal(store: store),
  );
}

VfSyncCoordinator _offlineQueue(
  VfSessionGeneration session,
  VfTransactionalJournal journal,
) => session.scope.own(
  VfSyncCoordinator(
    owner: session.admission,
    journal: journal,
    handlers: const {},
    canDispatch: () => false,
  ),
  dispose: (queue) => queue.close(),
);

Future<VfSyncTicket> _enqueue(VfSyncCoordinator queue, String sku) async {
  final ticket = await queue.issue();
  final receipt = await queue.submit(
    ticket,
    VfSyncCommand(type: 'commerce.add', payload: {'sku': sku}),
  );
  expect(receipt.status, VfSyncSubmission.accepted);
  return ticket;
}
