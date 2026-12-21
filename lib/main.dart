import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

void main() {
  runApp(const ProviderScope(child: NoteEieiApp()));
}

class NoteEieiApp extends StatelessWidget {
  const NoteEieiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'NoteEiei',
      home: Scaffold(
        appBar: AppBar(title: const Text('NoteEiei')),
        body: const SizedBox.expand(),
      ),
    );
  }
}
