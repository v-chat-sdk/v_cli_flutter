export 'package:vf_contracts/vf_contracts.dart'
    show
        VfCancellationSignal,
        VfFailure,
        VfHttpAttemptMetadata,
        VfHttpClient,
        VfHttpDeliveryCertainty,
        VfHttpErrorCode,
        VfHttpProgressClient,
        VfHttpResponse,
        VfTransferDirection,
        VfTransferProgress,
        vfHttpCapability,
        vfHttpDownloadProgressCapability,
        vfHttpSessionCapability;

export 'src/dio_http_client.dart' show VfDioHttpClient;
export 'src/http_failure_mapper.dart' show VfHttpFailureMapper;
export 'src/http_auth_policy.dart' show VfHttpAuthPolicy, VfHttpAuthRejection;
export 'src/http_module.dart' show VfHttpModule;
export 'src/request_binding.dart' show VfHttpRequestBinding;
export 'src/session_http_refresh.dart'
    show
        VfHttpCredential,
        VfHttpCredentialAuthority,
        VfHttpRefreshResult,
        VfSessionHttpRefresh;

/// Package name used by the workspace skeleton.
const String vfDioPackageName = 'vf_dio';
