import 'package:flutter_test/flutter_test.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_devtools_app/src/devtools_material.dart';
import 'package:vf_devtools_app/src/inspection_state.dart';
import 'package:vf_devtools_app/src/session_handshake.dart';
import 'package:vf_devtools_app/src/widgets/session_header.dart';

void main() {
  testWidgets('displays the negotiated inspection protocol', (tester) async {
    const identity = VfDiagnosticIdentity(
      appId: 'fixture',
      environment: 'dev',
      instanceId: 'fixture-instance',
      sessionId: 'fixture-session',
      role: VfDiagnosticRole.development,
      buildMode: VfDiagnosticBuildMode.debug,
    );
    Future<void> show(VfSessionHandshake? handshake) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SessionHeader(
            state: VfInspectionState(handshake: handshake),
            onAttachTarget: (_) {},
            onRefresh: () {},
            onToggleDemo: () {},
          ),
        ),
      ),
    );

    await show(null);
    expect(find.text('VF Diagnostics (Read-Only)'), findsOneWidget);
    await show(
      const VfSessionHandshake(
        identity: identity,
        mcpAllowed: true,
        isolateId: 'fixture-isolate',
        protocolVersion: vfDiagnosticHandshakeVersion,
      ),
    );
    expect(
      find.text('VF Diagnostics (Read-Only · Protocol v2)'),
      findsOneWidget,
    );
  });
}
