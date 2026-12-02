/// Stable failure codes emitted by `vf_storage`.
abstract final class VfStorageErrorCodes {
  static const String invalidNamespace = 'storage_invalid_namespace';
  static const String invalidKey = 'storage_invalid_key';
  static const String serializationFailed = 'storage_serialization_failed';
  static const String deserializationFailed = 'storage_deserialization_failed';
  static const String valueTooLarge = 'storage_value_too_large';
  static const String unsupportedPlatform = 'storage_unsupported_platform';
  static const String backendError = 'storage_backend_error';
  static const String closed = 'storage_closed';
}
