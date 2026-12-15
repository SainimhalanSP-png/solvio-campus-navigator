import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:solvio/core/api.dart';
import 'package:solvio/core/theme.dart';
import 'package:solvio/map/campus_state.dart';
import 'package:solvio/map/graph.dart';
import 'package:solvio/map/map_view.dart';

/// The campus map must never shrink or slide away under the cards drawn on top of it.
void main() {
  late CampusGraph g;
  setUpAll(() {
    final j = jsonDecode(File('test/fixtures/demo_campus.json').readAsStringSync()) as Map<String, dynamic>;
    g = CampusGraph((j['graph'] as Map).cast<String, dynamic>(), asJsonList(j['pois']).map(Poi.fromJson).toList());
  });

  const screen = Size(400, 800);
  const covered = EdgeInsets.only(top: 180, bottom: 320); // instruction card and controls
  final visible = Rect.fromLTRB(0, covered.top, screen.width, screen.height - covered.bottom);

  Future<TransformationController> pump(WidgetTester t) async {
    final tc = TransformationController();
    t.view.physicalSize = screen;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: CampusMapView(graph: g, floor: 1, controller: tc, crowd: CrowdLevels.empty, reports: const [], obscured: covered, reduceMotion: true),
      ),
    ));
    await t.pump(const Duration(milliseconds: 400));
    return tc;
  }

  Rect mapRect(TransformationController tc) {
    final s = tc.value.getMaxScaleOnAxis();
    final o = tc.value.getTranslation();
    final size = g.bounds.size * kMapScale;
    return Rect.fromLTWH(o.x, o.y, size.width * s, size.height * s);
  }

  double fit() {
    final size = g.bounds.size * kMapScale;
    final w = visible.width / size.width, h = visible.height / size.height;
    return w < h ? w : h;
  }

  testWidgets('zooming far out (zoom button) stops at the visible area and stays in it', (t) async {
    final tc = await pump(t);
    tc.value = Matrix4.identity()..scaleByDouble(0.05, 0.05, 1, 1); // far smaller than allowed, top-left corner
    await t.pump(const Duration(milliseconds: 400));
    expect(tc.value.getMaxScaleOnAxis(), greaterThanOrEqualTo(fit() * 0.9 - 1e-9));
    final r = mapRect(tc);
    // Mostly inside the visible part, not under a card.
    final shown = r.intersect(visible);
    final need = (r.width < visible.width ? r.width : visible.width) * (r.height < visible.height ? r.height : visible.height);
    expect(shown.width * shown.height, greaterThan(need * 0.6));
  });

  testWidgets('a map dragged under the top card settles back', (t) async {
    final tc = await pump(t);
    tc.value = Matrix4.identity()
      ..translateByDouble(0, -5000, 0, 1)
      ..scaleByDouble(1, 1, 1, 1);
    await t.pump(const Duration(milliseconds: 400));
    final r = mapRect(tc);
    expect(r.overlaps(visible), isTrue);
    expect(r.intersect(visible).height, greaterThan(visible.height * 0.6));
  });

  testWidgets('a pinch-out gesture cannot shrink it under the cards', (t) async {
    final tc = await pump(t);
    final c = visible.center;
    final a = await t.startGesture(c + const Offset(-150, 0));
    final b = await t.startGesture(c + const Offset(150, 0));
    for (var i = 0; i < 10; i++) {
      await a.moveBy(const Offset(14, 0));
      await b.moveBy(const Offset(-14, 0));
      await t.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await t.pump(const Duration(milliseconds: 400));
    expect(tc.value.getMaxScaleOnAxis(), greaterThanOrEqualTo(fit() * 0.9 - 1e-9));
    expect(mapRect(tc).overlaps(visible), isTrue);
  });
}
