import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:vf_core/vf_core.dart';

import 'owned_watch.dart';
import 'selected_watch.dart';
import 'vf_controller.dart';

/// Selective Flutter rebuild boundary backed directly by [SignalBuilder].
final class VfWatch extends StatelessWidget {
  /// Rebuilds only this subtree when signals read in [builder] or listed in
  /// [dependencies] change.
  const VfWatch({
    super.key,
    required this.builder,
    this.dependencies = const [],
  });

  /// Rebuilds this widget when the pure [select] projection of [source]
  /// changes by Signals equality.
  ///
  /// The [builder] receives a cached value. Use a selector such as
  /// `(map) => (map.containsKey(key), map[key])` when a missing key differs
  /// from a present null. The caller retains ownership of [source].
  static Widget select<S, T>({
    Key? key,
    required ReadonlySignal<S> source,
    required T Function(S value) select,
    required Widget Function(BuildContext context, T value) builder,
  }) => SelectedWatch<S, T>(
    key: key,
    source: source,
    select: select,
    builder: builder,
  );

  /// Binds a reactive page to its scope's controller registration.
  ///
  /// [visibility] belongs to the host and represents the exact entry's
  /// eligibility to paint, including the selected branch of a retained shell.
  /// A retired entry closes scope admission at logical removal. The watch
  /// withdraws its presentation and the scope owns disposal after detachment.
  /// Core shares concurrent controller acquisition. A new mount can retry a
  /// failed factory. Once acquired, the controller shares its init outcome
  /// for the lifetime of the owner.
  static Widget owned<C extends VfController>({
    Key? key,
    required VfScope scope,
    required VfKey<C> controllerKey,
    required ValueListenable<bool> visibility,
    required WidgetBuilder loading,
    required Widget Function(BuildContext, Object) error,
    required Widget Function(BuildContext, C) builder,
    List<ReadonlySignal<Object?>> dependencies = const [],
  }) => OwnedWatch<C>(
    key: key,
    scope: scope,
    controllerKey: controllerKey,
    visibility: visibility,
    loading: loading,
    error: error,
    builder: builder,
    dependencies: dependencies,
  );

  /// Widget builder whose synchronous signal reads are automatically tracked.
  final Widget Function(BuildContext context) builder;

  /// Optional explicit signals to track even if not read during [builder].
  final List<ReadonlySignal<Object?>> dependencies;

  @override
  Widget build(BuildContext context) =>
      SignalBuilder(dependencies: dependencies, builder: builder);
}
