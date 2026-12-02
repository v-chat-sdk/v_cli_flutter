import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vf_cli/src/project/generated_file_transaction.dart';

final _id = 'a' * 64;
final _qualifiedHost = Platform.isMacOS && Abi.current() == Abi.macosArm64;
final _otherId = 'b' * 64;
const _first = 'lib/first.dart';
const _second = 'lib/second.dart';
const _witness = 'config/providers.json';
const _witnessBefore = '{"providers":["stable"]}';
const _witnessAfter = '{"providers":["new"]}';
const _removedEnv = 'config/.env.preview';
const _envContents = 'VF_PUBLIC_LABEL=Preview\n';
const _created = 'generated/nested/new.dart';
const _original = 'approved original\r\n';
const _updated = 'generated résumé\n';
const _other = 'independent editor save\n';
const _writes = [
  PlannedFileWrite(
    relativePath: _first,
    content: _updated,
    allowOverwrite: true,
  ),
  PlannedFileWrite(relativePath: _second, content: 'generated second\n'),
];

String _hash(String value) => sha256.convert(utf8.encode(value)).toString();
Map<String, String?> get _expected => {_first: _hash(_original), _second: null};

File _file(Directory root, String path) => File('${root.path}/$path');

Future<void> _editorSave(Directory root, String path, String value) async {
  final source = _file(root, 'independent-writer.tmp')
    ..writeAsStringSync(value, flush: true);
  final result = await Process.run('/bin/mv', [
    '-f',
    source.path,
    _file(root, path).path,
  ]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
}

Future<(Process, Future<String>)> _pauseChild(
  Directory root,
  ReviewedTransactionPhase phase, {
  bool writesWitness = false,
  bool removesEnvironment = false,
}) async {
  final config = (await Isolate.packageConfig)!;
  final child = await Process.start(
    Platform.executable,
    [
      '--packages=${config.toFilePath()}',
      'test/reviewed_file_transaction_test.dart',
    ],
    environment: {
      'VF_REVIEWED_TEST_CHILD_ROOT': root.path,
      'VF_REVIEWED_TEST_CHILD_STOP': phase.name,
      'VF_REVIEWED_TEST_CHILD_WITNESS': writesWitness ? '1' : '0',
      'VF_REVIEWED_TEST_CHILD_REMOVAL': removesEnvironment ? '1' : '0',
    },
  );
  addTearDown(() async {
    child.kill(ProcessSignal.sigkill);
    await child.exitCode;
  });
  final errors = child.stderr.transform(utf8.decoder).join();
  final ready = await child.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first;
  expect(ready, 'reached ${phase.name}');
  return (child, errors);
}

Future<(Process, Future<String>)> _holdWritableDescriptor(
  File file,
  String value,
) async {
  final writer = await Process.start('/bin/sh', [
    '-c',
    r'''
exec 3<>"$1"
printf 'opened\n'
IFS= read -r go
printf '%s' "$2" >&3
''',
    'vf-held-descriptor-writer',
    file.path,
    value,
  ]);
  addTearDown(() async {
    writer.kill(ProcessSignal.sigkill);
    await writer.exitCode;
  });
  final errors = writer.stderr.transform(utf8.decoder).join();
  final ready = await writer.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .first;
  expect(ready, 'opened');
  return (writer, errors);
}

Future<void> _finishWriter((Process, Future<String>) held) async {
  final (writer, errors) = held;
  writer.stdin.writeln('continue');
  await writer.stdin.flush();
  await writer.stdin.close();
  expect(await writer.exitCode, 0, reason: await errors);
}

Iterable<File> _retainedVersions(Directory root) {
  final state = Directory('${root.path}/.vf');
  if (!state.existsSync()) return const [];
  return state
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .where((file) => file.path.split('/').last.startsWith('file-'));
}

Map<String, String> get _removalPreimages => {_removedEnv: _hash(_envContents)};

File _createEnvironment(Directory root) => _file(root, _removedEnv)
  ..createSync(recursive: true)
  ..writeAsStringSync(_envContents, flush: true);

Future<String> _inode(File file) async {
  final result = await Process.run('/usr/bin/stat', ['-f', '%i', file.path]);
  expect(result.exitCode, 0, reason: result.stderr.toString());
  return result.stdout.toString().trim();
}

TypeMatcher<TransactionException> _conflict(
  String path, {
  required bool rolledBack,
}) => isA<TransactionException>()
    .having((error) => error.rolledBack, 'rolledBack', rolledBack)
    .having(
      (error) => error.conflicts.map((item) => item.relativePath),
      'conflicting paths',
      contains(path),
    );

Future<void> main() async {
  final childRoot = Platform.environment['VF_REVIEWED_TEST_CHILD_ROOT'];
  if (childRoot != null) {
    final removesEnvironment =
        Platform.environment['VF_REVIEWED_TEST_CHILD_REMOVAL'] == '1';
    final root = childRoot;
    final stopAt = Platform.environment['VF_REVIEWED_TEST_CHILD_STOP']!;
    final transaction = GeneratedFileTransaction(
      rootDirectory: root,
      reviewedCheckpoint: (phase, path) async {
        if (phase.name != stopAt ||
            ((phase == ReviewedTransactionPhase.afterPublish ||
                    phase == ReviewedTransactionPhase.beforeNativePublish) &&
                path != (removesEnvironment ? _removedEnv : _first))) {
          return;
        }
        stdout.writeln('reached $stopAt');
        await stdout.flush();
        await stdin.first;
      },
    );
    if (Platform.environment['VF_REVIEWED_TEST_CHILD_WITNESS'] == '1') {
      await transaction.applyReviewed(
        const [
          PlannedFileWrite(
            relativePath: _witness,
            content: _witnessAfter,
            allowOverwrite: true,
          ),
        ],
        transactionId: _otherId,
        expectedSha256: {_witness: _hash(_witnessBefore)},
      );
    } else {
      await transaction.applyReviewed(
        _writes,
        transactionId: _id,
        expectedSha256: _expected,
        expectedRemovalSha256: removesEnvironment
            ? _removalPreimages
            : const {},
      );
    }
    return;
  }

  group('reviewed file publication', () {
    late Directory root;
    late GeneratedFileTransaction transaction;

    setUp(() {
      final temporary = Directory.systemTemp.createTempSync('vf reviewed ');
      root = Directory(temporary.resolveSymbolicLinksSync());
      _file(root, _first)
        ..createSync(recursive: true)
        ..writeAsStringSync(_original, flush: true);
      transaction = GeneratedFileTransaction(rootDirectory: root.path);
    });

    tearDown(() => root.deleteSync(recursive: true));

    test('rejects invalid IDs and stale, extra or missing preimages before staging', () async {
      for (final (id, expected) in [
        (_id.toUpperCase(), _expected),
        (_id, {_first: 'wrong', _second: null}),
        (_id, {_first: _hash(_other), _second: null}),
        (_id, {_first: _hash(_original)}),
        (_id, {..._expected, 'extra.dart': null}),
      ]) {
        await expectLater(
          transaction.applyReviewed(
            _writes,
            transactionId: id,
            expectedSha256: expected,
          ),
          throwsA(
            isA<TransactionException>().having(
              (error) => error.rolledBack,
              'rolledBack',
              false,
            ),
          ),
        );
        expect(_file(root, _first).readAsStringSync(), _original);
        expect(_file(root, _second).existsSync(), isFalse);
        expect(root.listSync().map((entity) => entity.path.split('/').last), [
          'lib',
        ]);
      }
    });

    test(
      'hosts without qualified publication reject without mutations',
      () async {
        await expectLater(
          transaction.applyReviewed(
            _writes,
            transactionId: _id,
            expectedSha256: _expected,
          ),
          throwsA(
            isA<TransactionException>().having(
              (error) => error.rolledBack,
              'rolledBack',
              false,
            ),
          ),
        );
        expect(_file(root, _first).readAsStringSync(), _original);
        expect(_file(root, _second).existsSync(), isFalse);
      },
      skip: _qualifiedHost,
    );

    test('keeps byte-exact v1 encoding for a write-only transaction', () async {
      final (child, errors) = await _pauseChild(
        root,
        ReviewedTransactionPhase.afterPreparation,
      );
      expect(child.kill(ProcessSignal.sigkill), isTrue);
      expect(await child.exitCode, -9, reason: await errors);
      final stage = Directory('${root.path}/.vf-transaction-$_id');
      Future<Map<String, int>> identity(FileSystemEntity entry) async {
        final result = await Process.run('/usr/bin/stat', [
          '-f',
          '%d %i',
          entry.path,
        ]);
        expect(result.exitCode, 0, reason: result.stderr.toString());
        final [device, inode] = result.stdout
            .toString()
            .trim()
            .split(' ')
            .map(int.parse)
            .toList();
        return {'device': device, 'inode': inode};
      }

      final expectedJournal = jsonEncode({
        'schemaVersion': 1,
        'id': _id,
        'root': await identity(root),
        'stage': await identity(stage),
        'files': [
          {
            'path': _first,
            'before': _hash(_original),
            'original': await identity(_file(root, _first)),
            'after': _hash(_updated),
            'candidate': await identity(_file(stage, 'file-0')),
          },
          {
            'path': _second,
            'before': null,
            'original': null,
            'after': _hash(_writes[1].content),
            'candidate': await identity(_file(stage, 'file-1')),
          },
        ],
        'existingParents': {
          'lib': await identity(Directory('${root.path}/lib')),
        },
        'createdParents': {},
      });
      expect(_file(stage, 'journal.json').readAsStringSync(), expectedJournal);
      final recovery = await transaction.recoverReviewed(transactionId: _id);
      expect(recovery.writtenPaths, isEmpty);
      expect(recovery.removedPaths, isEmpty);
    }, skip: !_qualifiedHost);

    group('reviewed removal on APFS', () {
      Future<TransactionResult> remove(
        GeneratedFileTransaction target, {
        bool mixed = false,
      }) => target.applyReviewed(
        mixed ? _writes : const [],
        transactionId: _id,
        expectedSha256: mixed ? _expected : const {},
        expectedRemovalSha256: _removalPreimages,
      );

      test(
        'commits mixed writes and removal with the original inode retained',
        () async {
          final env = _createEnvironment(root);
          final original = await _inode(env);
          final neighbor = _file(root, 'config/custom.txt')
            ..writeAsStringSync(_other);
          final result = await remove(transaction, mixed: true);
          expect(result.writtenPaths, [_first, _second]);
          expect(result.removedPaths, [_removedEnv]);
          expect(env.existsSync(), isFalse);
          expect(neighbor.readAsStringSync(), _other);
          final saved = _retainedVersions(root)
              .singleWhere((file) => file.readAsStringSync() == _envContents);
          expect(await _inode(saved), original);
          expect(await transaction.pendingReviewedTransactions(), isEmpty);
        },
      );

      test('rejects unreviewed, aliased, overlapping and nonregular removals before staging', () async {
        final env = _createEnvironment(root);
        Link('${root.path}/config/link').createSync(env.path);
        final source = _file(root, 'config/hard-source')
          ..writeAsStringSync(_other);
        final hardLink = await Process.run('/bin/ln', [
          source.path,
          '${root.path}/config/hard-link',
        ]);
        expect(hardLink.exitCode, 0, reason: hardLink.stderr.toString());
        for (final (path, hash, overlapWitness) in [
          (_removedEnv, 'bad', false),
          (_removedEnv, _hash(_other), false),
          ('config/missing', _hash(_envContents), false),
          ('CONFIG/.env.preview', _hash(_envContents), false),
          ('config/link', _hash(_envContents), false),
          ('config/hard-link', _hash(_other), false),
          ('config', _hash(_envContents), false),
          (_first, _hash(_original), false),
          ('lib', _hash(_envContents), false),
          (_removedEnv, _hash(_envContents), true),
        ]) {
          await expectLater(
            transaction.applyReviewed(
              _writes,
              transactionId: _id,
              expectedSha256: _expected,
              expectedRemovalSha256: {path: hash},
              expectedWitnessSha256: overlapWitness ? {path: hash} : const {},
            ),
            throwsA(_conflict(path, rolledBack: false)),
          );
          expect(env.readAsStringSync(), _envContents);
          expect(_file(root, _first).readAsStringSync(), _original);
          expect(_file(root, _second).existsSync(), isFalse);
          expect(await transaction.pendingReviewedTransactions(), isEmpty);
        }
      });

      test(
        'retains a same-byte replacement captured at the native boundary',
        () async {
          final env = _createEnvironment(root);
          var competingInode = '';
          final racing = GeneratedFileTransaction(
            rootDirectory: root.path,
            reviewedCheckpoint: (phase, path) async {
              if (phase == ReviewedTransactionPhase.beforeNativePublish &&
                  path == _removedEnv) {
                await _editorSave(root, _removedEnv, _envContents);
                competingInode = await _inode(env);
              }
            },
          );
          await expectLater(
            remove(racing),
            throwsA(_conflict(_removedEnv, rolledBack: false)),
          );
          final slot = _file(root, '.vf-transaction-$_id/file-0');
          expect(slot.readAsStringSync(), _envContents);
          expect(await _inode(slot), competingInode);
          await expectLater(
            transaction.recoverReviewed(transactionId: _id),
            throwsA(_conflict(_removedEnv, rolledBack: false)),
          );
          expect(await _inode(slot), competingInode);
        },
      );

      test(
        'exclusive restore preserves a recreation at the rollback boundary',
        () async {
          final env = _createEnvironment(root);
          final original = await _inode(env);
          final racing = GeneratedFileTransaction(
            rootDirectory: root.path,
            reviewedCheckpoint: (phase, path) async {
              if (path != _removedEnv) return;
              if (phase == ReviewedTransactionPhase.afterPublish) {
                throw StateError('after capture');
              }
              if (phase == ReviewedTransactionPhase.beforeRollback) {
                expect(env.existsSync(), isFalse);
                await _editorSave(root, _removedEnv, _other);
              }
            },
          );
          await expectLater(
            remove(racing, mixed: true),
            throwsA(_conflict(_removedEnv, rolledBack: false)),
          );
          expect(env.readAsStringSync(), _other);
          expect(_file(root, _first).readAsStringSync(), _original);
          expect(_file(root, _second).existsSync(), isFalse);
          final slot = _file(root, '.vf-transaction-$_id/file-2');
          expect(slot.readAsStringSync(), _envContents);
          expect(await _inode(slot), original);
          expect(await transaction.pendingReviewedTransactions(), [_id]);
        },
      );

      test('retains writes through an old descriptor after commit', () async {
        final env = _createEnvironment(root);
        final original = await _inode(env);
        const lateSave =
            'VF_PUBLIC_LABEL=A late save through the old descriptor\n';
        final held = await _holdWritableDescriptor(env, lateSave);
        final result = await remove(transaction);
        expect(result.writtenPaths, isEmpty);
        expect(result.removedPaths, [_removedEnv]);
        await _finishWriter(held);
        expect(env.existsSync(), isFalse);
        final saved = _retainedVersions(root).single;
        expect(saved.readAsStringSync(), lateSave);
        expect(await _inode(saved), original);
      });

      test('never redirects a removal to a replacement parent', () async {
        final env = _createEnvironment(root);
        final original = await _inode(env);
        final moved = Directory('${root.path}-config');
        addTearDown(() {
          if (moved.existsSync()) moved.deleteSync(recursive: true);
        });
        Future<void> move(String from, String to) async {
          final result = await Process.run('/bin/mv', [from, to]);
          expect(result.exitCode, 0, reason: result.stderr.toString());
        }

        final racing = GeneratedFileTransaction(
          rootDirectory: root.path,
          reviewedCheckpoint: (phase, path) async {
            if (phase == ReviewedTransactionPhase.beforeNativePublish &&
                path == _removedEnv) {
              await move(env.parent.path, moved.path);
              env
                ..createSync(recursive: true)
                ..writeAsStringSync(_other);
            }
          },
        );
        await expectLater(
          remove(racing),
          throwsA(_conflict(_removedEnv, rolledBack: false)),
        );
        expect(env.readAsStringSync(), _other);
        final slot = _file(root, '.vf-transaction-$_id/file-0');
        expect(slot.readAsStringSync(), _envContents);
        expect(await _inode(slot), original);
        await move(env.parent.path, '${root.path}/developer-config');
        await move(moved.path, env.parent.path);
        final result = await transaction.recoverReviewed(transactionId: _id);
        expect(result.removedPaths, isEmpty);
        expect(await _inode(env), original);
        expect(env.readAsStringSync(), _envContents);
        expect(
          _file(root, 'developer-config/.env.preview').readAsStringSync(),
          _other,
        );
      });

      test(
        'requires an explicit null postimage to recover a v2 removal',
        () async {
          final env = _createEnvironment(root);
          final (child, errors) = await _pauseChild(
            root,
            ReviewedTransactionPhase.afterPreparation,
            removesEnvironment: true,
          );
          expect(child.kill(ProcessSignal.sigkill), isTrue);
          expect(await child.exitCode, -9, reason: await errors);
          final journal = _file(root, '.vf-transaction-$_id/journal.json');
          final original = journal.readAsStringSync();
          journal.writeAsStringSync(
            original.replaceFirst('"after":null', '"unknown":null'),
            flush: true,
          );
          await expectLater(
            transaction.recoverReviewed(transactionId: _id),
            throwsA(_conflict('.vf-transaction-$_id', rolledBack: false)),
          );
          expect(env.readAsStringSync(), _envContents);
          expect(_file(root, _first).readAsStringSync(), _original);
          expect(_file(root, _second).existsSync(), isFalse);
          expect(await transaction.pendingReviewedTransactions(), [_id]);
        },
      );

      for (final phase in [
        ReviewedTransactionPhase.afterPreparation,
        ReviewedTransactionPhase.beforeNativePublish,
        ReviewedTransactionPhase.afterPublish,
        ReviewedTransactionPhase.afterCommit,
        ReviewedTransactionPhase.afterJournalCleanup,
      ]) {
        test(
          'recovers an independent removal process killed at ${phase.name}',
          () async {
            final env = _createEnvironment(root);
            final original = await _inode(env);
            final (child, errors) = await _pauseChild(
              root,
              phase,
              removesEnvironment: true,
            );
            expect(child.kill(ProcessSignal.sigkill), isTrue);
            expect(await child.exitCode, -9, reason: await errors);
            expect(await transaction.pendingReviewedTransactions(), [_id]);

            final journalRemoved =
                phase == ReviewedTransactionPhase.afterJournalCleanup;
            final committed =
                phase == ReviewedTransactionPhase.afterCommit || journalRemoved;
            final captured =
                committed || phase == ReviewedTransactionPhase.afterPublish;
            final stage = '.vf-transaction-$_id';
            final journal = _file(root, '$stage/journal.json');
            expect(journal.existsSync(), !journalRemoved);
            final encoded = journalRemoved
                ? _file(
                    root,
                    '$stage/committed',
                  ).readAsStringSync().split('\n').skip(1).join('\n')
                : journal.readAsStringSync();
            final decoded = jsonDecode(encoded) as Map<String, Object?>;
            expect(decoded['schemaVersion'], 2);
            expect(
              (decoded['files'] as List).last,
              containsPair('after', null),
            );
            expect(env.existsSync(), !captured);
            if (captured) {
              final slot = _file(root, '$stage/file-2');
              expect(slot.readAsStringSync(), _envContents);
              expect(await _inode(slot), original);
            }
            if (committed) await _editorSave(root, _removedEnv, _other);
            final result = await transaction.recoverReviewed(
              transactionId: _id,
            );
            expect(result.removedPaths, committed ? [_removedEnv] : isEmpty);
            expect(
              result.writtenPaths,
              committed ? [_first, _second] : isEmpty,
            );
            expect(env.readAsStringSync(), committed ? _other : _envContents);
            if (!committed) expect(await _inode(env), original);
            expect(_file(root, _second).existsSync(), committed);
            expect(
              _file(root, _first).readAsStringSync(),
              committed ? _updated : _original,
            );
            expect(await transaction.pendingReviewedTransactions(), isEmpty);
          },
        );
      }
    }, skip: !_qualifiedHost);

    group('qualified macOS host', () {
      test(
        'applies ordered writes, exact UTF-8 and exclusive nested installs',
        () async {
          final result = await transaction.applyReviewed(
            [
              ..._writes,
              const PlannedFileWrite(relativePath: _created, content: 'new\n'),
            ],
            transactionId: _id,
            expectedSha256: {..._expected, _created: null},
          );
          expect(result.writtenPaths, [_first, _second, _created]);
          expect(result.dryRun, isFalse);
          expect(_file(root, _first).readAsBytesSync(), utf8.encode(_updated));
          expect(_file(root, _created).readAsStringSync(), 'new\n');
          expect(await transaction.pendingReviewedTransactions(), isEmpty);
        },
      );

      test('validates all paths before touching an earlier file', () async {
        final outside = Directory.systemTemp.createTempSync('vf outside ');
        addTearDown(() => outside.deleteSync(recursive: true));
        Link('${root.path}/escape').createSync(outside.path);
        for (final path in [
          '../bad',
          'escape/target.dart',
          'LIB/FIRST.dart',
          _first,
          'lib',
          'lib/first.dart/child',
        ]) {
          await expectLater(
            transaction.applyReviewed(
              [
                _writes.first,
                PlannedFileWrite(relativePath: path, content: 'bad'),
              ],
              transactionId: _id,
              expectedSha256: {
                _first: _hash(_original),
                if (path != _first) path: null,
              },
            ),
            throwsA(_conflict(path, rolledBack: false)),
          );
          expect(_file(root, _first).readAsStringSync(), _original);
          expect(outside.listSync(), isEmpty);
          expect(await transaction.pendingReviewedTransactions(), isEmpty);
        }
      });

      test(
        'independent replacement at publish preserves displaced bytes',
        () async {
          transaction = GeneratedFileTransaction(
            rootDirectory: root.path,
            reviewedCheckpoint: (phase, path) async {
              if (phase == ReviewedTransactionPhase.beforePublish &&
                  path == _first) {
                await _editorSave(root, _first, _other);
              }
            },
          );
          await expectLater(
            transaction.applyReviewed(
              _writes,
              transactionId: _id,
              expectedSha256: _expected,
            ),
            throwsA(_conflict(_first, rolledBack: true)),
          );
          expect(_file(root, _first).readAsStringSync(), _other);
          expect(_file(root, _second).existsSync(), isFalse);
          expect(await transaction.pendingReviewedTransactions(), isEmpty);
        },
      );

      test(
        'exclusive publication leaves a competing new file in place',
        () async {
          transaction = GeneratedFileTransaction(
            rootDirectory: root.path,
            reviewedCheckpoint: (phase, path) async {
              if (phase == ReviewedTransactionPhase.beforePublish &&
                  path == _second) {
                await _editorSave(root, _second, _other);
              }
            },
          );
          await expectLater(
            transaction.applyReviewed(
              _writes,
              transactionId: _id,
              expectedSha256: _expected,
            ),
            throwsA(_conflict(_second, rolledBack: true)),
          );
          expect(_file(root, _first).readAsStringSync(), _original);
          expect(_file(root, _second).readAsStringSync(), _other);
          expect(await transaction.pendingReviewedTransactions(), isEmpty);
        },
      );

      test(
        'rollback retains a competing replacement and reports its exact path',
        () async {
          transaction = GeneratedFileTransaction(
            rootDirectory: root.path,
            reviewedCheckpoint: (phase, path) async {
              if (phase == ReviewedTransactionPhase.beforePublish &&
                  path == _second) {
                throw StateError('stop after first publish');
              }
              if (phase == ReviewedTransactionPhase.beforeRollback &&
                  path == _first) {
                await _editorSave(root, _first, _other);
              }
            },
          );
          await expectLater(
            transaction.applyReviewed(
              _writes,
              transactionId: _id,
              expectedSha256: _expected,
            ),
            throwsA(_conflict(_first, rolledBack: false)),
          );
          expect(await transaction.pendingReviewedTransactions(), [_id]);
          expect(_file(root, _second).existsSync(), isFalse);
          final preserved = root
              .listSync(recursive: true)
              .whereType<File>()
              .map((file) => file.readAsStringSync());
          expect(preserved, contains(_original));
          expect(preserved, contains(_other));
          await expectLater(
            transaction.recoverReviewed(transactionId: _id),
            throwsA(_conflict(_first, rolledBack: false)),
          );
        },
      );

      test(
        'same-byte replacement at publish preserves the editor inode',
        () async {
          Future<String> inode() async {
            final result = await Process.run('/usr/bin/stat', [
              '-f',
              '%i',
              _file(root, _first).path,
            ]);
            expect(result.exitCode, 0, reason: result.stderr.toString());
            return result.stdout.toString().trim();
          }

          var editorInode = '';
          transaction = GeneratedFileTransaction(
            rootDirectory: root.path,
            reviewedCheckpoint: (phase, path) async {
              if (phase == ReviewedTransactionPhase.beforePublish &&
                  path == _first) {
                await _editorSave(root, _first, _original);
                editorInode = await inode();
              }
            },
          );
          await expectLater(
            transaction.applyReviewed(
              _writes,
              transactionId: _id,
              expectedSha256: _expected,
            ),
            throwsA(_conflict(_first, rolledBack: true)),
          );
          expect(editorInode, isNotEmpty);
          expect(await inode(), editorInode);
          expect(_file(root, _first).readAsStringSync(), _original);
          expect(await transaction.pendingReviewedTransactions(), isEmpty);
        },
      );

      test(
        'preserves existing ordinary permissions despite the staging umask',
        () async {
          final before = await Process.run('/bin/chmod', [
            '0664',
            _file(root, _first).path,
          ]);
          expect(before.exitCode, 0, reason: before.stderr.toString());
          await transaction.applyReviewed(
            _writes,
            transactionId: _id,
            expectedSha256: _expected,
          );
          expect(_file(root, _first).statSync().mode & 0x1ff, 436);
        },
      );

      test('rejects on-disk case aliases and ancestor links introduced after preflight', () async {
        const alias = 'lib/FIRST.dart';
        await expectLater(
          transaction.applyReviewed(
            [
              const PlannedFileWrite(
                relativePath: alias,
                content: _updated,
                allowOverwrite: true,
              ),
            ],
            transactionId: _id,
            expectedSha256: {alias: _hash(_original)},
          ),
          throwsA(_conflict(alias, rolledBack: false)),
        );
        final outside = Directory.systemTemp.createTempSync('vf outside ');
        addTearDown(() => outside.deleteSync(recursive: true));
        final neighbor = _file(outside, 'first.dart')
          ..writeAsStringSync(_other);
        transaction = GeneratedFileTransaction(
          rootDirectory: root.path,
          reviewedCheckpoint: (phase, path) async {
            if (phase == ReviewedTransactionPhase.beforePublish &&
                path == _first) {
              final moved = await Process.run('/bin/mv', [
                '${root.path}/lib',
                '${root.path}/editor-library',
              ]);
              expect(moved.exitCode, 0, reason: moved.stderr.toString());
              Link('${root.path}/lib').createSync(outside.path);
            }
          },
        );
        await expectLater(
          transaction.applyReviewed(
            _writes,
            transactionId: _id,
            expectedSha256: _expected,
          ),
          throwsA(_conflict(_first, rolledBack: true)),
        );
        expect(neighbor.readAsStringSync(), _other);
        expect(
          _file(root, 'editor-library/first.dart').readAsStringSync(),
          _original,
        );
        expect(await transaction.pendingReviewedTransactions(), isEmpty);
      });

      test(
        'preserves a leaf symlink substituted at exchange without following it',
        () async {
          final outside = Directory.systemTemp.createTempSync('vf outside ');
          addTearDown(() => outside.deleteSync(recursive: true));
          final unrelated = _file(outside, 'outside.dart')
            ..writeAsStringSync(_other);
          final target = _file(root, _first);
          transaction = GeneratedFileTransaction(
            rootDirectory: root.path,
            reviewedCheckpoint: (phase, path) async {
              if (phase == ReviewedTransactionPhase.beforePublish &&
                  path == _first) {
                final save = await Process.run('/bin/ln', [
                  '-sfn',
                  unrelated.path,
                  target.path,
                ]);
                expect(save.exitCode, 0, reason: save.stderr.toString());
              }
            },
          );
          await expectLater(
            transaction.applyReviewed(
              _writes,
              transactionId: _id,
              expectedSha256: _expected,
            ),
            throwsA(_conflict(_first, rolledBack: true)),
          );
          expect(Link(target.path).targetSync(), unrelated.path);
          expect(unrelated.readAsStringSync(), _other);
          expect(await transaction.pendingReviewedTransactions(), isEmpty);
        },
      );

      test(
        'exclusive rollback capture retains a save racing new-file removal',
        () async {
          transaction = GeneratedFileTransaction(
            rootDirectory: root.path,
            reviewedCheckpoint: (phase, path) async {
              if (phase == ReviewedTransactionPhase.afterPublish &&
                  path == _second) {
                throw StateError('stop after publishing both files');
              }
              if (phase == ReviewedTransactionPhase.beforeRollback &&
                  path == _second) {
                await _editorSave(root, _second, _other);
              }
            },
          );
          await expectLater(
            transaction.applyReviewed(
              _writes,
              transactionId: _id,
              expectedSha256: _expected,
            ),
            throwsA(_conflict(_second, rolledBack: false)),
          );
          expect(_file(root, _first).readAsStringSync(), _original);
          expect(
            _file(root, '.vf-transaction-$_id/file-1').readAsStringSync(),
            _other,
          );
          expect(await transaction.pendingReviewedTransactions(), [_id]);
        },
      );

      test(
        'rolls back owned nested directories and preserves neighbors',
        () async {
          final neighbor = _file(root, 'neighbor.dart')
            ..writeAsStringSync(_other);
          transaction = GeneratedFileTransaction(
            rootDirectory: root.path,
            reviewedCheckpoint: (phase, path) async {
              if (phase == ReviewedTransactionPhase.afterPublish &&
                  path == _created) {
                throw StateError('stop after the nested install');
              }
            },
          );
          await expectLater(
            transaction.applyReviewed(
              [
                ..._writes,
                const PlannedFileWrite(
                  relativePath: _created,
                  content: 'generated',
                ),
              ],
              transactionId: _id,
              expectedSha256: {..._expected, _created: null},
            ),
            throwsA(
              isA<TransactionException>().having(
                (error) => error.rolledBack,
                'rolledBack',
                true,
              ),
            ),
          );
          expect(Directory('${root.path}/generated').existsSync(), isFalse);
          expect(neighbor.readAsStringSync(), _other);
          expect(await transaction.pendingReviewedTransactions(), isEmpty);
        },
      );

      test(
        'explicit recovery rejects a journal edited to escape the project',
        () async {
          final (child, errors) = await _pauseChild(
            root,
            ReviewedTransactionPhase.afterPreparation,
          );
          expect(child.kill(ProcessSignal.sigkill), isTrue);
          expect(await child.exitCode, -9, reason: await errors);
          final journal = _file(root, '.vf-transaction-$_id/journal.json');
          journal.writeAsStringSync(
            journal.readAsStringSync().replaceFirst(_first, '../outside.dart'),
            flush: true,
          );
          await expectLater(
            transaction.recoverReviewed(transactionId: _id),
            throwsA(_conflict('../outside.dart', rolledBack: false)),
          );
          expect(_file(root, _first).readAsStringSync(), _original);
          expect(_file(root, _second).existsSync(), isFalse);
          expect(await transaction.pendingReviewedTransactions(), [_id]);
        },
      );

      test('a coordinated write invalidates the held provider witness under the project lock', () async {
        final provider = _file(root, _witness)
          ..createSync(recursive: true)
          ..writeAsStringSync(_witnessBefore, flush: true);
        final heldWitness = {_witness: _hash(provider.readAsStringSync())};
        final (writer, writerErrors) = await _pauseChild(
          root,
          ReviewedTransactionPhase.afterPreparation,
          writesWitness: true,
        );
        Future<TransactionResult> applyHeldPlan() => transaction.applyReviewed(
          _writes,
          transactionId: _id,
          expectedSha256: _expected,
          expectedWitnessSha256: heldWitness,
        );
        await expectLater(
          applyHeldPlan(),
          throwsA(
            isA<TransactionException>().having(
              (error) => error.message,
              'message',
              contains('lock'),
            ),
          ),
        );
        writer.stdin.writeln('continue');
        await writer.stdin.flush();
        await writer.stdin.close();
        expect(await writer.exitCode, 0, reason: await writerErrors);
        expect(provider.readAsStringSync(), _witnessAfter);
        await expectLater(
          applyHeldPlan(),
          throwsA(_conflict(_witness, rolledBack: false)),
        );
        expect(_file(root, _first).readAsStringSync(), _original);
        expect(_file(root, _second).existsSync(), isFalse);
        expect(await transaction.pendingReviewedTransactions(), isEmpty);
      });

      test('reviewed witnesses validate safe paths, absence and exact SHA-256 without staging', () async {
        const missing = 'config/optional.json';
        final provider = _file(root, _witness)
          ..createSync(recursive: true)
          ..writeAsStringSync(_witnessBefore, flush: true);
        for (final (path, hash) in [
          (_first, _hash(_original)),
          ('lib/FIRST.dart', _hash(_original)),
          ('lib//first.dart', _hash(_original)),
          ('../outside.dart', null),
          (_witness, 'wrong'),
          (_witness, null),
          (missing, _hash(_witnessBefore)),
        ]) {
          await expectLater(
            transaction.applyReviewed(
              _writes,
              transactionId: _id,
              expectedSha256: _expected,
              expectedWitnessSha256: {path: hash},
            ),
            throwsA(_conflict(path, rolledBack: false)),
          );
          expect(_file(root, _first).readAsStringSync(), _original);
          expect(_file(root, _second).existsSync(), isFalse);
          expect(await transaction.pendingReviewedTransactions(), isEmpty);
        }
        await transaction.applyReviewed(
          _writes,
          transactionId: _id,
          expectedSha256: _expected,
          expectedWitnessSha256: {
            _witness: _hash(_witnessBefore),
            missing: null,
          },
        );
        expect(provider.readAsStringSync(), _witnessBefore);
        expect(_file(root, missing).existsSync(), isFalse);
      });

      group('native icon witnesses', () {
        const iosIcon =
            'ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-20x20@2x.png';
        const androidIcon =
            'android/app/src/main/res/mipmap-b+en+US/ic_launcher.png';
        const iconBytes = [0x89, 0x50, 0x4e, 0x47];
        final iconHash = sha256.convert(iconBytes).toString();

        Future<void> expectNoWrites() async {
          expect(_file(root, _first).readAsStringSync(), _original);
          expect(_file(root, _second).existsSync(), isFalse);
          expect(Directory('${root.path}/.vf').existsSync(), isFalse);
          expect(await transaction.pendingReviewedTransactions(), isEmpty);
        }

        for (final path in [iosIcon, androidIcon]) {
          test('checks matching and stale SHA-256 for $path', () async {
            final icon = _file(root, path)
              ..createSync(recursive: true)
              ..writeAsBytesSync([...iconBytes, 0xff]);
            Future<TransactionResult> apply() => transaction.applyReviewed(
              _writes,
              transactionId: _id,
              expectedSha256: _expected,
              expectedWitnessSha256: {path: iconHash},
            );

            await expectLater(
              apply(),
              throwsA(
                _conflict(path, rolledBack: false).having(
                  (error) => error.conflicts.single.reason,
                  'reason',
                  'Read-only witness changed since review.',
                ),
              ),
            );
            await expectNoWrites();

            icon.writeAsBytesSync(iconBytes);
            expect((await apply()).writtenPaths, [_first, _second]);
            expect(icon.readAsBytesSync(), iconBytes);
            expect(await transaction.pendingReviewedTransactions(), isEmpty);
          });
        }

        test('refuses the same literal paths as writes and removals', () async {
          for (final path in [iosIcon, androidIcon]) {
            final icon = _file(root, path)
              ..createSync(recursive: true)
              ..writeAsBytesSync(iconBytes);
            final unsafePath = _conflict(path, rolledBack: false).having(
              (error) => error.conflicts.single.reason,
              'reason',
              'Expected an exact, safe relative path.',
            );
            await expectLater(
              transaction.applyReviewed(
                [
                  ..._writes,
                  PlannedFileWrite(
                    relativePath: path,
                    content: 'replacement',
                    allowOverwrite: true,
                  ),
                ],
                transactionId: _id,
                expectedSha256: {..._expected, path: iconHash},
              ),
              throwsA(unsafePath),
            );
            await expectLater(
              transaction.applyReviewed(
                _writes,
                transactionId: _id,
                expectedSha256: _expected,
                expectedRemovalSha256: {path: iconHash},
              ),
              throwsA(unsafePath),
            );
            expect(icon.readAsBytesSync(), iconBytes);
            await expectNoWrites();
          }
        });

        test('refuses case aliases, symlinks and hardlinks', () async {
          final icon = _file(root, iosIcon)
            ..createSync(recursive: true)
            ..writeAsBytesSync(iconBytes);
          final alias = iosIcon.replaceFirst('Icon-App', 'icon-app');
          final symlink = Link(icon.path.replaceFirst('Icon-App', 'linked'))
            ..createSync(icon.path);
          final source = _file(root, 'original-icon.png')
            ..writeAsBytesSync(iconBytes);
          final hardlink = _file(root, androidIcon);
          hardlink.parent.createSync(recursive: true);
          final linkResult = await Process.run('/bin/ln', [
            source.path,
            hardlink.path,
          ]);
          expect(linkResult.exitCode, 0, reason: linkResult.stderr.toString());

          for (final path in [
            alias,
            iosIcon.replaceFirst('Icon-App', 'linked'),
            androidIcon,
          ]) {
            await expectLater(
              transaction.applyReviewed(
                _writes,
                transactionId: _id,
                expectedSha256: _expected,
                expectedWitnessSha256: {path: iconHash},
              ),
              throwsA(_conflict(path, rolledBack: false)),
            );
            await expectNoWrites();
          }
          expect(symlink.targetSync(), icon.path);
          expect(icon.readAsBytesSync(), iconBytes);
          expect(source.readAsBytesSync(), iconBytes);
          expect(hardlink.readAsBytesSync(), iconBytes);
        });
      });

      test('a writer holding the displaced inode can save after commit settlement', () async {
        const lateSave =
            'editor save through the original file descriptor after settlement\n';
        final target = _file(root, _first);
        final held = await _holdWritableDescriptor(target, lateSave);
        final result = await transaction.applyReviewed(
          _writes,
          transactionId: _id,
          expectedSha256: _expected,
        );
        expect(result.writtenPaths, [_first, _second]);
        expect(await transaction.pendingReviewedTransactions(), isEmpty);
        await _finishWriter(held);
        expect(target.readAsStringSync(), _updated);
        expect(
          _retainedVersions(root).map((file) => file.readAsStringSync()),
          contains(lateSave),
        );
      });

      test('a writer holding a rolled-back candidate can save after settlement', () async {
        const lateSave =
            'editor save through the candidate file descriptor after rollback\n';
        (Process, Future<String>)? held;
        final target = _file(root, _first);
        transaction = GeneratedFileTransaction(
          rootDirectory: root.path,
          reviewedCheckpoint: (phase, path) async {
            if (phase == ReviewedTransactionPhase.afterPublish &&
                path == _first) {
              held = await _holdWritableDescriptor(target, lateSave);
              throw StateError('stop after opening the published candidate');
            }
          },
        );
        await expectLater(
          transaction.applyReviewed(
            _writes,
            transactionId: _id,
            expectedSha256: _expected,
          ),
          throwsA(
            isA<TransactionException>().having(
              (error) => error.rolledBack,
              'rolledBack',
              true,
            ),
          ),
        );
        expect(await transaction.pendingReviewedTransactions(), isEmpty);
        await _finishWriter(held!);
        expect(target.readAsStringSync(), _original);
        expect(
          _retainedVersions(root).map((file) => file.readAsStringSync()),
          contains(lateSave),
        );
      });

      test('a parent reparented outside the root cannot redirect publication to its replacement', () async {
        final movedParent = Directory('${root.path}-moved-lib');
        addTearDown(() {
          if (movedParent.existsSync()) movedParent.deleteSync(recursive: true);
        });
        Future<void> move(String from, String to) async {
          final result = await Process.run('/bin/mv', [from, to]);
          expect(result.exitCode, 0, reason: result.stderr.toString());
        }

        transaction = GeneratedFileTransaction(
          rootDirectory: root.path,
          reviewedCheckpoint: (phase, path) async {
            if (phase == ReviewedTransactionPhase.beforeNativePublish &&
                path == _second) {
              await move('${root.path}/lib', movedParent.path);
              _file(root, _first)
                ..createSync(recursive: true)
                ..writeAsStringSync(_other);
            }
          },
        );
        await expectLater(
          transaction.applyReviewed(
            _writes,
            transactionId: _id,
            expectedSha256: _expected,
          ),
          throwsA(_conflict(_second, rolledBack: false)),
        );
        expect(_file(root, _first).readAsStringSync(), _other);
        expect(_file(root, _second).existsSync(), isFalse);
        // The kernel operated on the exact pinned original directory. Its
        // ancestry changed after the final check, so settlement stayed pending.
        expect(
          _file(movedParent, 'second.dart').readAsStringSync(),
          _writes[1].content,
        );
        expect(_file(movedParent, 'first.dart').readAsStringSync(), _updated);
        expect(
          _file(root, '.vf-transaction-$_id/file-0').readAsStringSync(),
          _original,
        );
        expect(await transaction.pendingReviewedTransactions(), [_id]);

        await move('${root.path}/lib', '${root.path}/developer-library');
        await move(movedParent.path, '${root.path}/lib');
        final recovered = await transaction.recoverReviewed(transactionId: _id);
        expect(recovered.writtenPaths, isEmpty);
        expect(_file(root, _first).readAsStringSync(), _original);
        expect(_file(root, _second).existsSync(), isFalse);
        expect(
          _file(root, 'developer-library/first.dart').readAsStringSync(),
          _other,
        );
        expect(await transaction.pendingReviewedTransactions(), isEmpty);
      });

      test('an externally renamed root leaves a recoverable record in that same project', () async {
        final originalRoot = Directory('${root.path}-moved');
        addTearDown(() {
          if (originalRoot.existsSync()) {
            originalRoot.deleteSync(recursive: true);
          }
        });
        transaction = GeneratedFileTransaction(
          rootDirectory: root.path,
          reviewedCheckpoint: (phase, path) async {
            if (phase == ReviewedTransactionPhase.beforeNativePublish &&
                path == _first) {
              final moved = await Process.run('/bin/mv', [
                root.path,
                originalRoot.path,
              ]);
              expect(moved.exitCode, 0, reason: moved.stderr.toString());
              _file(root, _first)
                ..createSync(recursive: true)
                ..writeAsStringSync(_other);
            }
          },
        );
        await expectLater(
          transaction.applyReviewed(
            _writes,
            transactionId: _id,
            expectedSha256: _expected,
          ),
          throwsA(_conflict(_first, rolledBack: false)),
        );
        expect(_file(root, _first).readAsStringSync(), _other);
        expect(_file(root, _second).existsSync(), isFalse);
        expect(_file(originalRoot, _first).readAsStringSync(), _updated);
        expect(
          _file(originalRoot, '.vf-transaction-$_id/file-0').readAsStringSync(),
          _original,
        );
        expect(await transaction.pendingReviewedTransactions(), isEmpty);
        final movedTransaction = GeneratedFileTransaction(
          rootDirectory: originalRoot.path,
        );
        expect(await movedTransaction.pendingReviewedTransactions(), [_id]);
        await movedTransaction.recoverReviewed(transactionId: _id);
        expect(await movedTransaction.pendingReviewedTransactions(), isEmpty);
        expect(_file(originalRoot, _first).readAsStringSync(), _original);
        expect(_file(root, _first).readAsStringSync(), _other);
      });

      for (final phase in [
        ReviewedTransactionPhase.afterPreparation,
        ReviewedTransactionPhase.afterPublish,
        ReviewedTransactionPhase.afterCommit,
        ReviewedTransactionPhase.afterJournalCleanup,
      ]) {
        test(
          'independent child killed at ${phase.name} is recoverable',
          () async {
            final (child, errors) = await _pauseChild(root, phase);
            await expectLater(
              transaction.applyReviewed(
                _writes,
                transactionId: _otherId,
                expectedSha256: _expected,
              ),
              throwsA(
                isA<TransactionException>().having(
                  (error) => error.message,
                  'message',
                  contains('lock'),
                ),
              ),
            );
            expect(child.kill(ProcessSignal.sigkill), isTrue);
            expect(await child.exitCode, -9, reason: await errors);
            expect(await transaction.pendingReviewedTransactions(), [_id]);
            final journalRemoved =
                phase == ReviewedTransactionPhase.afterJournalCleanup;
            final committed =
                phase == ReviewedTransactionPhase.afterCommit || journalRemoved;
            if (journalRemoved) {
              expect(
                _file(root, '.vf-transaction-$_id/journal.json').existsSync(),
                isFalse,
              );
              expect(
                _file(root, '.vf-transaction-$_id/committed').existsSync(),
                isTrue,
              );
            }
            expect(
              _file(root, _first).readAsStringSync(),
              phase == ReviewedTransactionPhase.afterPreparation
                  ? _original
                  : _updated,
            );
            expect(_file(root, _second).existsSync(), committed);
            await expectLater(
              transaction.applyReviewed(
                _writes,
                transactionId: _otherId,
                expectedSha256: _expected,
              ),
              throwsA(
                isA<TransactionException>().having(
                  (error) => error.message,
                  'message',
                  contains(_id),
                ),
              ),
            );
            final result = await transaction.recoverReviewed(
              transactionId: _id,
            );
            expect(
              result.writtenPaths,
              committed ? [_first, _second] : isEmpty,
            );
            expect(
              _file(root, _first).readAsStringSync(),
              committed ? _updated : _original,
            );
            expect(_file(root, _second).existsSync(), committed);
            expect(await transaction.pendingReviewedTransactions(), isEmpty);
          },
        );
      }
    }, skip: !_qualifiedHost);
  });
}
