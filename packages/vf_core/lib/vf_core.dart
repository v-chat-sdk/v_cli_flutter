import 'dart:async';
import 'dart:collection';
import 'dart:convert' show base64Url;
import 'dart:math';

import 'package:vf_contracts/vf_contracts.dart';

export 'src/sync_coordinator.dart';
export 'src/sync_retry_policy.dart';

part 'src/binding_builder.dart';
part 'src/dependency_key.dart';
part 'src/module_declaration.dart';
part 'src/module_order.dart';
part 'src/owned_resource.dart';
part 'src/registration.dart';
part 'src/resolution_attempt.dart';
part 'src/resolution_waiter.dart';
part 'src/scope_snapshot.dart';
part 'src/session_authority.dart';
part 'src/session_generation.dart';
part 'src/sync_resolution.dart';
part 'src/vf_runtime.dart';
part 'src/vf_scope.dart';

/// Package name used by the workspace skeleton.
const String vfCorePackageName = 'vf_core';
