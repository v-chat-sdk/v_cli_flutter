part of '../vf_flutter.dart';

/// Typed navigation capabilities used by the Flutter composition host.
abstract final class VfFlutterCapabilities {
  static const router = VfCapabilityKey<VfRouter>('navigation');
  static const routerMount = VfCapabilityKey<VfFlutterRouterMount>(
    'navigation.flutter_mount',
  );
}
