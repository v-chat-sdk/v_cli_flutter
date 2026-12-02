import 'log_record.dart';

/// Application-owned admission rules for one environment.
final class VfObservabilityPolicy {
  const VfObservabilityPolicy({
    this.enabled = true,
    this.minimum,
    this.categoryMinimum = const {},
    this.namespaceMinimum = const {},
    this.eventMinimum = const {},
    this.disabledCategories = const {},
    this.disabledNamespaces = const {},
    this.disabledEvents = const {},
  });

  final bool enabled;
  final VfLogLevel? minimum;
  final Map<String, VfLogLevel> categoryMinimum;
  final Map<String, VfLogLevel> namespaceMinimum;
  final Map<String, VfLogLevel> eventMinimum;
  final Set<String> disabledCategories;
  final Set<String> disabledNamespaces;
  final Set<String> disabledEvents;

  bool allows(
    VfLogLevel level,
    String category,
    String event, {
    String? namespace,
    VfLogLevel fallback = VfLogLevel.debug,
  }) {
    if (!enabled ||
        disabledCategories.contains(category) ||
        disabledNamespaces.contains(namespace) ||
        disabledEvents.contains(event)) {
      return false;
    }
    final threshold =
        eventMinimum[event] ??
        namespaceMinimum[namespace] ??
        categoryMinimum[category] ??
        minimum ??
        fallback;
    return level.index >= threshold.index;
  }
}
