final class CacheEntry {
  const CacheEntry(this.value, this.expiresAt);

  final Object? value;
  final DateTime? expiresAt;

  bool isExpiredAt(DateTime now) {
    final deadline = expiresAt;
    return deadline != null && !now.isBefore(deadline);
  }
}
