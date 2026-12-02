import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:v_cli_flutter/v_cli_flutter.dart';
import 'package:v_platform/v_platform.dart';
import 'package:vf_commerce/app/commerce_catalog_page.dart';
import 'package:vf_commerce/features/catalog/catalog_module.dart';
import 'package:vf_commerce/features/session/session_module.dart';
import 'package:vf_storage/vf_storage.dart';

import 'support/catalog_test_preferences.dart';

void main() {
  testWidgets('every catalog item renders a decodable bundled product image', (
    tester,
  ) async {
    final runtime = await tester.runAsync(VfRuntime.start);
    final router = VfGoRouterAdapter(parent: runtime!.root, routes: []);
    final session = CommerceSession(
      runtime: runtime,
      store: openVfSqliteFencedStore(':memory:'),
      environment: 'dev',
      preferences: CatalogTestPreferences(),
    );
    addTearDown(runtime.close);
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: CommerceCatalogPage(session: session, router: router),
      ),
    );

    final images = tester.widgetList<VPlatformImageBuilder>(
      find.byType(VPlatformImageBuilder),
    );
    expect(
      images.map((image) => image.source.assetsPath),
      commerceCatalog.map((item) => 'assets/catalog/${item.sku}.png'),
    );
    for (final image in images) {
      final path = image.source.assetsPath!;
      expect(image.source.fullNetworkUrl, isNull);
      expect(image.semanticLabel, isNotEmpty);
      await tester.runAsync(() async {
        final data = await rootBundle.load(path);
        final codec = await ui.instantiateImageCodec(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        try {
          final frame = await codec.getNextFrame();
          expect(frame.image.width, greaterThan(40));
          expect(frame.image.height, greaterThan(40));
          frame.image.dispose();
        } finally {
          codec.dispose();
        }
      });
    }
  });
}
