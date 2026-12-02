import 'package:flutter/widgets.dart';
import 'package:signals_flutter/signals_flutter.dart';

/// Holds one native computed and listens only to its selected value.
final class SelectedWatch<S, T> extends StatefulWidget {
  const SelectedWatch({
    super.key,
    required this.source,
    required this.select,
    required this.builder,
  });

  final ReadonlySignal<S> source;
  final T Function(S value) select;
  final Widget Function(BuildContext context, T value) builder;

  @override
  State<SelectedWatch<S, T>> createState() => _SelectedWatchState<S, T>();
}

final class _SelectedWatchState<S, T> extends State<SelectedWatch<S, T>> {
  late T _value;
  EffectCleanup? _detach;
  Object? _binding;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(SelectedWatch<S, T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.source, widget.source) ||
        !identical(oldWidget.select, widget.select)) {
      _bind();
    }
  }

  void _bind() {
    final previous = _detach;
    final previousBinding = _binding;
    final binding = _binding = Object();
    final source = widget.source;
    final select = widget.select;
    final selection = computed(() => select(source.value));
    try {
      // The native subscription evaluates the cold computed outside the
      // widget's builder. Flutter only sees the cached projection.
      var initializing = true;
      final unsubscribe = selection.subscribe((value) {
        if (!identical(_binding, binding)) return;
        if (initializing) {
          _value = value;
        } else {
          setState(() => _value = value);
        }
      });
      initializing = false;
      _detach = () {
        unsubscribe();
        selection.dispose();
      };
    } catch (_) {
      _binding = previousBinding;
      selection.dispose();
      rethrow;
    }
    previous?.call();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _value);

  @override
  void dispose() {
    _binding = null;
    _detach?.call();
    super.dispose();
  }
}
