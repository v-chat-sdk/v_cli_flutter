import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
// The pinned SDK still provides Material through this compatibility export.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:vf_config/vf_config.dart';
import 'package:vf_contracts/vf_contracts.dart';
import 'package:vf_core/vf_core.dart';
import 'package:vf_diagnostics/vf_diagnostics.dart';
import 'package:vf_logger/vf_logger.dart';

import 'src/diagnostics/debug_inspection_registration.dart';
import 'src/diagnostics/scope_inspection.dart';

export 'package:vf_config/vf_config.dart';
export 'package:vf_contracts/vf_contracts.dart'
    show
        VfCancellationSignal,
        VfDetachResult,
        VfCapability,
        VfCapabilityAvailability,
        VfCapabilityKey,
        VfCapabilityObservation,
        VfDiagnosticEvent,
        VfDiagnosticIdentity,
        VfDiagnosticWriter,
        VfEventEmitter,
        VfEventEmitterFactory,
        VfObservedOutcome,
        VfObservabilityPolicy,
        VfOperationContext,
        VfFailure,
        VfHttpClient,
        VfHttpErrorCode,
        VfHttpProgressClient,
        VfHttpResponse,
        VfTransferDirection,
        VfTransferProgress,
        VfOwnerAttachment,
        VfOwnership,
        VfResourceDisposer,
        VfTarget,
        vfHttpCapability,
        vfHttpDownloadProgressCapability,
        vfHttpSessionCapability;
export 'package:vf_core/vf_core.dart'
    show
        VfBindingBuilder,
        VfKey,
        VfModule,
        VfRegistration,
        VfResolution,
        VfRuntime,
        VfScope,
        VfSessionGeneration;
export 'package:vf_diagnostics/vf_diagnostics.dart'
    show VfDiagnosticRegistry, VfDiagnostics, VfDiagnosticsConfig;
export 'package:vf_logger/vf_logger.dart'
    show
        VfLogger,
        VfLogLevel,
        VfLogRecord,
        VfLogSink,
        VfEventSink,
        VfConsoleLogSink;

export 'src/diagnostics/scope_inspection.dart'
    show VfScopeInspection, VfControllerInspectionUpdate;

part 'src/app_lifecycle_binding.dart';
part 'src/flutter_bootstrap.dart';
part 'src/flutter_capabilities.dart';
part 'src/flutter_diagnostic_writer.dart';
part 'src/inherited_scope.dart';
part 'src/owned_bottom_sheet_route.dart';
part 'src/owned_dialog_route.dart';
part 'src/presentation_host.dart';
part 'src/route_scope_binding.dart';
part 'src/scoped_presentation.dart';
part 'src/session_visibility_host.dart';
part 'src/theme_preferences.dart';
part 'src/vf_app.dart';
part 'src/vf_facade.dart';
part 'src/vf_flutter_router_mount.dart';
part 'src/vf_scope_binding.dart';

/// Package name used by the workspace skeleton.
const String vfFlutterPackageName = 'vf_flutter';

// Owns the mounted focus node and reports physical unmount to the host.
final class _SessionContent extends StatefulWidget {
  const _SessionContent({
    required super.key,
    required this.onDetach,
    required this.child,
  });

  final VoidCallback onDetach;
  final Widget child;

  @override
  State<_SessionContent> createState() => _SessionContentState();
}

final class _SessionContentState extends State<_SessionContent> {
  final _focus = FocusScopeNode();

  void withdrawFocus() {
    _focus.descendantsAreFocusable = false;
    _focus.canRequestFocus = false;
  }

  @override
  void dispose() {
    widget.onDetach();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusScope.withExternalFocusNode(
    focusScopeNode: _focus,
    child: widget.child,
  );
}
