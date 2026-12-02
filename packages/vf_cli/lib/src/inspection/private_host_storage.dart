import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'inspection_exception.dart';

typedef _Entry = ({
  int device,
  int inode,
  int mode,
  int links,
  int owner,
  int size,
});
typedef _DirectoryHandle = ({int fd, String path});
typedef _FileHandle = ({int fd, _Entry entry});

const _directoryKind = 0x4000;
const _regularKind = 0x8000;
const _linkKind = 0xa000;
const _typeMask = 0xf000;
const _modeMask = 0xfff;
const _directoryMode = 0x1c0; // 0700
const _fileMode = 0x180; // 0600
const _groupOtherWrite = 0x12; // 0022
const _specialMode = 0xe00; // 07000
const _maximumBytes = 16 * 1024 * 1024;
const _maximumEntries = 65536;
const _temporaryPrefix = '.tmp-vf-';
final _stagedName = RegExp(r'^\.tmp-vf-[0-9a-f]{32}$');

// Installed Darwin SDK: sys/fcntl.h, sys/file.h, sys/stdio.h, sys/errno.h.
const _directory = 0x00100000;
const _protectedOpen = 0x20000000 | 0x01000000 | 0x00000004;
const _openBeneath = 0x1000;
const _append = 0x0008;
const _createExclusive = 0x0200 | 0x0800;
const _writeOnly = 1;
const _readWrite = 2;
const _atCwd = -2;
const _inspectLeaf = 0x20 | 0x0800 | 0x2000;
const _renameProtected = 0x10 | 0x20;
const _renameExclusive = 4;
const _lockShared = 1;
const _lockExclusive = 2;
const _lockNonBlocking = 4;
const _noEntry = 2;
const _interrupted = 4;
const _alreadyExists = 17;
const _wouldBlock = 35;
const _symlinkLoop = 62;
const _notCapable = 107;

const _conflict = InspectionException(
  InspectionErrorCode.protocolError,
  'Private inspection storage changed. Reopen it and retry the operation.',
);
const _busy = InspectionException(
  InspectionErrorCode.protocolError,
  'Another process holds the private inspection writer lock. Retry after it closes.',
);
const _sizeLimit = InspectionException(
  InspectionErrorCode.malformedDescriptor,
  'Private inspection storage exceeded its bounded file or directory limit.',
);
const _unsafe = InspectionException(
  InspectionErrorCode.insecurePermissions,
  'Private inspection storage requires safe modes, exact user ownership, and ACL-free entries.',
);
const _unsafeLink = InspectionException(
  InspectionErrorCode.symlinkRejected,
  'Private inspection storage refuses symbolic links and multiply linked files.',
);
const _unqualified = InspectionException(
  InspectionErrorCode.platformMismatch,
  'Private inspection storage requires the qualified macOS arm64 APFS host.',
);

/// Anchors private registry and capture I/O to a checked project directory.
/// Callers close the storage after use. Writer locks remain on a private inode
/// between runs and are released by their closure or by [close].
final class PrivateHostStorage {
  PrivateHostStorage._(this.projectRoot, this._libc);

  static PrivateHostStorage open(String projectRoot) {
    if (!Platform.isMacOS || Abi.current() != Abi.macosArm64) {
      throw _unqualified;
    }
    if (projectRoot.isEmpty || projectRoot.contains('\u0000')) {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Choose an accessible project directory for private inspection.',
      );
    }
    final String canonical;
    try {
      canonical = Directory(projectRoot).resolveSymbolicLinksSync();
    } on FileSystemException {
      throw const InspectionException(
        InspectionErrorCode.malformedDescriptor,
        'Project directory does not exist or is not accessible.',
      );
    }
    if (canonical == '/') {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Private inspection needs a specific project directory.',
      );
    }
    final DynamicLibrary libc;
    try {
      libc = DynamicLibrary.open('/usr/lib/libSystem.B.dylib');
    } on ArgumentError {
      throw _unqualified;
    }
    final storage = PrivateHostStorage._(canonical, libc);
    try {
      final fd = storage._openEntry(_atCwd, canonical, _directory);
      if (fd == null) throw _conflict;
      storage._root = (fd: fd, path: canonical);
      final entry = storage._inspectFd(fd);
      storage._device = entry.device;
      storage._assertDirectory(storage._root!, entry, private: false);
      storage._qualifyVolume(fd);
      return storage;
    } on ArgumentError {
      storage.close();
      throw _unqualified;
    } catch (_) {
      storage.close();
      rethrow;
    }
  }

  final String projectRoot;
  final DynamicLibrary _libc;
  final _writers = <int>{};
  _DirectoryHandle? _root;
  late final int _device;
  late final int _uid = _effectiveUser();

  void close() {
    for (final fd in _writers) {
      _closeFd(fd);
    }
    _writers.clear();
    if (_root case final root?) {
      _root = null;
      _closeFd(root.fd);
    }
  }

  List<String> listNames(List<String> directory, {int maxEntries = 4096}) {
    _validatePath(directory);
    if (maxEntries < 0 || maxEntries > _maximumEntries) throw _sizeLimit;
    final opened = _openDirectory(directory);
    if (opened == null) return const [];
    final stream = _openDirectoryStream(opened.fd);
    if (stream == nullptr) {
      final error = _ioFailure('Open private directory stream');
      _closeFd(opened.fd);
      throw error;
    }
    try {
      final names = <String>[];
      while (true) {
        _errno.value = 0;
        final entry = _readDirectory(stream);
        if (entry == nullptr) {
          if (_errno.value != 0) throw _ioFailure('Read private directory');
          return names;
        }
        // Darwin arm64 dirent: d_namlen at 18 and d_name at 21.
        final length = (entry + 18).cast<Uint16>().value;
        if (length > 255) throw _sizeLimit;
        final String name;
        try {
          name = (entry + 21).cast<Utf8>().toDartString(length: length);
        } on FormatException {
          throw const InspectionException(
            InspectionErrorCode.malformedDescriptor,
            'Private inspection storage contains an invalid UTF-8 name.',
          );
        }
        if (name == '.' || name == '..') continue;
        if (names.length >= maxEntries) throw _sizeLimit;
        names.add(name);
      }
    } finally {
      _closeDirectoryStream(stream); // Owns fd after fdopendir.
    }
  }

  void ensurePrivateDirectory(List<String> directory) {
    _validatePath(directory);
    final opened = _openDirectory(directory, create: true)!;
    _closeFd(opened.fd);
  }

  /// Returns the logical size of a checked file without reading its bytes.
  /// [includeStaged] permits a canonical internal staging leaf for accounting.
  int? checkedFileLength(List<String> path, {bool includeStaged = false}) {
    return _withParent<int?>(
      path,
      (parent, name) {
        final file = _openRegular(parent, name);
        if (file == null) return null;
        try {
          _assertCurrent(parent, name, file.entry);
          return file.entry.size;
        } finally {
          _closeFd(file.fd);
        }
      },
      ifMissing: () => null,
      includeStaged: includeStaged,
    );
  }

  Uint8List? readFile(List<String> path, {required int maxBytes}) {
    _validateByteLimit(maxBytes);
    return _withParent<Uint8List?>(path, (parent, name) {
      final file = _openRegular(parent, name);
      if (file == null) return null;
      try {
        return _readBytes(file, maxBytes);
      } finally {
        _closeFd(file.fd);
      }
    }, ifMissing: () => null);
  }

  void createFile(List<String> path, List<int> bytes) =>
      replaceFile(path, bytes, expectedBytes: null);

  /// Compare with the expected image and publish after synchronizing the
  /// replacement bytes. Null expects the leaf to be absent.
  void replaceFile(
    List<String> path,
    List<int> bytes, {
    required List<int>? expectedBytes,
  }) {
    _validateBytes(bytes);
    if (expectedBytes != null) _validateBytes(expectedBytes);
    _mutate(path, (parent, name) {
      final current = _openRegular(parent, name);
      try {
        if (expectedBytes == null ? current != null : current == null) {
          throw _conflict;
        }
        if (current != null) {
          _lockForMutation(current.fd);
          if (!_matchesBytes(current, expectedBytes!)) throw _conflict;
        }
        _publish(parent, name, bytes, replacing: current?.entry);
      } finally {
        if (current != null) _closeFd(current.fd);
      }
    });
  }

  void appendFile(
    List<String> path,
    List<int> bytes, {
    required int expectedLength,
  }) {
    _validateBytes(bytes);
    _validateByteLimit(expectedLength);
    _validateByteLimit(expectedLength + bytes.length);
    _mutate(path, (parent, name) {
      final file = _openRegular(parent, name, flags: _writeOnly | _append);
      if (file == null) throw _conflict;
      try {
        _lockForMutation(file.fd);
        if (file.entry.size != expectedLength) throw _conflict;
        _assertCurrent(parent, name, file.entry);
        _writeBytes(file.fd, bytes);
        _sync(file.fd, 'Synchronize private append');
      } finally {
        _closeFd(file.fd);
      }
    });
  }

  /// Returns false for a missing leaf or a differing expected image.
  bool removeFile(List<String> path, {List<int>? expectedBytes}) {
    if (expectedBytes != null) _validateBytes(expectedBytes);
    return _withParent(path, (parent, name) {
      _lockForMutation(parent.fd);
      final current = _openRegular(parent, name);
      if (current == null) return false;
      try {
        _lockForMutation(current.fd);
        if (expectedBytes != null && !_matchesBytes(current, expectedBytes)) {
          return false;
        }
        _assertCurrent(parent, name, current.entry);
        _unlink(parent, name);
        _sync(parent.fd, 'Synchronize private removal');
        return true;
      } finally {
        _closeFd(current.fd);
      }
    }, ifMissing: () => false);
  }

  void Function() acquireWriter(List<String> lockPath) {
    return _mutate(lockPath, (parent, name) {
      var file = _openRegular(parent, name, flags: _readWrite);
      if (file == null) {
        _publish(parent, name, const []);
        file = _openRegular(parent, name, flags: _readWrite);
      }
      if (file == null) throw _conflict;
      final fd = file.fd;
      try {
        _lockForMutation(fd);
        _assertCurrent(parent, name, file.entry);
        _writers.add(fd);
        var released = false;
        return () {
          if (released) return;
          released = true;
          if (_writers.remove(fd)) _closeFd(fd);
        };
      } catch (_) {
        _closeFd(fd);
        rethrow;
      }
    });
  }

  /// Acquires a writer or returns null when its native lock is contended.
  /// Successful acquisition returns the same idempotent release as [acquireWriter].
  void Function()? tryAcquireWriter(List<String> lockPath) {
    try {
      return acquireWriter(lockPath);
    } on InspectionException catch (error) {
      if (identical(error, _busy)) return null;
      rethrow;
    }
  }

  /// Checks for a writer without creating or modifying the on-disk lock.
  bool writerActive(List<String> lockPath) {
    return _withParent(lockPath, (parent, name) {
      final file = _openRegular(parent, name);
      if (file == null) return false;
      try {
        return !_tryLock(file.fd, _lockShared);
      } finally {
        _closeFd(file.fd);
      }
    }, ifMissing: () => false);
  }

  T _withParent<T>(
    List<String> path,
    T Function(_DirectoryHandle parent, String name) action, {
    required T Function() ifMissing,
    bool includeStaged = false,
  }) {
    _validatePath(path, file: true, includeStaged: includeStaged);
    final parent = _openDirectory(path.sublist(0, path.length - 1));
    if (parent == null) return ifMissing();
    try {
      return action(parent, path.last);
    } finally {
      _closeFd(parent.fd);
    }
  }

  T _mutate<T>(
    List<String> path,
    T Function(_DirectoryHandle parent, String name) action,
  ) {
    return _withParent(path, (parent, name) {
      _lockForMutation(parent.fd);
      return action(parent, name);
    }, ifMissing: () => throw _conflict);
  }

  _DirectoryHandle? _openDirectory(List<String> path, {bool create = false}) {
    final root = _root;
    if (root == null) {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Private inspection storage is closed.',
      );
    }
    _assertDirectory(root, _inspectFd(root.fd), private: false);
    var current = root;
    try {
      for (var index = 0; index < path.length; index++) {
        final name = path[index];
        final child = _openChildDirectory(
          current,
          name,
          private: index != 0,
          create: create,
        );
        if (current != root) _closeFd(current.fd);
        if (child == null) return null;
        current = child;
      }
      return current;
    } catch (_) {
      if (current != root) _closeFd(current.fd);
      rethrow;
    }
  }

  _DirectoryHandle? _openChildDirectory(
    _DirectoryHandle parent,
    String name, {
    required bool private,
    required bool create,
  }) {
    var before = _inspectAt(parent.fd, name);
    if (before == null && create) {
      final native = name.toNativeUtf8();
      try {
        if (_mkdirAt(parent.fd, native, _directoryMode) != 0 &&
            _errno.value != _alreadyExists) {
          throw _ioFailure('Create private directory');
        }
      } finally {
        malloc.free(native);
      }
      before = _inspectAt(parent.fd, name);
      if (before == null) throw _conflict;
      _sync(parent.fd, 'Synchronize private directory creation');
    }
    if (before == null) return null;
    _requireKind(before, _directoryKind);
    final fd = _openEntry(parent.fd, name, _openBeneath | _directory);
    if (fd == null) throw _conflict;
    final child = (fd: fd, path: '${parent.path}/$name');
    try {
      final actual = _inspectFd(fd);
      if (!_sameInode(before, actual)) throw _conflict;
      _assertDirectory(child, actual, private: private);
      return child;
    } catch (_) {
      _closeFd(fd);
      rethrow;
    }
  }

  _FileHandle? _openRegular(
    _DirectoryHandle parent,
    String name, {
    int flags = 0,
  }) {
    final before = _inspectAt(parent.fd, name);
    if (before == null) return null;
    _requireKind(before, _regularKind);
    final fd = _openEntry(parent.fd, name, _openBeneath | flags);
    if (fd == null) throw _conflict;
    try {
      final actual = _inspectFd(fd);
      if (!_sameInode(before, actual)) throw _conflict;
      _assertRegular(fd, actual, '${parent.path}/$name');
      return (fd: fd, entry: actual);
    } catch (_) {
      _closeFd(fd);
      rethrow;
    }
  }

  void _assertDirectory(
    _DirectoryHandle handle,
    _Entry entry, {
    required bool private,
  }) {
    _requireKind(entry, _directoryKind);
    final mode = entry.mode & _modeMask;
    if (entry.owner != _uid ||
        entry.device != _device ||
        (private
            ? mode != _directoryMode
            : mode & (_specialMode | _groupOtherWrite) != 0)) {
      throw _unsafe;
    }
    _assertNoAcl(handle.fd);
    _assertPath(handle.fd, handle.path);
  }

  void _assertRegular(int fd, _Entry entry, String path) {
    _requireKind(entry, _regularKind);
    if (entry.links != 1) throw _unsafeLink;
    if (entry.owner != _uid ||
        entry.device != _device ||
        entry.mode & _modeMask != _fileMode) {
      throw _unsafe;
    }
    _assertNoAcl(fd);
    _assertPath(fd, path);
  }

  void _requireKind(_Entry entry, int expected) {
    final kind = entry.mode & _typeMask;
    if (kind == _linkKind) throw _unsafeLink;
    if (kind != expected) throw _unsafe;
  }

  bool _sameInode(_Entry a, _Entry b) =>
      a.device == b.device && a.inode == b.inode;

  void _assertCurrent(_DirectoryHandle parent, String name, _Entry? expected) {
    _assertPath(parent.fd, parent.path);
    final current = _inspectAt(parent.fd, name);
    if (current != expected) throw _conflict;
  }

  void _publish(
    _DirectoryHandle parent,
    String name,
    List<int> bytes, {
    _Entry? replacing,
  }) {
    final random = Random.secure();
    final suffix = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final temporary = '$_temporaryPrefix$suffix';
    final fd = _openEntry(
      parent.fd,
      temporary,
      _openBeneath | _createExclusive | _writeOnly,
      mode: _fileMode,
    );
    if (fd == null) throw _conflict;
    try {
      final staged = _inspectFd(fd);
      _assertRegular(fd, staged, '${parent.path}/$temporary');
      _writeBytes(fd, bytes);
      _sync(fd, 'Synchronize private bytes');
      _assertCurrent(parent, temporary, _inspectFd(fd));
      _assertCurrent(parent, name, replacing);
      _rename(parent, temporary, name, exclusive: replacing == null);
      _sync(parent.fd, 'Synchronize private publication');
    } finally {
      // Clean up only the staged inode, including after a failed publication.
      try {
        final remaining = _inspectAt(parent.fd, temporary);
        if (remaining != null && _sameInode(remaining, _inspectFd(fd))) {
          _unlink(parent, temporary);
        }
      } on InspectionException {
        // A later scan ignores staged names left after an interrupted write.
      } finally {
        _closeFd(fd);
      }
    }
  }

  bool _matchesBytes(_FileHandle file, List<int> expected) {
    if (file.entry.size != expected.length) return false;
    final stored = _readBytes(file, expected.length);
    for (var index = 0; index < stored.length; index++) {
      if (stored[index] != expected[index]) return false;
    }
    return true;
  }

  Uint8List _readBytes(_FileHandle file, int maxBytes) {
    final length = file.entry.size;
    if (length < 0 || length > maxBytes) throw _sizeLimit;
    final bytes = Uint8List(length);
    if (length == 0) return bytes;
    final buffer = calloc<Uint8>(min(length, 65536));
    try {
      var offset = 0;
      while (offset < length) {
        final count = _readFd(file.fd, buffer, min(length - offset, 65536));
        if (count < 0 && _errno.value == _interrupted) continue;
        if (count < 0) throw _ioFailure('Read private bytes');
        if (count == 0) throw _conflict;
        bytes.setRange(offset, offset + count, buffer.asTypedList(count));
        offset += count;
      }
      return bytes;
    } finally {
      calloc.free(buffer);
    }
  }

  void _writeBytes(int fd, List<int> bytes) {
    if (bytes.isEmpty) return;
    final capacity = min(bytes.length, 65536);
    final buffer = calloc<Uint8>(capacity);
    final view = buffer.asTypedList(capacity);
    try {
      for (var offset = 0; offset < bytes.length;) {
        final chunk = min(bytes.length - offset, capacity);
        view.setRange(0, chunk, bytes, offset);
        var written = 0;
        while (written < chunk) {
          final count = _writeFd(fd, buffer + written, chunk - written);
          if (count < 0 && _errno.value == _interrupted) continue;
          if (count <= 0) throw _ioFailure('Write private bytes');
          written += count;
        }
        offset += chunk;
      }
    } finally {
      calloc.free(buffer);
    }
  }

  void _validatePath(
    List<String> path, {
    bool file = false,
    bool includeStaged = false,
  }) {
    if (path.length < (file ? 3 : 2) ||
        path.length > 32 ||
        path.first != '.vf' ||
        (path[1] != 'sessions' && path[1] != 'logs') ||
        path.indexed.any((part) {
          final (index, name) = part;
          final allowStagedLeaf =
              file && includeStaged && index == path.length - 1;
          return !_isSafeComponent(name, allowStagedLeaf: allowStagedLeaf);
        })) {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Private inspection paths must use safe components under .vf/sessions or .vf/logs.',
      );
    }
  }

  bool _isSafeComponent(String name, {required bool allowStagedLeaf}) {
    // Reserve case aliases too, since a qualified APFS volume may ignore case.
    if (name.toLowerCase().startsWith(_temporaryPrefix)) {
      return allowStagedLeaf &&
          _stagedName.firstMatch(name)?.end == name.length;
    }
    return name.isNotEmpty &&
        name != '.' &&
        name != '..' &&
        !name.contains('/') &&
        !name.contains('\\') &&
        !name.contains('\u0000') &&
        utf8.encode(name).length <= 255;
  }

  void _validateByteLimit(int bytes) {
    if (bytes < 0 || bytes > _maximumBytes) throw _sizeLimit;
  }

  void _validateBytes(List<int> bytes) {
    _validateByteLimit(bytes.length);
    if (bytes is! Uint8List && bytes.any((byte) => byte < 0 || byte > 255)) {
      throw const InspectionException(
        InspectionErrorCode.invalidArguments,
        'Private inspection storage expects byte values from 0 through 255.',
      );
    }
  }

  void _lockForMutation(int fd) {
    if (!_tryLock(fd, _lockExclusive)) throw _busy;
  }

  bool _tryLock(int fd, int mode) {
    while (_flock(fd, mode | _lockNonBlocking) != 0) {
      final error = _errno.value;
      if (error == _interrupted) continue;
      if (error == _wouldBlock) return false;
      throw _ioFailure('Check private writer lock', error);
    }
    return true;
  }

  void _sync(int fd, String action) {
    while (_fsync(fd) != 0) {
      final error = _errno.value;
      if (error != _interrupted) throw _ioFailure(action, error);
    }
  }

  int? _openEntry(int parent, String name, int flags, {int mode = 0}) {
    final native = name.toNativeUtf8();
    try {
      final fd = _openAt(parent, native, flags | _protectedOpen, mode);
      if (fd >= 0) return fd;
      final error = _errno.value;
      if (error == _noEntry) return null;
      if (error == _symlinkLoop) throw _unsafeLink;
      if (error == _alreadyExists) throw _conflict;
      throw _ioFailure('Open checked private path', error);
    } finally {
      malloc.free(native);
    }
  }

  _Entry _inspectFd(int fd) {
    final stat = calloc<Uint8>(144);
    try {
      if (_fstat(fd, stat) != 0) {
        throw _ioFailure('Inspect opened private path');
      }
      return _decodeStat(stat);
    } finally {
      calloc.free(stat);
    }
  }

  _Entry? _inspectAt(int parent, String name) {
    final native = name.toNativeUtf8();
    final stat = calloc<Uint8>(144);
    try {
      if (_fstatAt(parent, native, stat, _inspectLeaf) == 0) {
        return _decodeStat(stat);
      }
      final error = _errno.value;
      if (error == _noEntry) return null;
      if (error == _symlinkLoop) throw _unsafeLink;
      throw _ioFailure('Inspect private path', error);
    } finally {
      calloc.free(stat);
      malloc.free(native);
    }
  }

  // Darwin arm64 struct stat. See sys/stat.h and the native evidence fixture.
  _Entry _decodeStat(Pointer<Uint8> stat) => (
    device: stat.cast<Int32>().value,
    mode: (stat + 4).cast<Uint16>().value,
    links: (stat + 6).cast<Uint16>().value,
    inode: (stat + 8).cast<Uint64>().value,
    owner: (stat + 16).cast<Uint32>().value,
    size: (stat + 96).cast<Int64>().value,
  );

  void _assertNoAcl(int fd) {
    final acl = _getAcl(fd, 0x100); // ACL_TYPE_EXTENDED, sys/acl.h.
    if (acl != nullptr) {
      _freeAcl(acl);
      throw _unsafe;
    }
    if (_errno.value != _noEntry) throw _ioFailure('Verify private ACL');
  }

  void _assertPath(int fd, String expected) {
    final buffer = calloc<Uint8>(1024);
    try {
      if (_fcntl(fd, 50, buffer) != 0) {
        // F_GETPATH, sys/fcntl.h.
        throw _ioFailure('Verify opened private path');
      }
      if (buffer.cast<Utf8>().toDartString() != expected) throw _conflict;
    } finally {
      calloc.free(buffer);
    }
  }

  void _unlink(_DirectoryHandle parent, String name) {
    final native = name.toNativeUtf8();
    try {
      if (_unlinkAt(parent.fd, native, 0) != 0) {
        throw _ioFailure('Remove private entry');
      }
    } finally {
      malloc.free(native);
    }
  }

  void _rename(
    _DirectoryHandle parent,
    String temporary,
    String name, {
    required bool exclusive,
  }) {
    final from = temporary.toNativeUtf8();
    final to = name.toNativeUtf8();
    try {
      final flags = _renameProtected | (exclusive ? _renameExclusive : 0);
      if (_renameAt(parent.fd, from, parent.fd, to, flags) == 0) return;
      final error = _errno.value;
      if (error == _alreadyExists) throw _conflict;
      if (error == _symlinkLoop) throw _unsafeLink;
      throw _ioFailure('Publish private entry', error);
    } finally {
      malloc.free(to);
      malloc.free(from);
    }
  }

  void _qualifyVolume(int fd) {
    final request = calloc<Uint32>(6);
    final response = calloc<Uint8>(256);
    final probe = '..'.toNativeUtf8();
    try {
      // The same Darwin attrlist layout used by host file publication.
      request.cast<Uint16>()[0] = 5;
      request[2] = 0x80120000;
      if (_attributes(fd, request.cast(), response, 256, 0) != 0) {
        throw _unqualified;
      }
      final fields = response.cast<Uint32>();
      final typeOffset = 36 + (response + 36).cast<Int32>().value;
      final typeLength = fields[10];
      const exclusiveRename = 0x00080000;
      if (typeOffset < 44 ||
          typeLength != 5 ||
          typeOffset + typeLength > 256 ||
          fields[2] & exclusiveRename == 0 ||
          fields[6] & exclusiveRename == 0 ||
          (response + typeOffset).cast<Utf8>().toDartString(length: 4) !=
              'apfs') {
        throw _unqualified;
      }
      // An invalid upward rename is nonmutating. ENOTCAPABLE qualifies the
      // kernel's descriptor-relative resolution guard.
      if (_renameAt(
                fd,
                probe,
                fd,
                probe,
                _renameProtected | _renameExclusive,
              ) !=
              -1 ||
          _errno.value != _notCapable) {
        throw _unqualified;
      }
    } finally {
      malloc.free(probe);
      calloc.free(response);
      calloc.free(request);
    }
  }

  InspectionException _ioFailure(String action, [int? error]) {
    final code = error ?? _errno.value;
    return InspectionException(
      InspectionErrorCode.insecurePermissions,
      '$action failed (Darwin errno $code). Check the private inspection storage.',
    );
  }

  late final _openAt = _libc
      .lookupFunction<
        Int Function(Int, Pointer<Utf8>, Int, VarArgs<(UnsignedInt,)>),
        int Function(int, Pointer<Utf8>, int, int)
      >('openat');
  late final _closeFd = _libc
      .lookupFunction<Int Function(Int), int Function(int)>('close');
  late final _fstat = _libc
      .lookupFunction<
        Int Function(Int, Pointer<Uint8>),
        int Function(int, Pointer<Uint8>)
      >('fstat');
  late final _fstatAt = _libc
      .lookupFunction<
        Int Function(Int, Pointer<Utf8>, Pointer<Uint8>, Int),
        int Function(int, Pointer<Utf8>, Pointer<Uint8>, int)
      >('fstatat');
  late final _fcntl = _libc
      .lookupFunction<
        Int Function(Int, Int, VarArgs<(Pointer<Uint8>,)>),
        int Function(int, int, Pointer<Uint8>)
      >('fcntl');
  late final _getAcl = _libc
      .lookupFunction<
        Pointer<Void> Function(Int, Int),
        Pointer<Void> Function(int, int)
      >('acl_get_fd_np');
  late final _freeAcl = _libc
      .lookupFunction<Int Function(Pointer<Void>), int Function(Pointer<Void>)>(
        'acl_free',
      );
  late final _mkdirAt = _libc
      .lookupFunction<
        Int Function(Int, Pointer<Utf8>, Uint16),
        int Function(int, Pointer<Utf8>, int)
      >('mkdirat');
  late final _unlinkAt = _libc
      .lookupFunction<
        Int Function(Int, Pointer<Utf8>, Int),
        int Function(int, Pointer<Utf8>, int)
      >('unlinkat');
  late final _renameAt = _libc
      .lookupFunction<
        Int Function(Int, Pointer<Utf8>, Int, Pointer<Utf8>, Uint32),
        int Function(int, Pointer<Utf8>, int, Pointer<Utf8>, int)
      >('renameatx_np');
  late final _readFd = _libc
      .lookupFunction<
        IntPtr Function(Int, Pointer<Uint8>, Size),
        int Function(int, Pointer<Uint8>, int)
      >('read');
  late final _writeFd = _libc
      .lookupFunction<
        IntPtr Function(Int, Pointer<Uint8>, Size),
        int Function(int, Pointer<Uint8>, int)
      >('write');
  late final _fsync = _libc
      .lookupFunction<Int Function(Int), int Function(int)>('fsync');
  late final _flock = _libc
      .lookupFunction<Int Function(Int, Int), int Function(int, int)>('flock');
  late final _openDirectoryStream = _libc
      .lookupFunction<Pointer<Void> Function(Int), Pointer<Void> Function(int)>(
        'fdopendir',
      );
  late final _readDirectory = _libc
      .lookupFunction<
        Pointer<Uint8> Function(Pointer<Void>),
        Pointer<Uint8> Function(Pointer<Void>)
      >('readdir');
  late final _closeDirectoryStream = _libc
      .lookupFunction<Int Function(Pointer<Void>), int Function(Pointer<Void>)>(
        'closedir',
      );
  late final _effectiveUser = _libc
      .lookupFunction<Uint32 Function(), int Function()>('geteuid');
  late final _attributes = _libc
      .lookupFunction<
        Int Function(Int, Pointer<Uint8>, Pointer<Uint8>, Size, UnsignedLong),
        int Function(int, Pointer<Uint8>, Pointer<Uint8>, int, int)
      >('fgetattrlist');
  late final _errnoAddress = _libc
      .lookupFunction<Pointer<Int> Function(), Pointer<Int> Function()>(
        '__error',
      );

  Pointer<Int> get _errno => _errnoAddress();
}
