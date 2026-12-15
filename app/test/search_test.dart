import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:solvio/core/api.dart';
import 'package:solvio/map/graph.dart';
import 'package:solvio/search/fuzzy.dart';

void main() {
  late PlaceSearch s;

  setUpAll(() {
    final j = jsonDecode(File('test/fixtures/demo_campus.json').readAsStringSync()) as Map<String, dynamic>;
    s = PlaceSearch(asJsonList(j['pois']).map(Poi.fromJson).toList());
  });

  String top(String q) => s.search(q).first.poi.id;

  test('room numbers', () {
    expect(top('Room 201'), 'sci-201');
    expect(top('201'), 'sci-201');
    expect(top('sci 301'), 'sci-301');
  });

  test('building names and codes', () {
    expect(top('Library'), anyOf('lib-block', 'lib-desk'));
    expect(top('ENG'), 'eng-block');
  });

  test('typos', () {
    expect(top('libary'), anyOf('lib-block', 'lib-desk', 'lib-stacks'));
    expect(top('audtorium'), 'aud-main');
  });

  test('synonyms and intent words', () {
    expect(s.search('nearest toilet').first.poi.category, PoiCategory.restroom);
    expect(s.search('places to eat').first.poi.category, PoiCategory.food);
    expect(s.search('Nearest ATM').first.poi.category, PoiCategory.atm);
    expect(PlaceSearch.parse('nearest ATM').nearest, isTrue);
    expect(s.search('computer labs').first.poi.category, PoiCategory.lab);
  });

  test('next class intent', () {
    expect(PlaceSearch.parse('My next class').asksNextClass, isTrue);
  });

  test('edit distance', () {
    expect(PlaceSearch.editDistance('libary', 'library'), 1);
    expect(PlaceSearch.editDistance('abc', 'xyzxyz'), 3);
  });

  test('did you mean', () {
    expect(s.didYouMean('libary'), 'library');
    expect(s.didYouMean('audtorium'), 'auditorium');
    expect(s.didYouMean('library'), isNull);
    expect(s.didYouMean('201'), isNull);
  });

  test('filters', () {
    expect(s.search('', category: PoiCategory.restroom).every((h) => h.poi.category == PoiCategory.restroom), isTrue);
    expect(s.search('201', floor: 0).any((h) => h.poi.id == 'sci-201'), isFalse);
    expect(s.search('toilet', accessibleOnly: true).every((h) => h.poi.accessible || h.poi.accessibleEntrance), isTrue);
  });
}
