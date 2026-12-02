part of '../vf_flutter.dart';

/// The Flutter mount supplied by the same activation that owns [VfRouter].
abstract interface class VfFlutterRouterMount {
  RouterConfig<Object> get routerConfig;
}
