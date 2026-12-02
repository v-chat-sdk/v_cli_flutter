enum FlutterMachineEventKind { start, started, webLaunchUrl, debugPort, stop }

/// A typed signal from one Flutter run. Debug endpoints belong to the private
/// host callback and must never be written to project files or public output.
final class FlutterMachineEvent {
  const FlutterMachineEvent.lifecycle(this.kind, this.appId)
    : webUrl = null,
      privateDebugEndpoint = null;

  const FlutterMachineEvent.webLaunchUrl(this.appId, Uri url)
    : kind = FlutterMachineEventKind.webLaunchUrl,
      webUrl = url,
      privateDebugEndpoint = null;

  const FlutterMachineEvent.debugPort(this.appId, Uri endpoint)
    : kind = FlutterMachineEventKind.debugPort,
      webUrl = null,
      privateDebugEndpoint = endpoint;

  final FlutterMachineEventKind kind;
  final String appId;
  final Uri? webUrl;
  final Uri? privateDebugEndpoint;
}
