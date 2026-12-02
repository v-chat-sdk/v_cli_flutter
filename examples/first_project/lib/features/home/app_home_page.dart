import 'package:material_ui/material_ui.dart';

import 'package:first_project/framework/vf.dart';

import 'app_home_controller.dart';
import 'demo_chats_tab.dart';
import 'demo_home_tab.dart';
import 'demo_settings_tab.dart';

final class AppHomePage extends StatelessWidget {
  const AppHomePage({super.key, required this.controller});

  final AppHomeController controller;

  @override
  Widget build(BuildContext context) {
    final profile = controller.profile;
    if (profile == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('First Project')),
        body: Center(
          child: VfWatch(
            builder: (_) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  controller.error.value ??
                      'Create a demo profile to get started.',
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: controller.openLogin,
                  child: const Text('Go to login'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return VfWatch(
      builder: (context) {
        final tab = controller.tab.value;
        return Scaffold(
          appBar: AppBar(title: const Text('First Project')),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  key: ValueKey(tab),
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
                  children: [
                    switch (tab) {
                      DemoTab.home => DemoHomeTab(
                        profile: profile,
                        checkIns: controller.counter.value,
                        onCheckIn: controller.addCheckIn,
                      ),
                      DemoTab.chats => const DemoChatsTab(),
                      DemoTab.settings => DemoSettingsTab(
                        profile: profile,
                        onEdit: controller.openLogin,
                      ),
                    },
                    if (controller.error.value case final error?) ...[
                      const SizedBox(height: 12),
                      Text(
                        error,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tab.index,
            onDestinationSelected: (index) =>
                controller.select(DemoTab.values[index]),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded),
                label: 'Home',
              ),
              NavigationDestination(
                icon: Icon(Icons.chat_bubble_outline),
                selectedIcon: Icon(Icons.chat_bubble),
                label: 'Chats',
              ),
              NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings_rounded),
                label: 'Settings',
              ),
            ],
          ),
        );
      },
    );
  }
}
