/// A probe failure whose message contains only host-authored text.
final class ProbeFailure implements Exception {
  const ProbeFailure(this.message);

  final String message;
}
