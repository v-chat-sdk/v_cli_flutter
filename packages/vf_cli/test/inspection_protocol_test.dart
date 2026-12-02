import 'package:test/test.dart';
import 'package:vf_cli/src/inspection/inspection_exception.dart';
import 'package:vf_cli/src/inspection/session_protocol.dart';

void main() {
  test('normalizes runtime denials without echoing unknown wire codes', () {
    expect(
      mapRemoteErrorCode('unauthorized').code,
      InspectionErrorCode.authorizationDenied,
    );
    expect(
      mapRemoteErrorCode('mcp_denied').code,
      InspectionErrorCode.mcpDenied,
    );
    expect(
      mapRemoteErrorCode('ambiguous_session').code,
      InspectionErrorCode.ambiguousSession,
    );
    const unknown = 'private_diagnostic_input';
    final failure = mapRemoteErrorCode(unknown);
    expect(failure.code, InspectionErrorCode.protocolError);
    expect(failure.toString(), isNot(contains(unknown)));
    expect(failure.remoteErrorCode, isNull);
  });
}
