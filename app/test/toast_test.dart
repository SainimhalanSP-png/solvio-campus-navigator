import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:solvio/ui/components.dart';

void main() {
  testWidgets('a toast with an Undo button goes away on its own and never blocks taps', (tester) async {
    var undone = 0, tapped = 0;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating)),
      home: Scaffold(
        bottomNavigationBar: SizedBox(height: 80, child: Center(child: TextButton(onPressed: () => tapped++, child: const Text('Tab')))),
        body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => toast(c, 'Deleted', actionLabel: 'Undo', onAction: () => undone++), child: const Text('Go')))),
      ),
    ));
    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('Undo'), findsNothing, reason: 'tapping Undo closes it');

    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    expect(find.text('Deleted'), findsNothing, reason: 'it times out by itself');
    await tester.tap(find.text('Tab'));
    expect(tapped, 1);

    await tester.tap(find.text('Go'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('Deleted'), findsNothing, reason: 'the × closes it');
  });

  testWidgets('bottom panels have a working × and never cover the whole app', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (c) => Column(children: [
              TextButton(onPressed: () => showAppSheet(c, builder: (_) => Column(children: [for (var i = 0; i < 80; i++) Text('Row $i')])), child: const Text('Long')),
              TextButton(
                onPressed: () => showAppSheet(c, scroll: false, builder: (_) => Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text('Pick'),
                      Flexible(child: ListView(shrinkWrap: true, children: [for (var i = 0; i < 80; i++) Text('Item $i')])),
                    ])),
                child: const Text('List'),
              ),
            ])),
      ),
    ));
    final screen = tester.view.physicalSize.height / tester.view.devicePixelRatio;

    await tester.tap(find.text('Long'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final sheet = tester.getRect(find.byType(BottomSheet));
    expect(sheet.height, lessThanOrEqualTo(screen * 0.85 + 1));
    expect(find.byTooltip('Close'), findsOneWidget);
    // The × stays visible after scrolling the content.
    await tester.drag(find.text('Row 5'), const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);

    // Tapping the part of the app still showing above the panel closes it too.
    await tester.tap(find.text('Long'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(200, 40));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);

    // Panels with their own list lay out without errors.
    await tester.tap(find.text('List'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Pick'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
  });
}
