import 'package:vf_contracts/vf_contracts.dart';

/// Opens the ordinary-data browser store.
VfFencedDocumentStore openVfIndexedDbFencedStore(String name) {
  throw UnsupportedError('IndexedDB session storage requires a browser.');
}
