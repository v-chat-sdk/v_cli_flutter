import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vf_cli/src/project/managed_icon_resources.dart';

const _res = 'android/app/src/main/res';
const _catalog = 'ios/Runner/Assets.xcassets';
const _iconSet = '$_catalog/QA-Icon.appiconset';
const _contents = '$_iconSet/Contents.json';

void main() {
  late Directory root;
  late List<String> reads;

  setUp(() {
    root = Directory.systemTemp.createTempSync('vf-icon-witness-');
    reads = [];
  });
  tearDown(() => root.deleteSync(recursive: true));

  File file(String path) => File.fromUri(root.uri.resolveUri(Uri(path: path)));

  void write(String path, [String source = 'fixture']) {
    file(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(source);
  }

  void link(String path, String target) {
    Link(file(path).path).createSync(file(target).path, recursive: true);
  }

  void contents(List<Object?> images) {
    write(
      _contents,
      jsonEncode({
        'images': images,
        'info': {'version': 1},
      }),
    );
  }

  Set<String> inspect({
    Set<String> android = const {},
    Set<String> ios = const {},
    String? unavailable,
  }) => inspectManagedIconResources(
    projectRoot: root,
    androidIcons: android,
    iosIcons: ios,
    readReviewedBytes: (path) {
      reads.add(path);
      if (path == unavailable) return null;
      return file(path).readAsBytesSync();
    },
  );

  test('empty references do not inspect native paths', () {
    write('android');
    write('ios');
    expect(inspect(), isEmpty);
    expect(reads, isEmpty);
  });

  test('returns only exact reviewed files across the selected qualifiers', () {
    const expected = [
      '$_res/drawable-b+sr+Latn-v26/mark.9.png',
      '$_res/mipmap-anydpi-v26/icon.xml',
      '$_res/mipmap-hdpi/icon.png',
      '$_res/mipmap/icon.webp',
      _contents,
      '$_iconSet/Icon file.png',
      '$_iconSet/Icon@2x.png',
    ];
    for (final path in expected.reversed.where((path) => path != _contents)) {
      write(path);
    }
    contents([
      {'filename': 'Icon@2x.png'},
      {'idiom': 'iphone'},
      {'filename': 'Icon file.png'},
      {'filename': 'Icon@2x.png'},
    ]);
    write('$_res/mipmap/icon_backup.png');
    write('$_res/mipmap-hdpi/icon.txt');
    write('$_res/mipmap-not_a_qualifier/icon.png');
    write('$_res/mipmap-+++/icon.png');
    write('$_res/mipmap-hdpi/nested/icon.png');
    write('android/app/src/qa/res/mipmap/icon.png');
    write('$_catalog/Other.appiconset/Icon@2x.png');
    write('$_iconSet/unreferenced.png');

    final witnesses = inspect(
      android: {'@mipmap/icon', '@drawable/mark'},
      ios: {'QA-Icon'},
    );
    expect(witnesses.toList(), expected);
    expect(reads, unorderedEquals(expected));
  });

  test('Android and iOS inventories are conditional independently', () {
    const androidPath = '$_res/mipmap/icon.png';
    write(androidPath);
    write('ios');
    expect(inspect(android: {'@mipmap/icon'}), {androidPath});

    file('ios').deleteSync();
    Directory.fromUri(root.uri.resolve('android')).deleteSync(recursive: true);
    write('android');
    contents([
      {'filename': 'icon.png'},
    ]);
    write('$_iconSet/icon.png');
    expect(inspect(ios: {'QA-Icon'}), {_contents, '$_iconSet/icon.png'});
  });

  test('invalid references fail before callback reads', () {
    for (final icon in [
      '@mipmap/Icon',
      '@string/icon',
      '@drawable/a/b',
      '@drawable/a.png',
      '@drawable/a\n',
      '@drawable/NaN',
    ]) {
      expect(
        () => inspect(android: {icon}),
        throwsFormatException,
        reason: icon,
      );
    }
    for (final icon in [
      '../QA-Icon',
      'QA-Icon.appiconset',
      'Icon\n',
      '_Icon',
    ]) {
      expect(() => inspect(ios: {icon}), throwsFormatException, reason: icon);
    }
    expect(reads, isEmpty);
  });

  test(
    'requires the named Android resource under main and the selected type',
    () {
      write('android/app/src/qa/res/mipmap/icon.png');
      write('$_res/drawable/icon.png');
      write('$_res/mipmap/another_icon.png');
      expect(() => inspect(android: {'@mipmap/icon'}), throwsFormatException);
      expect(reads, isEmpty);
    },
  );

  test('rejects Android duplicate representations in the same qualifier', () {
    write('$_res/mipmap-hdpi/icon.xml');
    write('$_res/mipmap-hdpi/icon.png');
    expect(() => inspect(android: {'@mipmap/icon'}), throwsFormatException);
    expect(reads, isEmpty);
  });

  test('rejects links at an ancestor, qualifier, or Android witness', () {
    write('other/app/src/main/res/mipmap/icon.png');
    link('android', 'other');
    expect(() => inspect(android: {'@mipmap/icon'}), throwsFormatException);
    Link(file('android').path).deleteSync();

    write('$_res/mipmap/icon.png');
    link('$_res/mipmap-hdpi', 'other/app/src/main/res/mipmap');
    expect(() => inspect(android: {'@mipmap/icon'}), throwsFormatException);
    Link(file('$_res/mipmap-hdpi').path).deleteSync();

    file('$_res/mipmap/icon.png').deleteSync();
    link('$_res/mipmap/icon.png', 'other/app/src/main/res/mipmap/icon.png');
    expect(() => inspect(android: {'@mipmap/icon'}), throwsFormatException);
    expect(reads, isEmpty);
  });

  test('rejects a linked project root with a trailing path separator', () {
    write('project/$_res/mipmap/icon.png');
    link('linked', 'project');
    final alias = Directory('${file('linked').path}${Platform.pathSeparator}');
    expect(
      () => inspectManagedIconResources(
        projectRoot: alias,
        androidIcons: {'@mipmap/icon'},
        iosIcons: {},
        readReviewedBytes: (path) {
          reads.add(path);
          return [0];
        },
      ),
      throwsFormatException,
    );
    expect(reads, isEmpty);
  });

  test('rejects an Android file in place of a qualifier directory', () {
    write('$_res/mipmap');
    expect(() => inspect(android: {'@mipmap/icon'}), throwsFormatException);
    expect(reads, isEmpty);
  });

  test('rejects Android filenames with a case mismatch', () {
    write('$_res/mipmap/icon.PNG');
    expect(() => inspect(android: {'@mipmap/icon'}), throwsFormatException);
    expect(reads, isEmpty);
  });

  test('requires an exact app icon set and manifest spelling', () {
    write('$_catalog/QA-Icon.imageset/Contents.json');
    expect(() => inspect(ios: {'QA-Icon'}), throwsFormatException);
    write('$_iconSet/contents.json');
    expect(() => inspect(ios: {'QA-Icon'}), throwsFormatException);
    expect(() => inspect(ios: {'qa-icon'}), throwsFormatException);
    expect(reads, isEmpty);
  });

  test('rejects invalid iOS JSON containers and unassigned icon sets', () {
    for (final source in [
      '{',
      '[]',
      '{}',
      '{"images": {}}',
      '{"images": [null]}',
      '{"images": [{"filename": null}]}',
      '{"images": [{"filename": 7}]}',
      '{"images": [{"idiom": "iphone"}]}',
    ]) {
      write(_contents, source);
      expect(
        () => inspect(ios: {'QA-Icon'}),
        throwsFormatException,
        reason: source,
      );
    }
    expect(reads.toSet(), {_contents});
  });

  test('rejects iOS JSON with duplicate keys defining the selected images', () {
    write('$_iconSet/icon.png');
    const duplicateKeys = [
      '{"images": [], "images": [{"filename": "icon.png"}]}',
      r'{"images": [{"filename": "absent.png", "filen\u0061me": "icon.png"}]}',
    ];
    for (final source in duplicateKeys) {
      write(_contents, source);
      expect(
        () => inspect(ios: {'QA-Icon'}),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('duplicate JSON keys'),
          ),
        ),
      );
    }
    expect(reads, [_contents, _contents]);
  });

  test('rejects unsafe, missing, nonfile, and case-mismatched iOS assets', () {
    write('$_iconSet/sub/nested.png');
    write('$_catalog/outside.png');
    write('$_iconSet/Icon.png');
    Directory(file('$_iconSet/directory.png').path).createSync();
    for (final name in [
      '',
      '.',
      '..',
      '../outside.png',
      'sub/nested.png',
      r'sub\nested.png',
      'C:drive.png',
      'Contents.json',
      'absent.png',
      'directory.png',
      'icon.png',
    ]) {
      contents([
        {'filename': name},
      ]);
      expect(
        () => inspect(ios: {'QA-Icon'}),
        throwsFormatException,
        reason: name,
      );
    }
    expect(reads.toSet(), {_contents});
  });

  test('rejects symbolic links for iOS sets, Contents.json, and images', () {
    write('other/Contents.json');
    write('other/icon.png');
    link(_iconSet, 'other');
    expect(() => inspect(ios: {'QA-Icon'}), throwsFormatException);
    Link(file(_iconSet).path).deleteSync();

    link(_contents, 'other/Contents.json');
    expect(() => inspect(ios: {'QA-Icon'}), throwsFormatException);
    Link(file(_contents).path).deleteSync();

    contents([
      {'filename': 'icon.png'},
    ]);
    link('$_iconSet/icon.png', 'other/icon.png');
    expect(() => inspect(ios: {'QA-Icon'}), throwsFormatException);
    expect(reads, [_contents]);
  });

  test('requires byte review for every candidate and reads JSON from it', () {
    const androidPath = '$_res/mipmap/icon.png';
    write(androidPath);
    expect(
      () => inspect(android: {'@mipmap/icon'}, unavailable: androidPath),
      throwsFormatException,
    );
    contents([
      {'filename': 'icon.png'},
    ]);
    write('$_iconSet/icon.png');
    expect(
      () => inspect(ios: {'QA-Icon'}, unavailable: '$_iconSet/icon.png'),
      throwsFormatException,
    );
    expect(
      () => inspect(ios: {'QA-Icon'}, unavailable: _contents),
      throwsFormatException,
    );

    write(_contents, 'ignored fixture contents');
    expect(
      inspectManagedIconResources(
        projectRoot: root,
        androidIcons: {},
        iosIcons: {'QA-Icon'},
        readReviewedBytes: (path) => path == _contents
            ? utf8.encode('{"images":[{"filename":"icon.png"}]}')
            : [0],
      ),
      {_contents, '$_iconSet/icon.png'},
    );
  });

  test('rejects oversized inventory before reviewing any asset bytes', () {
    write('$_res/mipmap/icon.png');
    for (var i = 0; i < 1024; i++) {
      write('$_res/mipmap/unused_$i.txt');
    }
    expect(() => inspect(android: {'@mipmap/icon'}), throwsFormatException);
    expect(reads, isEmpty);
  });

  test('rejects oversized iOS slot inventories before reviewing images', () {
    write('$_iconSet/icon.png');
    contents(List.filled(1025, {'filename': 'icon.png'}));
    expect(() => inspect(ios: {'QA-Icon'}), throwsFormatException);
    expect(reads, [_contents]);
  });
}
