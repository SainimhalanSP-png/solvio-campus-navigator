import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/data.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../map/campus_state.dart';
import '../map/graph.dart';
import '../shell/shell_state.dart';
import '../ui/components.dart';
import 'threads_screen.dart';
import 'safety.dart';

class LostFoundScreen extends StatelessWidget {
  const LostFoundScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Lost & found')), body: const LostFoundView());
}

/// Lost & found. Contact happens only through private threads opened by a claim — nobody's email or
/// phone is ever shown — and found items can carry a question only the owner could answer.
class LostFoundView extends ConsumerStatefulWidget {
  const LostFoundView({super.key});

  @override
  ConsumerState<LostFoundView> createState() => _LostFoundViewState();
}

class _LostFoundViewState extends ConsumerState<LostFoundView> {
  String? _type;
  bool _resolved = false;

  String get _path => '/community/lost-found?includeResolved=$_resolved${_type == null ? '' : '&type=$_type'}';

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(getJson(_path));
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(heroTag: null, onPressed: () => _report(context), icon: const Icon(Icons.add), label: const Text('Report')),
      body: RefreshIndicator(
        onRefresh: () async => ref.invalidate(getJson(_path)),
        child: ListView(padding: Space.page.copyWith(bottom: 96), children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: Space.sm, children: [
                ChoiceChip(label: const Text('All'), selected: _type == null, onSelected: (_) => setState(() => _type = null)),
                ChoiceChip(label: const Text('Lost'), selected: _type == 'lost', onSelected: (_) => setState(() => _type = 'lost')),
                ChoiceChip(label: const Text('Found'), selected: _type == 'found', onSelected: (_) => setState(() => _type = 'found')),
                FilterChip(label: const Text('Show resolved'), selected: _resolved, onSelected: (v) => setState(() => _resolved = v)),
              ]),
              const SizedBox(height: Space.md),
              AsyncView(items, onRetry: () => ref.invalidate(getJson(_path)), builder: (raw) {
                final list = asJsonList(raw);
                if (list.isEmpty) return const EmptyState(icon: Icons.manage_search, title: 'Nothing reported', message: 'Lost something? Report it and people who find it can reach you privately.');
                return Column(children: [
                  for (final i in list)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.sm),
                      child: AppCard(
                        padding: const EdgeInsets.all(Space.md),
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LostFoundItemScreen(id: i.s('id'), listPath: _path))),
                        child: Row(children: [
                          _Thumb(item: i, size: 56),
                          const SizedBox(width: Space.md),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                StatusBadge(i.s('type') == 'lost' ? 'Lost' : 'Found', tone: i.s('type') == 'lost' ? Tone.danger : Tone.success, dense: true),
                                if (i.s('status') != 'open') Padding(padding: const EdgeInsets.only(left: 6), child: StatusBadge(i.s('status'), dense: true)),
                                if (i.b('mine')) const Padding(padding: EdgeInsets.only(left: 6), child: StatusBadge('Yours', tone: Tone.info, dense: true)),
                              ]),
                              const SizedBox(height: 4),
                              Text(i.s('title'), style: context.text.titleSmall),
                              Text([i.so('placeName'), if (i.t('occurredAt') != null) Fmt.relative(i.t('occurredAt')!)].whereType<String>().join(' · '),
                                  style: context.text.bodySmall),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                ]);
              }),
            ]),
          ),
        ]),
      ),
    );
  }

  Future<void> _report(BuildContext context) async {
    var type = 'lost';
    final title = TextEditingController();
    final desc = TextEditingController();
    final question = TextEditingController();
    var category = 'Personal items';
    Poi? place;
    Uint8List? photo;
    String? photoType;
    final graph = ref.read(campusProvider).valueOrNull;
    final places = graph == null ? const <Poi>[] : (graph.pois.where((p) => p.category != PoiCategory.block).toList()..sort((a, b) => a.name.compareTo(b.name)));
    await showAppSheet(context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Report an item', style: ctx.text.titleLarge),
            const SizedBox(height: Space.md),
            SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'lost', label: Text('I lost something')), ButtonSegment(value: 'found', label: Text('I found something'))],
              selected: {type},
              onSelectionChanged: (v) => set(() => type = v.first),
            ),
            const SizedBox(height: Space.md),
            TextField(controller: title, decoration: const InputDecoration(labelText: 'What is it?', hintText: 'e.g. Black umbrella')),
            const SizedBox(height: Space.md),
            TextField(controller: desc, maxLines: 3, decoration: InputDecoration(labelText: 'Description', helperText: type == 'found' ? "Leave out details only the owner would know — use the question below." : null)),
            const SizedBox(height: Space.md),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: category,
              decoration: const InputDecoration(labelText: 'Category'),
              items: [
                for (final c in ['Personal items', 'Electronics', 'ID & cards', 'Bags', 'Books & notes', 'Clothing', 'Keys', 'Other']) DropdownMenuItem(value: c, child: Text(c, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => set(() => category = v ?? category),
            ),
            const SizedBox(height: Space.md),
            DropdownButtonFormField<Poi>(
              initialValue: place,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Where (roughly)'),
              items: [for (final p in places) DropdownMenuItem(value: p, child: Text('${p.name} · ${p.building}', overflow: TextOverflow.ellipsis))],
              onChanged: (v) => set(() => place = v),
            ),
            if (type == 'found') ...[
              const SizedBox(height: Space.md),
              TextField(
                controller: question,
                decoration: const InputDecoration(labelText: 'Verification question (recommended)', hintText: 'e.g. What sticker is on the back?'),
              ),
            ],
            const SizedBox(height: Space.md),
            Row(children: [
              OutlinedButton.icon(
                onPressed: () async {
                  final r = await FilePicker.platform.pickFiles(type: FileType.image, withData: true, compressionQuality: 70); // shrinks camera photos to fit the limit
                  final f = r?.files.single;
                  if (f?.bytes == null) return;
                  if (f!.bytes!.length > 2 * 1024 * 1024) {
                    if (ctx.mounted) toast(ctx, 'Photos must be under 2 MB.');
                    return;
                  }
                  set(() {
                    photo = f.bytes;
                    photoType = (f.extension ?? 'jpeg').toLowerCase() == 'png' ? 'image/png' : 'image/jpeg';
                  });
                },
                icon: const Icon(Icons.photo_camera_outlined),
                label: Text(photo == null ? 'Add a photo' : 'Change photo'),
              ),
              if (photo != null) ...[
                const SizedBox(width: Space.md),
                ClipRRect(borderRadius: BorderRadius.circular(Radii.sm), child: Image.memory(photo!, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined), width: 48, height: 48, fit: BoxFit.cover)),
              ],
            ]),
            const SizedBox(height: Space.lg),
            PrimaryButton(
              label: 'Post',
              onPressed: () async {
                final ok = await guard(
                  ctx,
                  () => ref.act(
                    (api) => api.post('/community/lost-found', {
                      'type': type,
                      'title': title.text.trim(),
                      'description': desc.text.trim(),
                      'category': category,
                      'poiId': place?.id,
                      'occurredAt': DateTime.now().toUtc().toIso8601String(),
                      if (photo != null) 'photoBase64': base64Encode(photo!),
                      if (photo != null) 'photoType': photoType,
                      if (type == 'found' && question.text.trim().isNotEmpty) 'verificationQuestion': question.text.trim(),
                    }),
                    refresh: [_path, '/community/lost-found'],
                  ),
                );
                if (ok && ctx.mounted) Navigator.pop(ctx);
              },
            ),
          ]);
        }));
  }
}

class _Thumb extends ConsumerWidget {
  const _Thumb({required this.item, this.size = 56});
  final Json item;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final placeholder = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: context.colors.surfaceContainerHighest, borderRadius: BorderRadius.circular(Radii.md)),
      child: Icon(item.s('type') == 'lost' ? Icons.help_outline : Icons.inventory_2_outlined, color: context.colors.onSurfaceVariant),
    );
    if (!item.b('hasPhoto')) return placeholder;
    return FutureBuilder<Uint8List>(
      future: ref.read(apiProvider).bytes('/community/lost-found/${item.s('id')}/photo'),
      builder: (_, snap) => snap.hasData
          ? ClipRRect(borderRadius: BorderRadius.circular(Radii.md), child: Image.memory(snap.data!, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined), width: size, height: size, fit: BoxFit.cover))
          : placeholder,
    );
  }
}

class LostFoundItemScreen extends ConsumerWidget {
  const LostFoundItemScreen({super.key, required this.id, required this.listPath});
  final String id, listPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = '/community/lost-found/$id';
    final item = ref.watch(getJson(path));
    final refresh = [path, listPath, '/community/lost-found', '/community/threads'];
    return Scaffold(
      appBar: AppBar(title: const Text('Item'), actions: [
        if ((item.valueOrNull as Map?)?['mine'] == false)
          SafetyMenu(
            target: {'lostFoundId': id},
            what: 'this listing',
            who: 'the person who posted it',
            refresh: [listPath],
            onBlocked: () {
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
      ]),
      body: AsyncView(item, onRetry: () => ref.invalidate(getJson(path)), builder: (raw) {
        final i = (raw as Map).cast<String, dynamic>();
        final myClaim = i.mo('myClaim');
        return ListView(padding: Space.page, children: [
          Readable(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (i.b('hasPhoto')) ...[
                LayoutBuilder(builder: (_, c) => _Thumb(item: i, size: c.maxWidth.clamp(0, 420))),
                const SizedBox(height: Space.lg),
              ],
              Row(children: [
                StatusBadge(i.s('type') == 'lost' ? 'Lost' : 'Found', tone: i.s('type') == 'lost' ? Tone.danger : Tone.success),
                const SizedBox(width: Space.sm),
                StatusBadge(i.s('status')),
                if (i.so('category') != null) ...[const SizedBox(width: Space.sm), StatusBadge(i.s('category'))],
              ]),
              const SizedBox(height: Space.md),
              Text(i.s('title'), style: context.text.headlineSmall),
              if (i.so('description') != null) ...[const SizedBox(height: Space.sm), Text(i.s('description'))],
              const SizedBox(height: Space.md),
              if (i.so('placeName') != null)
                Bleed(child: ListTile(
                  contentPadding: tileInset,
                  leading: const Icon(Icons.place_outlined),
                  title: Text(i.s('placeName')),
                  subtitle: i.t('occurredAt') == null ? null : Text(Fmt.relative(i.t('occurredAt')!)),
                  trailing: i.so('poiId') == null
                      ? null
                      : TextButton(
                          onPressed: () {
                            Navigator.of(context).popUntil((r) => r.isFirst);
                            showOnMap(ref, poiId: i.s('poiId'));
                          },
                          child: const Text('Map')),
                )),
              const SizedBox(height: Space.md),

              // Reporter's view: claims to review.
              if (i.b('mine')) ...[
                const SectionHeader('Responses', subtitle: 'Only you see these'),
                if (i.l('claims').isEmpty) const EmptyState(icon: Icons.mark_email_unread_outlined, title: 'No responses yet', compact: true),
                for (final c in i.l('claims'))
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.sm),
                    child: AppCard(
                      padding: const EdgeInsets.all(Space.md),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text(c.m('claimant').s('name'), style: context.text.titleSmall)),
                          StatusBadge(c.s('status'), tone: switch (c.s('status')) { 'approved' => Tone.success, 'rejected' => Tone.danger, _ => Tone.neutral }, dense: true),
                        ]),
                        const SizedBox(height: 4),
                        Text(c.s('message')),
                        if (c.so('answer') != null) ...[
                          const SizedBox(height: 4),
                          Text('Answer to your question: ${c.s('answer')}', style: context.text.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
                        ],
                        const SizedBox(height: Space.sm),
                        Wrap(spacing: Space.sm, children: [
                          TextButton.icon(
                            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(id: c.s('threadId'), title: c.m('claimant').s('name')))),
                            icon: const Icon(Icons.chat_outlined, size: 18),
                            label: const Text('Message'),
                          ),
                          if (c.s('status') == 'pending') ...[
                            OutlinedButton(
                              onPressed: () => guard(context, () => ref.act((api) => api.post('/community/lost-found/claims/${c.s('id')}/decide', {'approve': false}), refresh: refresh)),
                              child: const Text('Not theirs'),
                            ),
                            FilledButton(
                              onPressed: () => guard(context, () => ref.act((api) => api.post('/community/lost-found/claims/${c.s('id')}/decide', {'approve': true}), refresh: refresh)),
                              child: const Text('Verified'),
                            ),
                          ],
                        ]),
                      ]),
                    ),
                  ),
                if (i.s('status') != 'resolved')
                  PrimaryButton(
                    label: 'Mark as resolved',
                    tonal: true,
                    icon: Icons.task_alt,
                    onPressed: () => guard(context, () => ref.act((api) => api.post('/community/lost-found/$id/resolve'), refresh: refresh)),
                  ),
              ] else if (myClaim != null) ...[
                AppCard(
                  child: Row(children: [
                    const Icon(Icons.mark_email_read_outlined),
                    const SizedBox(width: Space.md),
                    Expanded(child: Text('You responded · ${myClaim.s('status')}')),
                    TextButton(
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ThreadScreen(id: myClaim.s('threadId'), title: i.s('title')))),
                      child: const Text('Open chat'),
                    ),
                  ]),
                ),
              ] else if (i.s('status') != 'resolved')
                PrimaryButton(
                  label: i.s('type') == 'found' ? "It's mine" : 'I found it',
                  icon: Icons.front_hand_outlined,
                  onPressed: () => _claim(context, ref, i, refresh),
                ),
            ]),
          ),
        ]);
      }),
    );
  }

  Future<void> _claim(BuildContext context, WidgetRef ref, Json i, List<String> refresh) async {
    final msg = TextEditingController();
    final answer = TextEditingController();
    final q = i.so('verificationQuestion');
    await showAppSheet(context, builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(i.s('type') == 'found' ? 'Claim this item' : 'Tell them you found it', style: ctx.text.titleLarge),
          const SizedBox(height: Space.sm),
          const Text('This opens a private conversation. Your email and phone number are never shared.'),
          const SizedBox(height: Space.md),
          TextField(controller: msg, maxLines: 3, decoration: const InputDecoration(labelText: 'Message', hintText: 'When and where can you meet?')),
          if (q != null) ...[
            const SizedBox(height: Space.md),
            Text(q, style: ctx.text.titleSmall),
            TextField(controller: answer, decoration: const InputDecoration(labelText: 'Your answer')),
          ],
          const SizedBox(height: Space.lg),
          PrimaryButton(
            label: 'Send privately',
            icon: Icons.lock_outline,
            onPressed: () async {
              final ok = await guard(
                ctx,
                () => ref.act((api) => api.post('/community/lost-found/${i.s('id')}/claim', {'message': msg.text.trim(), if (q != null) 'answer': answer.text.trim()}),
                    refresh: refresh),
              );
              if (ok && ctx.mounted) Navigator.pop(ctx);
            },
          ),
        ]));
  }
}
