import 'package:vf_devtools_app/src/devtools_material.dart';

/// Read-only, depth- and entry-bounded renderer for redacted JSON values.
final class BoundedValueView extends StatelessWidget {
  const BoundedValueView({
    super.key,
    required this.value,
    this.depth = 0,
    this.maxDepth = 4,
    this.maxEntries = 32,
    this.maxStringLength = 240,
  });

  final Object? value;
  final int depth;
  final int maxDepth;
  final int maxEntries;
  final int maxStringLength;

  @override
  Widget build(BuildContext context) {
    final textStyle = Theme.of(context).textTheme.bodySmall
        ?.copyWith(fontFamily: 'monospace');
    if (value == null || value is bool || value is num) {
      return SelectableText('$value', style: textStyle);
    }
    if (value is String) {
      return SelectableText(_truncateString(value as String), style: textStyle);
    }
    if (depth >= maxDepth) {
      return Text(
        '[max depth reached]',
        style: textStyle?.copyWith(fontStyle: FontStyle.italic),
      );
    }
    if (value is Map<Object?, Object?>) {
      return _buildMap(context, value as Map<Object?, Object?>, textStyle);
    }
    if (value is List<Object?>) {
      return _buildList(context, value as List<Object?>, textStyle);
    }
    return SelectableText(_truncateString('$value'), style: textStyle);
  }

  Widget _buildMap(
    BuildContext context,
    Map<Object?, Object?> map,
    TextStyle? textStyle,
  ) {
    if (map.isEmpty) {
      return Text('{}', style: textStyle);
    }
    final keys = map.keys.map((key) => '$key').toList(growable: false)..sort();
    final visibleKeys = keys.take(maxEntries).toList(growable: false);
    final omitted = keys.length - visibleKeys.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final key in visibleKeys)
          Padding(
            padding: EdgeInsets.only(left: depth == 0 ? 0 : 12, bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$key: ',
                  style: textStyle?.copyWith(fontWeight: FontWeight.w600),
                ),
                Expanded(
                  child: BoundedValueView(
                    value: map[key],
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    maxEntries: maxEntries,
                    maxStringLength: maxStringLength,
                  ),
                ),
              ],
            ),
          ),
        if (omitted > 0)
          Padding(
            padding: EdgeInsets.only(left: depth == 0 ? 0 : 12),
            child: Text(
              '... +$omitted more entries (bounded)',
              style: textStyle?.copyWith(fontStyle: FontStyle.italic),
            ),
          ),
      ],
    );
  }

  Widget _buildList(
    BuildContext context,
    List<Object?> list,
    TextStyle? textStyle,
  ) {
    if (list.isEmpty) {
      return Text('[]', style: textStyle);
    }
    final visibleCount = list.length < maxEntries ? list.length : maxEntries;
    final omitted = list.length - visibleCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var index = 0; index < visibleCount; index++)
          Padding(
            padding: EdgeInsets.only(left: depth == 0 ? 0 : 12, bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('[$index] ', style: textStyle),
                Expanded(
                  child: BoundedValueView(
                    value: list[index],
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    maxEntries: maxEntries,
                    maxStringLength: maxStringLength,
                  ),
                ),
              ],
            ),
          ),
        if (omitted > 0)
          Padding(
            padding: EdgeInsets.only(left: depth == 0 ? 0 : 12),
            child: Text(
              '... +$omitted more items (bounded)',
              style: textStyle?.copyWith(fontStyle: FontStyle.italic),
            ),
          ),
      ],
    );
  }

  String _truncateString(String raw) {
    if (raw.length <= maxStringLength) return raw;
    return '${raw.substring(0, maxStringLength)}... [truncated]';
  }
}
