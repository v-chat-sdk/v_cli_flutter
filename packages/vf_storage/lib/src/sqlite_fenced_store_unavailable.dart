import 'package:vf_contracts/vf_contracts.dart';

/// Opens the native ordinary-data store. Available on qualified native hosts.
VfFencedDocumentStore openVfSqliteFencedStore(String directory) {
  throw UnsupportedError('SQLite session storage requires a native provider.');
}
