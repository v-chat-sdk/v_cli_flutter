import 'vf_http_client.dart';

enum VfSyncStatus {
  pending,
  syncing,
  synced,
  failed,
  conflict,
  uncertainDelivery,
}

enum VfSyncSubmission {
  accepted,
  duplicate,
  receiptExpired,
  payloadMismatch,
  queueFull,
  unknown,
  invalidTicket,
}

enum VfSyncDisposition {
  acknowledged,
  retryable,
  failed,
  conflict,
  authRequired,
}

/// An app handler's bounded disposition. Delivery stays uncertain unless the
/// handler has a transport or server guarantee for an unsuccessful attempt.
typedef VfSyncDispatchResult = ({
  VfSyncDisposition disposition,
  VfHttpDeliveryCertainty delivery,
  int? baseRevision,
  Object? authoritativeBase,
});

typedef VfSyncHealth = ({
  int pending,
  int syncing,
  int failed,
  int conflict,
  int uncertain,
});

/// Every unresolved operation must have explicit coverage before rebasing.
enum VfSyncCoverage { included, notIncluded }
