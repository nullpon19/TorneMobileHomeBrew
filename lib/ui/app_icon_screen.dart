/// App icon selection UI (plan 173 + Katte-ban default).
///
/// The settings tile hides itself completely on platforms where
/// runtime launcher-icon switching is unsupported (desktop and
/// Fire TV / Android TV).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_icon.dart';
import '../app/providers.dart';
import 'app_typography.dart';

String _choiceNote(AppIconChoice choice) => switch (choice) {
  AppIconChoice.katte => 'デフォルト (勝手版)',
  AppIconChoice.newIcon => 'フォーク元デフォルト (3D)',
  AppIconChoice.illustration => '先代のイラストアイコン',
  AppIconChoice.legacy => 'ナスカ以前のアイコン',
};

class _IconPreview extends StatelessWidget {
  const _IconPreview(this.choice, {required this.size});

  final AppIconChoice choice;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.22),
      child: Image.asset(choice.previewAsset, width: size, height: size),
    );
  }
}

/// Settings-screen tile for switching the launcher icon.
/// Renders nothing on platforms where [AppIconSwitcher.isSupported]
/// is `false`.
class AppIconSetting extends ConsumerWidget {
  const AppIconSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final switcher = ref.watch(appIconSwitcherProvider);
    if (!switcher.isSupported) return const SizedBox.shrink();
    final choice = ref.watch(appIconChoiceProvider);
    return ListTile(
      leading: _IconPreview(choice, size: 40),
      title: const Text('アプリアイコン'),
      subtitle: Text('現在: ${choice.label}'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const AppIconScreen()),
      ),
    );
  }
}

/// Picker screen listing the four bundled launcher icons.
class AppIconScreen extends ConsumerWidget {
  const AppIconScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(appIconChoiceProvider);
    return AppGothicScope(
      child: Scaffold(
        appBar: AppBar(title: const Text('アプリアイコン')),
        body: ListView(
          children: [
            for (final choice in AppIconChoice.values)
              ListTile(
                leading: _IconPreview(choice, size: 48),
                title: Text(choice.label),
                subtitle: Text(_choiceNote(choice)),
                trailing: current == choice ? const Icon(Icons.check) : null,
                selected: current == choice,
                onTap: () => _select(context, ref, choice),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '選んだアイコンはホーム画面のアイコンに反映されます。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _select(
    BuildContext context,
    WidgetRef ref,
    AppIconChoice choice,
  ) async {
    final applied = await ref.read(appIconChoiceProvider.notifier).set(choice);
    if (!context.mounted) return;
    if (ref.read(appIconSwitcherProvider).isSupported && !applied) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('アイコンを変更できませんでした')));
    }
  }
}
