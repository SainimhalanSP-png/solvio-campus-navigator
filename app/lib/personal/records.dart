import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/theme.dart';
import '../ui/components.dart';

/// The personal side's own items (journal, expenses, goals, flashcards…), stored on your server under
/// /personal/records. Each has a kind, a title, free-form details ([data]), tags, an optional link to
/// another item ([refId]) and an optional due date.

String recordsPath(String kind) => '/personal/records?kind=$kind';
String recordsOf(String refId) => '/personal/records?ref=$refId';

const overviewPath = '/personal/overview';

extension RecordX on Json {
  Json get data => m('data');
  List<String> get tagList => s('tags').split(',').map((t) => t.trim()).where((t) => t.isNotEmpty).toList();
  DateTime? get due => t('dueAt');
}

/// Watches every record of [kind]. Rebuilds when [saveRecord]/[deleteRecord] refresh it.
AsyncValue<List<Json>> watchRecords(WidgetRef ref, String kind) =>
    ref.watch(getJson(recordsPath(kind))).whenData((raw) => asJsonList(raw));

/// Creates (no [id]) or updates a record, then refreshes that kind's list and anything in [refresh].
Future<Json> saveRecord(
  WidgetRef ref, {
  String? id,
  required String kind,
  String? title,
  Map<String, dynamic>? data,
  String? tags,
  String? refId,
  DateTime? dueAt,
  bool clearDue = false,
  List<String> refresh = const [],
}) async {
  final body = <String, dynamic>{
    'kind': kind,
    'title': ?title,
    'data': ?data,
    'tags': ?tags,
    'refId': ?refId,
    if (dueAt != null) 'dueAt': dueAt.toUtc().toIso8601String() else if (clearDue) 'dueAt': '',
  };
  final res = await ref.act(
    (api) => id == null ? api.post('/personal/records', body) : api.put('/personal/records/$id', body),
    refresh: [recordsPath(kind), if (refId != null) recordsOf(refId), ...refresh],
  );
  return (res as Map).cast<String, dynamic>();
}

Future<void> deleteRecord(WidgetRef ref, Json record, {List<String> refresh = const []}) => ref.act(
      (api) => api.delete('/personal/records/${record.s('id')}'),
      refresh: [recordsPath(record.s('kind')), if (record.so('refId') != null) recordsOf(record.s('refId')), ...refresh],
    );

/// Asks first, then deletes. Returns true when it was deleted.
Future<bool> confirmDelete(BuildContext context, WidgetRef ref, Json record, {String what = 'this', String? note, List<String> refresh = const []}) async {
  if (!await confirm(context, title: 'Delete $what?', message: note ?? "This can't be undone.", action: 'Delete', destructive: true)) return false;
  if (!context.mounted) return false;
  return guard(context, () => deleteRecord(ref, record, refresh: refresh));
}

/// A page listing one kind of record, with an add button and an empty state that explains what it is for.
class RecordListPage extends ConsumerWidget {
  const RecordListPage({
    super.key,
    required this.title,
    required this.kind,
    required this.empty,
    required this.itemBuilder,
    required this.onAdd,
    this.addLabel = 'Add',
    this.header,
    this.filter,
    this.sort,
    this.emptyIcon = Icons.inbox_outlined,
  });

  final String title;
  final String kind;
  final String empty;
  final IconData emptyIcon;
  final Widget Function(BuildContext context, WidgetRef ref, Json record) itemBuilder;
  final Future<void> Function(BuildContext context, WidgetRef ref) onAdd;
  final String addLabel;
  final Widget Function(BuildContext context, WidgetRef ref, List<Json> all)? header;
  final bool Function(Json record)? filter;
  final int Function(Json a, Json b)? sort;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(getJson(recordsPath(kind)));
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => onAdd(context, ref), icon: const Icon(Icons.add), label: Text(addLabel)),
      body: AsyncView(list, onRetry: () => ref.invalidate(getJson(recordsPath(kind))), builder: (raw) {
        var rows = asJsonList(raw);
        final all = rows;
        if (filter != null) rows = rows.where(filter!).toList();
        if (sort != null) rows.sort(sort);
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(getJson(recordsPath(kind))),
          child: ListView(padding: Space.page.copyWith(bottom: 96), children: [
            Readable(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (header != null) header!(context, ref, all),
                if (rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.xl),
                    child: EmptyState(icon: emptyIcon, title: 'Nothing here yet', message: empty, actionLabel: addLabel, onAction: () => onAdd(context, ref)),
                  )
                else
                  for (final r in rows) Padding(padding: const EdgeInsets.only(bottom: Space.sm), child: itemBuilder(context, ref, r)),
              ]),
            ),
          ]),
        );
      }),
    );
  }
}

/// Large tile used on the section hubs (Learn, Plan, Workspace).
class HubTile extends StatelessWidget {
  const HubTile({super.key, required this.icon, required this.label, this.caption, required this.onTap, this.color});
  final IconData icon;
  final String label;
  final String? caption;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.colors.primary;
    return Semantics(
      button: true,
      label: caption == null ? label : '$label. $caption',
      excludeSemantics: true,
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.all(Space.md),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: c, size: 26),
            const SizedBox(height: Space.sm),
            Text(label, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (caption != null) Text(caption!, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant), maxLines: 2, overflow: TextOverflow.ellipsis),
          ]),
        ),
      ),
    );
  }
}

/// Lays hub tiles out two (phone) or three (wider) to a row.
class HubGrid extends StatelessWidget {
  const HubGrid({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth >= 560 ? 3 : 2;
        final w = (c.maxWidth - Space.sm * (cols - 1)) / cols;
        return Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [for (final t in children) SizedBox(width: w, child: t)]);
      });
}

/// Simple labelled number field used across the personal editors.
Widget numberField(TextEditingController c, String label, {String? helper, bool decimal = true}) => TextField(
      controller: c,
      decoration: InputDecoration(labelText: label, helperText: helper),
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
    );
