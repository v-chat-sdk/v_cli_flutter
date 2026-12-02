part of 'generated_file_transaction.dart';

typedef _FileIdentity = ({int device, int inode});
typedef _HostEntry = ({_FileIdentity identity, int mode, int links, int owner});

typedef _PinnedParent = ({int fd, String name, _FileIdentity identity});
typedef _PinnedAncestryChanged = ({FileSystemException ancestryError});

const _directoryKind = 0x4000;
const _regularKind = 0x8000;
const _typeMask = 0xf000;
const _maxImageBytes = 8 * 1024 * 1024;
const _notFound = 2;

/// Darwin arm64 publication on a checked APFS volume. Native names are relative
/// to an open project directory and never traverse symbolic links on rename.
final class _HostFilePublication {
  _HostFilePublication._(this.rootPath, DynamicLibrary libc)
    : _open = libc
          .lookupFunction<
            Int Function(Int, Pointer<Utf8>, Int, VarArgs<(UnsignedInt,)>),
            int Function(int, Pointer<Utf8>, int, int)
          >('openat'),
      _close = libc.lookupFunction<Int Function(Int), int Function(int)>(
        'close',
      ),
      _lock = libc
          .lookupFunction<Int Function(Int, Int), int Function(int, int)>(
            'flock',
          ),
      _attributes = libc
          .lookupFunction<
            Int Function(
              Int,
              Pointer<Uint8>,
              Pointer<Uint8>,
              Size,
              UnsignedLong,
            ),
            int Function(int, Pointer<Uint8>, Pointer<Uint8>, int, int)
          >('fgetattrlist'),
      _stat = libc
          .lookupFunction<
            Int Function(Int, Pointer<Uint8>),
            int Function(int, Pointer<Uint8>)
          >('fstat'),
      _statAt = libc
          .lookupFunction<
            Int Function(Int, Pointer<Utf8>, Pointer<Uint8>, Int),
            int Function(int, Pointer<Utf8>, Pointer<Uint8>, int)
          >('fstatat'),
      _getPath = libc
          .lookupFunction<
            Int Function(Int, Int, VarArgs<(Pointer<Uint8>,)>),
            int Function(int, int, Pointer<Uint8>)
          >('fcntl'),
      _mkdir = libc
          .lookupFunction<
            Int Function(Int, Pointer<Utf8>, Uint16),
            int Function(int, Pointer<Utf8>, int)
          >('mkdirat'),
      _unlink = libc
          .lookupFunction<
            Int Function(Int, Pointer<Utf8>, Int),
            int Function(int, Pointer<Utf8>, int)
          >('unlinkat'),
      _rename = libc
          .lookupFunction<
            Int Function(Int, Pointer<Utf8>, Int, Pointer<Utf8>, Uint32),
            int Function(int, Pointer<Utf8>, int, Pointer<Utf8>, int)
          >('renameatx_np'),
      _read = libc
          .lookupFunction<
            IntPtr Function(Int, Pointer<Uint8>, Size),
            int Function(int, Pointer<Uint8>, int)
          >('read'),
      _write = libc
          .lookupFunction<
            IntPtr Function(Int, Pointer<Uint8>, Size),
            int Function(int, Pointer<Uint8>, int)
          >('write'),
      _sync = libc.lookupFunction<Int Function(Int), int Function(int)>(
        'fsync',
      ),
      _chmod = libc
          .lookupFunction<Int Function(Int, Uint16), int Function(int, int)>(
            'fchmod',
          ),
      _openDirectoryStream = libc
          .lookupFunction<
            Pointer<Void> Function(Int),
            Pointer<Void> Function(int)
          >('fdopendir'),
      _readDirectory = libc
          .lookupFunction<
            Pointer<Uint8> Function(Pointer<Void>),
            Pointer<Uint8> Function(Pointer<Void>)
          >('readdir'),
      _closeDirectoryStream = libc
          .lookupFunction<
            Int Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('closedir'),
      _effectiveUser = libc.lookupFunction<Uint32 Function(), int Function()>(
        'geteuid',
      ),
      _error = libc
          .lookupFunction<Pointer<Int> Function(), Pointer<Int> Function()>(
            '__error',
          );

  static _HostFilePublication open(String root, {required bool lock}) {
    if (!Platform.isMacOS || Abi.current() != Abi.macosArm64) {
      throw const TransactionException(
        'Reviewed file publication is unqualified on this host. Use the preview.',
      );
    }
    final absolute = Directory(root).absolute.path
        .replaceFirst(RegExp(r'/+$'), '');
    if (root.isEmpty || absolute.isEmpty || absolute.contains('\u0000')) {
      throw const TransactionException(
        'Choose a specific, canonical project directory.',
      );
    }
    final _HostFilePublication host;
    try {
      host = _HostFilePublication._(
        absolute,
        DynamicLibrary.open('/usr/lib/libSystem.B.dylib'),
      );
    } on ArgumentError catch (error) {
      throw TransactionException(
        'The host publication API is unavailable. Use the preview. $error',
      );
    }
    host._root = host._openFd(-2, absolute, _directory | _protectedOpen);
    try {
      host.rootIdentity = host._fdInfo(host._root, '.').identity;
      host.assertRoot();
      if (lock && host._lock(host._root, 2 | 4) != 0) {
        throw host._failure('Acquire project lock', '.');
      }
      host._qualifyVolume();
      host._qualifyRenameFlags();
      return host;
    } catch (_) {
      host.close();
      rethrow;
    }
  }

  // sys/fcntl.h, sys/stdio.h and sys/attr.h in the installed Darwin SDK.
  static const _directory = 0x00100000;
  static const _protectedOpen = 0x20000000 | 0x01000000 | 0x00000004;
  static const _resolveBeneath = 0x1000;
  static const _eventOnly = 0x8000;
  static const _renameSafety = 0x10 | 0x20;

  final String rootPath;
  final int Function(int, Pointer<Utf8>, int, int) _open;
  final int Function(int) _close;
  final int Function(int, int) _lock;
  final int Function(int, Pointer<Uint8>, Pointer<Uint8>, int, int) _attributes;
  final int Function(int, Pointer<Uint8>) _stat;
  final int Function(int, Pointer<Utf8>, Pointer<Uint8>, int) _statAt;
  final int Function(int, int, Pointer<Uint8>) _getPath;
  final int Function(int, Pointer<Utf8>, int) _mkdir;
  final int Function(int, Pointer<Utf8>, int) _unlink;
  final int Function(int, Pointer<Utf8>, int, Pointer<Utf8>, int) _rename;
  final int Function(int, Pointer<Uint8>, int) _read;
  final int Function(int, Pointer<Uint8>, int) _write;
  final int Function(int) _sync;
  final int Function(int, int) _chmod;
  final Pointer<Void> Function(int) _openDirectoryStream;
  final Pointer<Uint8> Function(Pointer<Void>) _readDirectory;
  final int Function(Pointer<Void>) _closeDirectoryStream;
  final int Function() _effectiveUser;
  final Pointer<Int> Function() _error;
  late final int _root;
  late final _FileIdentity rootIdentity;

  void close() => _close(_root);

  void assertRoot() {
    _assertSpelling(_root, rootPath, '.');
    final fd = _openFd(-2, rootPath, _directory | _protectedOpen);
    try {
      if (_fdInfo(fd, '.').identity != rootIdentity) {
        throw FileSystemException(
          'The project directory identity changed.',
          '.',
        );
      }
    } finally {
      _close(fd);
    }
  }

  void _qualifyVolume() {
    final request = calloc<Uint32>(6);
    final response = calloc<Uint8>(256);
    try {
      // attrlist: bitmapcount=5, volume bitmap=INFO|CAPABILITIES|FSTYPENAME.
      request.cast<Uint16>()[0] = 5;
      request[2] = 0x80120000;
      if (_attributes(_root, request.cast(), response, 256, 0) != 0) {
        throw _failure('Check APFS publication capabilities', '.');
      }
      final fields = response.cast<Uint32>();
      const renameCapabilities = 0x000c0000;
      // Returned fixed values follow attribute-bit order. Interface capability
      // and validity are the second UInt32 in their respective four-word arrays.
      final typeOffset = 36 + (response + 36).cast<Int32>().value;
      final typeLength = fields[10];
      if (typeOffset < 44 ||
          typeOffset + typeLength > 256 ||
          typeLength != 5 ||
          (response + typeOffset).cast<Utf8>().toDartString(length: 4) !=
              'apfs' ||
          fields[2] & renameCapabilities != renameCapabilities ||
          fields[6] & renameCapabilities != renameCapabilities) {
        throw const TransactionException(
          'Reviewed publication requires a qualified APFS volume with atomic exchange and exclusive rename. Use the preview.',
        );
      }
    } finally {
      calloc.free(response);
      calloc.free(request);
    }
  }

  void _qualifyRenameFlags() {
    // Renaming ".." is invalid even without safety flags. ENOTCAPABLE
    // confirms the kernel refused to resolve above this descriptor.
    const notCapable = 107;
    final probe = '..'.toNativeUtf8();
    try {
      for (final flag in [2, 4]) {
        final result = _rename(
          _root,
          probe,
          _root,
          probe,
          _renameSafety | flag,
        );
        if (result != -1 || _error().value != notCapable) {
          throw const TransactionException(
            'The host did not qualify the protected rename flags. Use the preview.',
          );
        }
      }
    } finally {
      malloc.free(probe);
    }
  }

  _HostEntry? inspect(String path) {
    final native = path.toNativeUtf8();
    final stat = calloc<Uint8>(144);
    try {
      // Ask for the leaf itself and disallow symlink traversal in ancestors.
      if (_statAt(_root, native, stat, 0x20 | 0x0800 | 0x2000) != 0) {
        final failure = _failure('Inspect path', path);
        if (failure.osError?.errorCode == _notFound) return null;
        throw failure;
      }
      final entry = _decodeStat(stat);
      final kind = entry.mode & _typeMask;
      if (kind == _directoryKind || kind == _regularKind) {
        final fd = _relativeFd(path, _eventOnly);
        try {
          _assertSpelling(fd, '$rootPath/$path', path);
          if (_fdInfo(fd, path).identity != entry.identity) {
            throw FileSystemException('The path identity changed.', path);
          }
        } finally {
          _close(fd);
        }
      }
      if (entry.identity.device != rootIdentity.device) {
        throw FileSystemException(
          'Path crosses onto a different volume.',
          path,
        );
      }
      return entry;
    } finally {
      calloc.free(stat);
      malloc.free(native);
    }
  }

  bool isPrivateDirectory(_HostEntry entry) =>
      entry.mode & 0xffff == _directoryKind | 0x1c0 &&
      entry.owner == _effectiveUser();

  List<String> names([String? relative]) {
    assertRoot();
    final name = relative ?? '.';
    final fd = _relativeFd(name, _directory);
    try {
      _assertSpelling(
        fd,
        relative == null ? rootPath : '$rootPath/$name',
        name,
      );
    } catch (_) {
      _close(fd);
      rethrow;
    }
    return _readNames(fd, name);
  }

  List<String> _readNames(int fd, String name) {
    final stream = _openDirectoryStream(fd);
    if (stream == nullptr) {
      final error = _failure('Read anchored directory', name);
      _close(fd);
      throw error;
    }
    try {
      final entries = <String>[];
      while (true) {
        _error().value = 0;
        final entry = _readDirectory(stream);
        if (entry == nullptr) {
          if (_error().value != 0) throw _failure('Read directory entry', name);
          return entries;
        }
        // Darwin 64-bit struct dirent, SDK sys/dirent.h.
        final length = (entry + 18).cast<Uint16>().value;
        final leaf = (entry + 21).cast<Utf8>().toDartString(length: length);
        if (leaf != '.' && leaf != '..') entries.add(leaf);
      }
    } finally {
      _closeDirectoryStream(stream); // Owns fd after fdopendir succeeds.
    }
  }

  ({_FileIdentity identity, Uint8List bytes}) readFile(String path) {
    final before = inspect(path);
    if (before == null ||
        before.mode & _typeMask != _regularKind ||
        before.links != 1) {
      throw FileSystemException(
        'Expected a regular file with one directory entry.',
        path,
      );
    }
    final fd = _relativeFd(path, 0);
    final buffer = calloc<Uint8>(65536);
    try {
      _assertSpelling(fd, '$rootPath/$path', path);
      final opened = _fdInfo(fd, path);
      if (opened != before) {
        throw FileSystemException('The file identity changed.', path);
      }
      final bytes = BytesBuilder();
      while (true) {
        final size = _read(fd, buffer, 65536);
        if (size < 0) throw _failure('Read regular file', path);
        if (size == 0) break;
        if (bytes.length + size > _maxImageBytes) {
          throw FileSystemException(
            'File exceeds the reviewed image size limit.',
            path,
          );
        }
        bytes.add(buffer.asTypedList(size));
      }
      return (identity: before.identity, bytes: bytes.takeBytes());
    } finally {
      calloc.free(buffer);
      _close(fd);
    }
  }

  void createFile(
    String path,
    List<int> bytes, {
    int mode = 0x180,
    bool preserveMode = false,
  }) {
    final fd = _relativeFd(path, 1 | 0x200 | 0x800, mode);
    final buffer = calloc<Uint8>(bytes.length + 1);
    try {
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      var offset = 0;
      while (offset < bytes.length) {
        final size = _write(fd, buffer + offset, bytes.length - offset);
        if (size <= 0) throw _failure('Write staged file', path);
        offset += size;
      }
      if (preserveMode && _chmod(fd, mode) != 0) {
        throw _failure('Preserve destination permissions', path);
      }
      if (_sync(fd) != 0) throw _failure('Flush staged file', path);
    } finally {
      calloc.free(buffer);
      _close(fd);
    }
  }

  void createDirectory(String name, {String? stage, required int mode}) {
    _withPrivateParent(stage, name, (parent, native, path) {
      if (_mkdir(parent, native, mode) != 0) {
        throw _failure('Create stage directory', path);
      }
    });
  }

  void removePrivate(
    String name, {
    String? stage,
    _FileIdentity? stageIdentity,
    bool directory = false,
  }) {
    _withPrivateParent(stage, name, (parent, native, path) {
      if (_unlink(parent, native, directory ? 0x80 : 0) != 0) {
        throw _failure('Remove private transaction artifact', path);
      }
    }, stageIdentity: stageIdentity);
  }

  void _withPrivateParent(
    String? stage,
    String name,
    void Function(int parent, Pointer<Utf8> native, String path) operation, {
    _FileIdentity? stageIdentity,
  }) {
    assertRoot();
    final fd = stage == null ? _root : _relativeFd(stage, _directory);
    final native = name.toNativeUtf8();
    final path = stage == null ? name : '$stage/$name';
    try {
      if (stage != null) {
        _assertSpelling(fd, '$rootPath/$stage', stage);
        final current = _fdInfo(fd, stage);
        if (!isPrivateDirectory(current) ||
            (stageIdentity != null && current.identity != stageIdentity)) {
          throw FileSystemException(
            'The private transaction directory changed.',
            stage,
          );
        }
      }
      operation(fd, native, path);
    } finally {
      malloc.free(native);
      if (stage != null) _close(fd);
    }
  }

  /// Cleans only verified private creation staging, without following links.
  void removeCreationStage(String stage, _FileIdentity expected) {
    assertRoot();
    final pin = _pinParent('$stage/unused', expected);
    try {
      if (!isPrivateDirectory(_fdInfo(pin.fd, stage))) {
        throw FileSystemException(
          'Creation staging permissions changed.',
          stage,
        );
      }
      _clearCreationDirectory(pin.fd, stage, 0);
      _assertPinnedParent(pin);
      removePrivate(stage, directory: true);
    } finally {
      _close(pin.fd);
    }
  }

  void _clearCreationDirectory(int parent, String displayPath, int depth) {
    if (depth > 40) {
      throw FileSystemException(
        'Creation staging exceeds cleanup depth.',
        displayPath,
      );
    }
    final listing = _openFd(parent, '.', _directory | _protectedOpen);
    for (final name in _readNames(listing, displayPath)) {
      final path = '$displayPath/$name';
      final native = name.toNativeUtf8();
      final stat = calloc<Uint8>(144);
      try {
        if (_statAt(parent, native, stat, 0x20 | 0x0800 | 0x2000) != 0) {
          throw _failure('Inspect creation staging entry', path);
        }
        final info = _decodeStat(stat);
        if (info.identity.device != rootIdentity.device) {
          throw FileSystemException(
            'Creation staging crossed onto another volume.',
            path,
          );
        }
        final directory = info.mode & _typeMask == _directoryKind;
        if (directory) {
          final child = _openFd(parent, name, _directory | _protectedOpen);
          try {
            if (_fdInfo(child, path).identity != info.identity) {
              throw FileSystemException(
                'Creation staging entry changed.',
                path,
              );
            }
            _clearCreationDirectory(child, path, depth + 1);
          } finally {
            _close(child);
          }
        }
        if (_unlink(parent, native, directory ? 0x80 : 0) != 0) {
          throw _failure('Remove creation staging entry', path);
        }
      } finally {
        malloc.free(native);
        calloc.free(stat);
      }
    }
  }

  /// Command-private metadata moves are anchored to the locked root.
  void move(String source, String destination) {
    assertRoot();
    _moveBetween(_root, source, _root, destination, exchange: false);
  }

  /// Pin both parents before yielding. Pass one leaf name to Darwin so a
  /// pathname replacement cannot redirect the syscall to another directory.
  Future<void> movePinned(
    String source,
    String destination, {
    required _FileIdentity sourceParent,
    required _FileIdentity destinationParent,
    bool exchange = false,
    Future<void> Function()? before,
    Future<void> Function()? atNativeBoundary,
  }) async {
    assertRoot();
    final from = _pinParent(source, sourceParent);
    try {
      final to = _pinParent(destination, destinationParent);
      try {
        if (before != null) await before();
        assertRoot();
        _assertPinnedParent(from);
        _assertPinnedParent(to);
        if (atNativeBoundary != null) await atNativeBoundary();
        try {
          _moveBetween(
            from.fd,
            source.split('/').last,
            to.fd,
            destination.split('/').last,
            exchange: exchange,
          );
        } finally {
          try {
            assertRoot();
            _assertPinnedParent(from);
            _assertPinnedParent(to);
          } on FileSystemException catch (error) {
            // The syscall targeted the pinned objects. A failed ancestry
            // postcheck requires explicit recovery, not a reverse move by name.
            throw (ancestryError: error);
          }
        }
      } finally {
        _close(to.fd);
      }
    } finally {
      _close(from.fd);
    }
  }

  _PinnedParent _pinParent(String path, _FileIdentity identity) {
    final separator = path.lastIndexOf('/');
    final name = separator < 0 ? '.' : path.substring(0, separator);
    final fd = _relativeFd(name, _directory);
    final parent = (fd: fd, name: name, identity: identity);
    try {
      _assertPinnedParent(parent);
      return parent;
    } catch (_) {
      _close(fd);
      rethrow;
    }
  }

  void _assertPinnedParent(_PinnedParent parent) {
    final name = parent.name;
    final path = name == '.' ? rootPath : '$rootPath/$name';
    _assertSpelling(parent.fd, path, name);
    if (_fdInfo(parent.fd, name).identity != parent.identity ||
        (name != '.' && inspect(name)?.identity != parent.identity)) {
      throw FileSystemException('The pinned parent directory changed.', name);
    }
  }

  /// SWAP retains the displaced object at the source, which may be a leaf
  /// symlink or directory from a racing save. EXCL preserves occupied names.
  void _moveBetween(
    int fromDirectory,
    String source,
    int toDirectory,
    String destination, {
    required bool exchange,
  }) {
    final from = source.toNativeUtf8();
    final to = destination.toNativeUtf8();
    try {
      if (_rename(
            fromDirectory,
            from,
            toDirectory,
            to,
            _renameSafety | (exchange ? 2 : 4),
          ) !=
          0) {
        throw _failure(
          exchange ? 'Atomic exchange' : 'Exclusive rename',
          destination,
        );
      }
    } finally {
      malloc.free(to);
      malloc.free(from);
    }
  }

  int _relativeFd(String path, int flags, [int mode = 0]) =>
      _openFd(_root, path, _protectedOpen | _resolveBeneath | flags, mode);

  int _openFd(int parent, String path, int flags, [int mode = 0]) {
    final native = path.toNativeUtf8();
    try {
      final fd = _open(parent, native, flags, mode);
      if (fd < 0) throw _failure('Open protected path', path);
      return fd;
    } finally {
      malloc.free(native);
    }
  }

  _HostEntry _fdInfo(int fd, String path) {
    final stat = calloc<Uint8>(144);
    try {
      if (_stat(fd, stat) != 0) throw _failure('Inspect open path', path);
      return _decodeStat(stat);
    } finally {
      calloc.free(stat);
    }
  }

  // Darwin arm64 struct stat, SDK sys/stat.h. The qualification fixture verifies
  // sizeof and the offsets used here with the installed C compiler.
  _HostEntry _decodeStat(Pointer<Uint8> stat) => (
    identity: (
      device: stat.cast<Int32>().value,
      inode: (stat + 8).cast<Uint64>().value,
    ),
    mode: (stat + 4).cast<Uint16>().value,
    links: (stat + 6).cast<Uint16>().value,
    owner: (stat + 16).cast<Uint32>().value,
  );

  void _assertSpelling(int fd, String expected, String path) {
    final buffer = calloc<Uint8>(1024);
    try {
      if (_getPath(fd, 50, buffer) != 0) {
        throw _failure('Check actual path spelling', path);
      }
      if (buffer.cast<Utf8>().toDartString() != expected) {
        throw FileSystemException(
          'Path spelling or ancestor identity changed. Use the exact on-disk path.',
          path,
        );
      }
    } finally {
      calloc.free(buffer);
    }
  }

  FileSystemException _failure(String action, String path) {
    final code = _error().value;
    return FileSystemException(
      '$action failed',
      path,
      OSError('Darwin errno $code', code),
    );
  }
}
