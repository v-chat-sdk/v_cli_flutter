import 'package:material_ui/material_ui.dart';
import 'package:v_platform/v_platform.dart';

final class CommerceProductImage extends StatelessWidget {
  const CommerceProductImage({
    super.key,
    required this.sku,
    required this.label,
  });

  final String sku;
  final String label;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: VPlatformImageBuilder(
      source: VPlatformFile.fromAssets(assetsPath: 'assets/catalog/$sku.png'),
      semanticLabel: label,
      width: 48,
      height: 48,
      errorBuilder: (_, _, _) => const SizedBox.square(
        dimension: 48,
        child: Icon(Icons.image_not_supported_outlined),
      ),
    ),
  );
}
