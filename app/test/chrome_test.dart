import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:solvio/shell/shell_chrome.dart';
import 'package:solvio/ui/components.dart';

Widget _app(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('Bleed widens the row highlight but keeps the text where it was', (t) async {
    await t.pumpWidget(_app(Padding(
      padding: const EdgeInsets.all(16),
      child: Column(children: [
        const ListTile(key: Key('plain'), contentPadding: EdgeInsets.zero, title: Text('Plain')),
        Bleed(child: ListTile(key: const Key('bled'), contentPadding: tileInset, title: const Text('Bled'), onTap: () {})),
      ]),
    )));
    expect(t.getTopLeft(find.text('Bled')).dx, t.getTopLeft(find.text('Plain')).dx);
    expect(t.getSize(find.byKey(const Key('bled'))).width, t.getSize(find.byKey(const Key('plain'))).width + 16);
    // Still tappable, still the same height slot.
    await t.tap(find.text('Bled'));
    expect(t.takeException(), isNull);
  });

  testWidgets('Bleed works inside dialogs, which measure their content first', (t) async {
    await t.pumpWidget(_app(Builder(
      builder: (context) => TextButton(
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => AlertDialog(content: Column(mainAxisSize: MainAxisSize.min, children: [
            Bleed(child: ListTile(contentPadding: tileInset, title: const Text('Row in a dialog'), onTap: () {})),
          ])),
        ),
        child: const Text('open'),
      ),
    )));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('Row in a dialog'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a new-notification banner opens, closes with ×, and leaves by itself', (t) async {
    var opened = 0;
    await t.pumpWidget(_app(Builder(
      builder: (context) => TextButton(
        onPressed: () => showNoticeBanner(context, icon: Icons.grade_outlined, title: 'New mark in CS301', body: 'Quiz 2: 18/20', onOpen: () => opened++),
        child: const Text('arrive'),
      ),
    )));
    await t.tap(find.text('arrive'));
    await t.pumpAndSettle();
    expect(find.text('New mark in CS301'), findsOneWidget);
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    expect(find.text('New mark in CS301'), findsNothing);

    await t.tap(find.text('arrive'));
    await t.pumpAndSettle();
    await t.tap(find.text('Quiz 2: 18/20'));
    await t.pumpAndSettle();
    expect(opened, 1);
    expect(find.text('New mark in CS301'), findsNothing);

    await t.tap(find.text('arrive'));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 7));
    await t.pumpAndSettle();
    expect(find.text('New mark in CS301'), findsNothing);
    // Nothing is left on top of the page.
    await t.tap(find.text('arrive'));
    await t.pump(const Duration(seconds: 7));
    await t.pumpAndSettle();
  });

  testWidgets('the book loader draws at every size and in a busy button', (t) async {
    await t.pumpWidget(_app(Column(children: [
      const BookLoader(size: 20),
      const BookLoader(size: 44),
      const PageLoader(label: 'Loading…'),
      PrimaryButton(label: 'Save', onPressed: () => Future.delayed(const Duration(seconds: 1))),
    ])));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Loading…'), findsOneWidget);
    await t.tap(find.text('Save'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(BookLoader), findsNWidgets(4));
    await t.pump(const Duration(seconds: 2));
    expect(find.text('Save'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
