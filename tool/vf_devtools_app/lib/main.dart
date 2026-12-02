import 'package:devtools_extensions/devtools_extensions.dart';
import 'package:vf_devtools_app/src/devtools_material.dart';

import 'src/devtools_connection_bridge.dart';

void main() {
  runApp(const VfDevToolsExtensionApp());
}

/// Root Flutter web app packaged for the `vf_devtools` DevTools extension.
final class VfDevToolsExtensionApp extends StatelessWidget {
  const VfDevToolsExtensionApp({super.key});

  @override
  Widget build(BuildContext context) =>
      const DevToolsExtension(child: DevToolsConnectionBridge());
}
