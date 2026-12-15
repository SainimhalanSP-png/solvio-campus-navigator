import 'dart:math' as math;

import '../map/graph.dart';

/// Campus search that forgives the way people actually type: typos ("libary"), synonyms ("toilet",
/// "canteen"), room numbers ("302", "room 302"), building codes ("SCI 201"), and intent words
/// ("nearest ATM", "places to eat").
class PlaceSearch {
  PlaceSearch(this.pois);
  final List<Poi> pois;

  static const _stop = {'the', 'a', 'an', 'to', 'in', 'at', 'of', 'is', 'where', 'find', 'me', 'my', 'places', 'place', 'some', 'for', 'go'};
  static const _nearWords = {'nearest', 'nearby', 'closest', 'near'};

  /// Words that mean a category, in many of the ways students say them.
  static const synonyms = <String, PoiCategory>{
    'toilet': PoiCategory.restroom, 'toilets': PoiCategory.restroom, 'washroom': PoiCategory.restroom, 'bathroom': PoiCategory.restroom,
    'restroom': PoiCategory.restroom, 'restrooms': PoiCategory.restroom, 'wc': PoiCategory.restroom, 'loo': PoiCategory.restroom,
    'food': PoiCategory.food, 'eat': PoiCategory.food, 'canteen': PoiCategory.food, 'cafeteria': PoiCategory.food, 'cafe': PoiCategory.food,
    'coffee': PoiCategory.food, 'lunch': PoiCategory.food, 'mess': PoiCategory.food, 'snacks': PoiCategory.food,
    'atm': PoiCategory.atm, 'cash': PoiCategory.atm, 'bank': PoiCategory.atm, 'money': PoiCategory.atm,
    'medical': PoiCategory.firstAid, 'doctor': PoiCategory.firstAid, 'nurse': PoiCategory.firstAid, 'clinic': PoiCategory.firstAid,
    'firstaid': PoiCategory.firstAid, 'health': PoiCategory.firstAid, 'sick': PoiCategory.firstAid,
    'print': PoiCategory.printing, 'printer': PoiCategory.printing, 'printing': PoiCategory.printing, 'xerox': PoiCategory.printing,
    'photocopy': PoiCategory.printing, 'copy': PoiCategory.printing,
    'water': PoiCategory.water, 'drink': PoiCategory.water, 'fountain': PoiCategory.water,
    'study': PoiCategory.studySpace, 'quiet': PoiCategory.studySpace, 'silent': PoiCategory.studySpace,
    'library': PoiCategory.library, 'books': PoiCategory.library,
    'lab': PoiCategory.lab, 'labs': PoiCategory.lab, 'laboratory': PoiCategory.lab,
    'parking': PoiCategory.parking, 'car': PoiCategory.parking, 'bus': PoiCategory.busStop, 'shuttle': PoiCategory.busStop,
    'gym': PoiCategory.sports, 'sports': PoiCategory.sports, 'football': PoiCategory.sports,
    'shop': PoiCategory.shop, 'store': PoiCategory.shop, 'stationery': PoiCategory.shop,
    'office': PoiCategory.office, 'staff': PoiCategory.office, 'auditorium': PoiCategory.auditorium, 'hall': PoiCategory.auditorium,
    'classroom': PoiCategory.classroom, 'class': PoiCategory.classroom,
  };

  static String norm(String s) => s.toLowerCase().replaceAll('&', ' and ').replaceAll(RegExp(r"[^a-z0-9 ]"), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  static List<String> tokens(String s) => norm(s).split(' ').where((t) => t.isNotEmpty).toList();

  /// Parsed query.
  static SearchQuery parse(String raw) {
    final all = tokens(raw);
    final near = all.any(_nearWords.contains);
    final words = all.where((t) => !_stop.contains(t) && !_nearWords.contains(t) && t != 'room' && t != 'rm').toList();
    final cats = <PoiCategory>{
      for (final w in words)
        if (synonyms[w] != null) synonyms[w]!,
      if (norm(raw).contains('first aid')) PoiCategory.firstAid,
    };
    return SearchQuery(raw, words, cats, near);
  }

  List<SearchHit> search(String raw, {PoiCategory? category, int? floor, bool accessibleOnly = false, int limit = 40}) {
    final q = parse(raw);
    if (q.words.isEmpty && category == null) return const [];
    final hits = <SearchHit>[];
    for (final p in pois) {
      if (category != null && p.category != category) continue;
      if (floor != null && p.floor != floor) continue;
      if (accessibleOnly && !(p.accessible || p.accessibleEntrance)) continue;
      final s = q.words.isEmpty ? 0.5 : score(p, q);
      if (s > 0.3) hits.add(SearchHit(p, s));
    }
    hits.sort((a, b) => b.score.compareTo(a.score));
    return hits.take(limit).toList();
  }

  static double score(Poi p, SearchQuery q) {
    final fields = <String>[
      p.name,
      if (p.roomNumber != null) p.roomNumber!,
      p.building,
      if (p.buildingCode != null) p.buildingCode!,
      ...p.keywords,
    ].map(norm).toList();
    final fieldTokens = fields.expand((f) => f.split(' ')).where((t) => t.isNotEmpty).toSet();
    final code = norm(p.buildingCode ?? '');
    final room = norm(p.roomNumber ?? '');

    var total = 0.0;
    for (final w in q.words) {
      var best = 0.0;
      if (q.categories.contains(p.category) && synonyms[w] == p.category) best = 0.95;
      if (room.isNotEmpty && w == room) best = math.max(best, 1.0);
      if (code.isNotEmpty && w == code) best = math.max(best, 0.9);
      for (final t in fieldTokens) {
        if (t == w) {
          best = math.max(best, 1.0);
        } else if (t.startsWith(w) && w.length >= 2) {
          best = math.max(best, 0.8);
        } else if (w.length >= 3 && t.contains(w)) {
          best = math.max(best, 0.6);
        } else if (w.length >= 4 && t.length >= 4) {
          final d = editDistance(w, t, max: 2);
          if (d == 1) best = math.max(best, 0.65);
          if (d == 2 && w.length >= 7) best = math.max(best, 0.45);
        }
      }
      total += best;
    }
    var s = total / q.words.length;
    // Exact full-name and building+room matches ("sci 201") rank first.
    final joined = q.words.join(' ');
    if (norm(p.name) == joined) s += 0.3;
    if (code.isNotEmpty && room.isNotEmpty && (joined == '$code $room' || joined == '$code$room')) s += 0.5;
    if (p.category == PoiCategory.block && q.words.length == 1 && (q.words.first == code || norm(p.name).startsWith(q.words.first))) s += 0.2;
    return s;
  }

  /// A corrected query when the words look like typos of real place names ("libary blok" → "library block"),
  /// or null when nothing better is known.
  String? didYouMean(String raw) {
    final q = parse(raw);
    if (q.words.isEmpty) return null;
    final vocab = <String>{
      for (final p in pois) ...[...tokens(p.name), ...tokens(p.building), if (p.buildingCode != null) norm(p.buildingCode!), ...p.keywords.expand(tokens)],
      ...synonyms.keys,
    }..removeWhere((t) => t.length < 3);
    var changed = false;
    final out = <String>[];
    for (final w in q.words) {
      if (vocab.contains(w) || RegExp(r'^\d').hasMatch(w) || w.length < 3) {
        out.add(w);
        continue;
      }
      String? best;
      var bestD = w.length <= 4 ? 2 : 3;
      for (final t in vocab) {
        final d = editDistance(w, t, max: bestD);
        if (d < bestD || d == bestD && best == null && d <= (w.length <= 4 ? 1 : 2)) {
          bestD = d;
          best = t;
        }
      }
      if (best != null) {
        out.add(best);
        changed = true;
      } else {
        out.add(w);
      }
    }
    return changed ? out.join(' ') : null;
  }

  /// Bounded Levenshtein distance (returns max+1 when it's clearly further).
  static int editDistance(String a, String b, {int max = 2}) {
    if ((a.length - b.length).abs() > max) return max + 1;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, 0);
      cur[0] = i;
      var rowMin = cur[0];
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        cur[j] = math.min(math.min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
        rowMin = math.min(rowMin, cur[j]);
      }
      if (rowMin > max) return max + 1;
      prev = cur;
    }
    return prev[b.length];
  }
}

class SearchQuery {
  final String raw;
  final List<String> words;
  final Set<PoiCategory> categories;
  final bool nearest;
  const SearchQuery(this.raw, this.words, this.categories, this.nearest);

  bool get asksNextClass {
    final n = PlaceSearch.norm(raw);
    return n.contains('next class') || n.contains('my class') || n.contains('next lecture') || n == 'class';
  }
}

class SearchHit {
  final Poi poi;
  final double score;
  const SearchHit(this.poi, this.score);
}
