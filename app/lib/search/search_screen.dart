import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../map/campus_state.dart';
import '../map/graph.dart';
import '../map/poi_style.dart';
import '../shell/destinations.dart';
import '../shell/shell_state.dart';
import '../ui/components.dart';
import 'fuzzy.dart';

/// One search box for the whole campus: rooms, buildings, facilities, "my next class", and app sections.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key, this.placesOnly = false});

  final bool placesOnly;

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _q = TextEditingController();
  String _query = '';
  PoiCategory? _category;
  int? _floor;
  bool _accessible = false;
  Timer? _debounce;

  @override
  void dispose() {
    _q.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  void _set(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 120), () => setState(() => _query = v));
  }

  void _remember(String q) {
    if (q.trim().length < 2) return;
    ref.read(apiProvider).post('/me/searches', {'query': q.trim()}).then((_) => ref.invalidate(myPlacesProvider)).catchError((_) {});
  }

  void _open(Poi p) {
    _remember(_query.isEmpty ? p.name : _query);
    Navigator.of(context).popUntil((r) => r.isFirst);
    showOnMap(ref, poiId: p.id);
  }

  void _navigate(Poi p) {
    _remember(_query.isEmpty ? p.name : _query);
    Navigator.of(context).popUntil((r) => r.isFirst);
    showOnMap(ref, poiId: p.id, navigate: true);
  }

  @override
  Widget build(BuildContext context) {
    final graph = ref.watch(campusProvider).valueOrNull;
    final session = ref.watch(sessionProvider);
    final parsed = PlaceSearch.parse(_query);
    final hits = graph == null ? const <SearchHit>[] : PlaceSearch(graph.pois).search(_query, category: _category, floor: _floor, accessibleOnly: _accessible);

    // Walking times for the top results, from the user's position.
    final times = <String, PlannedRoute>{};
    if (graph != null && hits.isNotEmpty) {
      final from = ref.watch(positionProvider)?.nodeId ?? graph.defaultStart;
      final planner = RoutePlanner(graph);
      final prefs = RoutePrefs.from(ref.watch(settingsProvider));
      final mode = ref.watch(settingsProvider).avoidStairs ? RouteMode.accessible : RouteMode.fastest;
      for (final h in hits.take(20)) {
        final r = h.poi.nodeId == null ? null : planner.plan(from, h.poi.nodeId!, mode, prefs);
        if (r != null) times[h.poi.id] = r;
      }
      if (parsed.nearest || parsed.categories.isNotEmpty && parsed.words.length <= 2) {
        hits.sort((a, b) => (times[a.poi.id]?.seconds ?? 1 << 30).compareTo(times[b.poi.id]?.seconds ?? 1 << 30));
      }
    }
    final sections = widget.placesOnly || session == null
        ? const <AppDestination>[]
        : appDestinations(session).where((d) => _query.length >= 2 && PlaceSearch.norm('${d.label} ${d.keywords}').contains(PlaceSearch.norm(_query))).toList();

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: Space.md),
          child: SearchField(
            controller: _q,
            autofocus: true,
            hint: widget.placesOnly ? 'Room, building or place' : 'Search rooms, places, classes, features',
            onChanged: _set,
            onSubmitted: (v) {
              if (hits.isNotEmpty) _open(hits.first.poi);
            },
            trailing: _q.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Clear',
                    onPressed: () {
                      _q.clear();
                      setState(() => _query = '');
                    }),
          ),
        ),
      ),
      body: graph == null
          ? const LoadingSkeleton()
          : ListView(padding: Space.page, children: [
              // Filters.
              SizedBox(
                height: 40,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  FilterChip(
                    label: const Text('Step-free'),
                    avatar: const Icon(Icons.accessible, size: 18),
                    selected: _accessible,
                    onSelected: (v) => setState(() => _accessible = v),
                  ),
                  const SizedBox(width: Space.sm),
                  PopupMenuButton<int?>(
                    tooltip: 'Floor',
                    onSelected: (f) => setState(() => _floor = f),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: null, child: Text('Any floor')),
                      for (final f in graph.allFloors) PopupMenuItem(value: f, child: Text(floorName(f))),
                    ],
                    child: Chip(
                      avatar: const Icon(Icons.layers_outlined, size: 18),
                      label: Text(_floor == null ? 'Any floor' : floorName(_floor!)),
                    ),
                  ),
                  const SizedBox(width: Space.sm),
                  for (final c in const [PoiCategory.classroom, PoiCategory.lab, PoiCategory.food, PoiCategory.restroom, PoiCategory.studySpace, PoiCategory.office])
                    Padding(
                      padding: const EdgeInsets.only(right: Space.sm),
                      child: ChoiceChip(
                        label: Text(PoiStyle.of(c).label),
                        selected: _category == c,
                        onSelected: (v) => setState(() => _category = v ? c : null),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: Space.md),
              if (_query.isEmpty && _category == null) ..._idle(context, graph) else ...[
                if (parsed.asksNextClass && session != null) _NextClassResult(session: session, onOpen: (poiId) {
                  Navigator.of(context).popUntil((r) => r.isFirst);
                  showOnMap(ref, poiId: poiId, navigate: true);
                }),
                for (final d in sections)
                  ListTile(
                    leading: IconTile(d.icon),
                    title: Text(d.label),
                    subtitle: const Text('Open'),
                    onTap: () => Navigator.of(context).pushReplacement(MaterialPageRoute(builder: d.builder)),
                  ),
                if (hits.isEmpty && sections.isEmpty && !parsed.asksNextClass) ..._noMatches(context, graph, parsed),
                for (final h in hits)
                  _PoiResult(poi: h.poi, route: times[h.poi.id], onTap: () => _open(h.poi), onNavigate: () => _navigate(h.poi)),
              ],
            ]),
    );
  }

  void _try(String q) {
    _q.text = q;
    _q.selection = TextSelection.collapsed(offset: q.length);
    setState(() => _query = q);
  }

  /// No results: say why, and offer real next steps instead of a dead end.
  List<Widget> _noMatches(BuildContext context, CampusGraph graph, SearchQuery parsed) {
    final search = PlaceSearch(graph.pois);
    final fix = _query.isEmpty ? null : search.didYouMean(_query);
    final filtered = _floor != null || _accessible || _category != null;
    final unfiltered = filtered && _query.isNotEmpty ? search.search(_query).length : 0;
    // Nearby kinds of place for whatever was asked about.
    final alternatives = <String>[
      if (parsed.categories.contains(PoiCategory.food)) ...['Shop', 'Water'],
      if (parsed.categories.contains(PoiCategory.atm)) ...['Shop', 'Office'],
      if (parsed.categories.contains(PoiCategory.studySpace)) ...['Library', 'Classroom'],
      if (parsed.categories.contains(PoiCategory.library)) ...['Study', 'Computer labs'],
      if (parsed.categories.contains(PoiCategory.printing)) ...['Library', 'Shop'],
    ];
    return [
      EmptyState(
        icon: Icons.search_off,
        title: 'Nothing called "${_query.isEmpty ? PoiStyle.of(_category!).label : _query}"',
        message: filtered && unfiltered > 0
            ? '$unfiltered place${unfiltered == 1 ? '' : 's'} match without your filters.'
            : parsed.categories.isNotEmpty
                ? "Your campus map doesn't list any ${parsed.categories.map((c) => PoiStyle.of(c).label.toLowerCase()).join(' or ')} yet. "
                    'Your campus admin can add them.'
                : 'Try a room number like "201", a building code like "SCI", or a word like "toilet" or "printer".',
        compact: true,
      ),
      Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
        if (fix != null)
          ActionChip(avatar: const Icon(Icons.spellcheck, size: 18), label: Text('Did you mean "$fix"?'), onPressed: () => _try(fix)),
        if (filtered)
          ActionChip(
            avatar: const Icon(Icons.filter_alt_off_outlined, size: 18),
            label: const Text('Clear filters'),
            onPressed: () => setState(() {
              _floor = null;
              _accessible = false;
              _category = null;
            }),
          ),
        for (final a in alternatives.toSet()) ActionChip(label: Text(a), onPressed: () => _try(a)),
        if (fix == null && !filtered && alternatives.isEmpty)
          for (final a in const ['Library', 'Places to eat', 'Nearest restroom']) ActionChip(label: Text(a), onPressed: () => _try(a)),
      ]),
    ];
  }

  List<Widget> _idle(BuildContext context, CampusGraph graph) {
    final places = ref.watch(myPlacesProvider).valueOrNull;
    final searches = ((places?['searches'] as List?) ?? const []).cast<String>();
    final recents = asJsonList(places?['recents']);
    final suggestions = ['My next class', 'Nearest restroom', 'Places to eat', 'Library', 'Computer labs', 'Nearest ATM', 'Printing', 'Water'];
    return [
      if (searches.isNotEmpty) ...[
        SectionHeader('Recent searches', actionLabel: 'Clear', onAction: () async {
          await guard(context, () => ref.read(apiProvider).delete('/me/searches'));
          ref.invalidate(myPlacesProvider);
        }, padding: const EdgeInsets.fromLTRB(4, 4, 4, 4)),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final s in searches.take(8))
            ActionChip(
              avatar: const Icon(Icons.history, size: 18),
              label: Text(s),
              onPressed: () {
                _q.text = s;
                setState(() => _query = s);
              },
            ),
        ]),
      ],
      const SectionHeader('Try', padding: EdgeInsets.fromLTRB(4, 20, 4, 8)),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final s in suggestions)
          ActionChip(
            label: Text(s),
            onPressed: () {
              _q.text = s;
              setState(() => _query = s);
            },
          ),
      ]),
      if (recents.isNotEmpty) ...[
        const SectionHeader('Recently visited', padding: EdgeInsets.fromLTRB(4, 20, 4, 8)),
        for (final r in recents.take(6))
          if (graph.poiById[r.s('poiId')] != null)
            _PoiResult(poi: graph.poiById[r.s('poiId')]!, onTap: () => _open(graph.poiById[r.s('poiId')]!),
                onNavigate: () => _navigate(graph.poiById[r.s('poiId')]!), trailingNote: '${r.i('visits')}×'),
      ],
    ];
  }
}

class _PoiResult extends StatelessWidget {
  const _PoiResult({required this.poi, required this.onTap, required this.onNavigate, this.route, this.trailingNote});

  final Poi poi;
  final PlannedRoute? route;
  final VoidCallback onTap, onNavigate;
  final String? trailingNote;

  @override
  Widget build(BuildContext context) {
    final style = PoiStyle.of(poi.category);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: IconTile(style.icon, color: style.color),
      title: Text(poi.name),
      subtitle: Text([
        poi.locationLine,
        if (route != null) '${route!.minutes} min · ${Fmt.meters(route!.meters)}',
        if (poi.accessibleEntrance || poi.accessibleRestroom) 'Accessible',
      ].join(' · ')),
      onTap: onTap,
      trailing: trailingNote != null
          ? Text(trailingNote!, style: context.text.labelMedium)
          : IconButton(tooltip: 'Directions', icon: const Icon(Icons.directions_walk), onPressed: onNavigate),
    );
  }
}

class _NextClassResult extends ConsumerWidget {
  const _NextClassResult({required this.session, required this.onOpen});

  final Session session;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = session.isTeacher ? '/teacher/dashboard' : session.isStudent ? '/student/dashboard' : null;
    if (path == null) return const SizedBox.shrink();
    final dash = ref.watch(getJson(path));
    return AsyncView(dash, compact: true, builder: (d) {
      final next = (d as Map).cast<String, dynamic>().mo('nextClass');
      if (next == null) {
        return const ListTile(leading: Icon(Icons.event_available), title: Text('No more classes this week'));
      }
      return Padding(
        padding: const EdgeInsets.only(bottom: Space.md),
        child: AppCard(
          onTap: next.so('poiId') == null ? null : () => onOpen(next.s('poiId')),
          child: Row(children: [
            IconTile(Icons.school_outlined, color: context.tones.accent),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Your next class', style: context.text.labelMedium),
                Text('${next.s('code')} · ${next.s('subject')}', style: context.text.titleMedium),
                Text('${Fmt.day(parseDate(next.s('date')))} ${Fmt.hm(next.s('start'))} · ${next.s('room')}',
                    style: context.text.bodySmall),
              ]),
            ),
            const Icon(Icons.directions_walk),
          ]),
        ),
      );
    });
  }
}
