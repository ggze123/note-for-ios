import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/theme/app_theme.dart';
import 'features/editor/presentation/editor_screen.dart';
import 'features/editor/state/editor_controller.dart';

void main() {
  runApp(const ProviderScope(child: NoteEieiApp()));
}

class NoteEieiApp extends ConsumerWidget {
  const NoteEieiApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(
      editorControllerProvider.select((s) => s.themeMode),
    );

    return MaterialApp(
      title: 'NoteEiei',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: const EditorScreen(),
    );
  }
}
