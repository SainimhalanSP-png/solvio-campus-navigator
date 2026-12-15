import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:solvio/core/session.dart';
import 'package:solvio/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  test('server address is normalised', () {
    final c = ProviderContainer(overrides: [prefsProvider.overrideWithValue(prefs)]);
    addTearDown(c.dispose);
    c.read(serverUrlProvider.notifier).set('  solvio.example.edu/// ');
    expect(c.read(serverUrlProvider), 'http://solvio.example.edu'); // tests run in debug mode
    c.read(serverUrlProvider.notifier).set('https://solvio.example.edu/');
    expect(c.read(serverUrlProvider), 'https://solvio.example.edu');
    expect(prefs.getString('server_url'), 'https://solvio.example.edu');
  });

  testWidgets('first launch shows the welcome screen', (tester) async {
    await tester.pumpWidget(ProviderScope(overrides: [prefsProvider.overrideWithValue(prefs)], child: const SolvioApp()));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.textContaining('Solvio'), findsWidgets);
  });
}
