import 'package:material_ui/material_ui.dart';

import '../../framework/vf.dart';
import '../../utils/app_preferences_menu.dart';
import '../../utils/app_translations.dart';
import '../products/products_route.dart';

final class CliDemoHomePage extends StatefulWidget {
  const CliDemoHomePage({super.key});

  @override
  State<CliDemoHomePage> createState() => _CliDemoHomePageState();
}

class _CliDemoHomePageState extends State<CliDemoHomePage> {
  static const _recipe =
      'vf generate page products --path /products --pattern async-list --dry-run';

  bool _openingProducts = false;

  Future<void> _openProducts() async {
    if (_openingProducts) return;
    setState(() => _openingProducts = true);

    try {
      final router = await VfScopeBinding.of(context)
          .findAsync(VfRouterModule.routerKey);
      if (!mounted) return;
      await router.pushTyped<void>(const ProductsRoute());
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_label(context, 'demo.openError'))),
      );
    } finally {
      if (mounted) setState(() => _openingProducts = false);
    }
  }

  String _label(BuildContext context, String key) => appLocalizedLabel(
    key,
    languageTag: Localizations.localeOf(context).toLanguageTag(),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final text = theme.textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('VF CLI Demo'),
        actions: const [AppPreferencesMenu(), SizedBox(width: 8)],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 40, 24, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Icon(
                        Icons.terminal_rounded,
                        color: colors.onPrimaryContainer,
                        size: 30,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    _label(context, 'demo.heading'),
                    style: text.headlineLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _label(context, 'demo.summary'),
                    style: text.bodyLarge?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _openingProducts ? null : _openProducts,
                    icon: const Icon(Icons.list_alt_rounded),
                    label: Text(_label(context, 'demo.open')),
                  ),
                  const SizedBox(height: 32),
                  Text(_label(context, 'demo.recipe'), style: text.titleMedium),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: SelectableText(
                      _recipe,
                      textDirection: TextDirection.ltr,
                      style: text.bodyMedium?.copyWith(fontFamily: 'monospace'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
