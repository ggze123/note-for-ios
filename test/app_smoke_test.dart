import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noteeiei/main.dart';

void main() {
  testWidgets('NoteEieiApp renders title in ProviderScope', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: NoteEieiApp()));
    expect(find.text('NoteEiei'), findsOneWidget);
  });
}
