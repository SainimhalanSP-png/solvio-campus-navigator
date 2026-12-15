import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';
import '../core/theme.dart';
import 'components.dart';

/// Talks to the phone's own PDF renderer, Word reader, voice recorder and player (MediaBridge.kt).
/// Nothing here leaves the phone.
class Media {
  Media._();
  static const _ch = MethodChannel('solvio/media');
  static bool _listening = false;

  /// The voice message playing now (its local path), or null. Bubbles listen to show play/pause.
  static final playing = ValueNotifier<String?>(null);

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'playDone' && playing.value == call.arguments) playing.value = null;
    });
  }

  static bool get supported => Platform.isAndroid;

  static Future<String> _dir(String sub) async {
    final base = await _ch.invokeMethod<String>('cacheDir');
    final d = Directory('$base/$sub');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d.path;
  }

  /// Saves [bytes] in the app's private cache (the one folder another app may be handed a file from).
  static Future<String> saveForOpening(String key, String name, Uint8List bytes) async {
    final safe = name.replaceAll(RegExp(r'[^\w.\- ]'), '_');
    final f = File('${await _dir('open')}/$key-$safe');
    if (!f.existsSync() || f.lengthSync() != bytes.length) await f.writeAsBytes(bytes, flush: true);
    return f.path;
  }

  static Future<int> pdfOpen(String path) async => (await _ch.invokeMethod<int>('pdfOpen', {'path': path})) ?? 0;
  static Future<Uint8List> pdfPage(String path, int index, int width) async =>
      (await _ch.invokeMethod<Uint8List>('pdfPage', {'path': path, 'index': index, 'width': width}))!;
  static Future<void> pdfClose(String path) => _ch.invokeMethod('pdfClose', {'path': path});
  static Future<List<Map<String, String>>> docx(String path) async {
    final raw = await _ch.invokeMethod<List<dynamic>>('docxText', {'path': path}) ?? const [];
    return [for (final p in raw) (p as Map).map((k, v) => MapEntry('$k', '$v'))];
  }

  static Future<bool> openExternal(String path, String mime) async => (await _ch.invokeMethod<bool>('openExternal', {'path': path, 'mime': mime})) ?? false;

  static Future<bool> micPermission() async => (await _ch.invokeMethod<bool>('micPermission')) ?? false;
  static Future<void> recStart() async {
    await stopPlaying();
    await _ch.invokeMethod('recStart');
  }

  static Future<int> recLevel() async => (await _ch.invokeMethod<int>('recLevel')) ?? 0;
  static Future<(String, int)?> recStop() async {
    final r = await _ch.invokeMethod<Map<dynamic, dynamic>>('recStop');
    if (r == null) return null;
    return ('${r['path']}', (r['durationMs'] as num).toInt());
  }

  static Future<void> recCancel() => _ch.invokeMethod('recCancel');

  static Future<void> play(String path) async {
    _listen();
    await _ch.invokeMethod('play', {'path': path});
    playing.value = path;
  }

  static Future<void> pause() async {
    await _ch.invokeMethod('pause');
    playing.value = null;
  }

  static Future<void> stopPlaying() async {
    if (playing.value == null) return;
    await _ch.invokeMethod('stopPlay');
    playing.value = null;
  }

  static Future<int> position() async => (await _ch.invokeMethod<int>('position')) ?? -1;
}

/// Downloaded file contents, kept while the app is open so photos in a chat aren't fetched again
/// every time they scroll into view.
final _bytesCache = <String, Future<Uint8List>>{};

Future<Uint8List> fileBytes(ApiClient api, String fileId) {
  if (_bytesCache.length > 60) _bytesCache.remove(_bytesCache.keys.first);
  final f = _bytesCache[fileId] ??= api.bytes('/me/files/$fileId/content');
  f.catchError((Object _) {
    _bytesCache.remove(fileId);
    return Uint8List(0);
  });
  return f;
}

enum FileKind { image, pdf, word, text, audio, other }

FileKind kindOf(String name, String type) {
  final n = name.toLowerCase();
  if (type.startsWith('image/') || RegExp(r'\.(jpe?g|png|gif|webp|heic|bmp)$').hasMatch(n)) return FileKind.image;
  if (type == 'application/pdf' || n.endsWith('.pdf')) return FileKind.pdf;
  if (n.endsWith('.docx') || type == 'application/vnd.openxmlformats-officedocument.wordprocessingml.document') return FileKind.word;
  if (type.startsWith('audio/') || RegExp(r'\.(m4a|mp3|aac|wav|ogg|opus)$').hasMatch(n)) return FileKind.audio;
  if (type.startsWith('text/') || RegExp(r'\.(txt|md|csv|json)$').hasMatch(n)) return FileKind.text;
  return FileKind.other;
}

String mimeOf(String name, String type) {
  if (type.isNotEmpty && type != 'application/octet-stream') return type;
  final n = name.toLowerCase();
  if (n.endsWith('.pdf')) return 'application/pdf';
  if (n.endsWith('.docx')) return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  if (n.endsWith('.doc')) return 'application/msword';
  if (n.endsWith('.pptx')) return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
  if (n.endsWith('.xlsx')) return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  if (n.endsWith('.png')) return 'image/png';
  if (n.endsWith('.jpg') || n.endsWith('.jpeg')) return 'image/jpeg';
  if (n.endsWith('.m4a')) return 'audio/mp4';
  return '*/*';
}

IconData iconForFile(String name, String type) => switch (kindOf(name, type)) {
      FileKind.image => Icons.image_outlined,
      FileKind.pdf => Icons.picture_as_pdf_outlined,
      FileKind.word => Icons.description_outlined,
      FileKind.text => Icons.article_outlined,
      FileKind.audio => Icons.graphic_eq_rounded,
      FileKind.other => Icons.insert_drive_file_outlined,
    };

/// Opens a file full screen: photos big and zoomable, PDFs as scrollable pages, Word documents and
/// text as scrollable text. Anything else can be handed to another app on the phone.
Future<void> openFileViewer(BuildContext context, {required String id, required String name, String type = '', int size = 0, ApiClient? api}) {
  return Navigator.of(context).push(MaterialPageRoute(builder: (_) => FileViewerScreen(id: id, name: name, type: type, size: size, api: api)));
}

class FileViewerScreen extends ConsumerStatefulWidget {
  const FileViewerScreen({super.key, required this.id, required this.name, this.type = '', this.size = 0, this.api});
  final String id, name, type;
  final int size;

  /// Another signed-in account's connection (a file from the personal space), else this account's.
  final ApiClient? api;

  @override
  ConsumerState<FileViewerScreen> createState() => _FileViewerScreenState();
}

class _FileViewerScreenState extends ConsumerState<FileViewerScreen> {
  late final ApiClient _api = widget.api ?? ref.read(apiProvider);
  late final FileKind _kind = kindOf(widget.name, widget.type);
  late final Future<Uint8List> _bytes = fileBytes(_api, widget.id);
  String? _path;

  Future<String> _local() async => _path ??= await Media.saveForOpening(widget.id, widget.name, await _bytes);

  Future<void> _openElsewhere() async {
    await guard(context, () async {
      final ok = await Media.openExternal(await _local(), mimeOf(widget.name, widget.type));
      if (!ok && mounted) toast(context, 'No app on this phone can open this kind of file');
    });
  }

  @override
  Widget build(BuildContext context) {
    final dark = _kind == FileKind.image;
    return Scaffold(
      backgroundColor: dark ? Colors.black : null,
      appBar: AppBar(
        backgroundColor: dark ? Colors.black : null,
        foregroundColor: dark ? Colors.white : null,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
          if (widget.size > 0) Text(Fmt.bytes(widget.size), style: TextStyle(fontSize: 12, color: dark ? Colors.white70 : context.colors.onSurfaceVariant)),
        ]),
        actions: [
          if (Media.supported) IconButton(tooltip: 'Open with another app', onPressed: _openElsewhere, icon: const Icon(Icons.open_in_new_rounded)),
        ],
      ),
      body: FutureBuilder<Uint8List>(
        future: _bytes,
        builder: (context, snap) {
          if (snap.hasError) {
            final e = snap.error;
            return EmptyState(icon: Icons.cloud_off_outlined, title: "Couldn't open the file", message: e is ApiException ? e.message : 'Check your connection and try again.');
          }
          if (!snap.hasData) return const PageLoader(label: 'Opening…');
          final bytes = snap.data!;
          return switch (_kind) {
            FileKind.image => _ImageView(bytes: bytes),
            FileKind.pdf => Media.supported ? _PdfView(path: _local()) : _unsupported(),
            FileKind.word => Media.supported ? _DocxView(path: _local()) : _unsupported(),
            FileKind.text => _TextView(text: utf8.decode(bytes, allowMalformed: true)),
            FileKind.audio => Center(child: Padding(padding: const EdgeInsets.all(Space.lg), child: AudioBubble(fileId: widget.id, durationMs: 0, waveform: const [], mine: false, api: _api))),
            FileKind.other => _unsupported(),
          };
        },
      ),
    );
  }

  Widget _unsupported() => EmptyState(
        icon: iconForFile(widget.name, widget.type),
        title: "Solvio can't show this kind of file",
        message: 'Open it with another app on your phone.',
        actionLabel: Media.supported ? 'Open with…' : null,
        onAction: Media.supported ? _openElsewhere : null,
      );
}

class _ImageView extends StatelessWidget {
  const _ImageView({required this.bytes});
  final Uint8List bytes;

  @override
  Widget build(BuildContext context) => InteractiveViewer(
        minScale: 1,
        maxScale: 6,
        child: SizedBox.expand(
          child: Image.memory(bytes, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Center(child: Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48))),
        ),
      );
}

class _TextView extends StatelessWidget {
  const _TextView({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Scrollbar(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Space.md),
          child: Readable(child: SizedBox(width: double.infinity, child: SelectableText(text, style: context.text.bodyMedium?.copyWith(height: 1.5)))),
        ),
      );
}

/// Every page of a PDF, one under the other, drawn by the phone as they scroll into view.
/// Tap a page to zoom into it.
class _PdfView extends StatefulWidget {
  const _PdfView({required this.path});
  final Future<String> path;

  @override
  State<_PdfView> createState() => _PdfViewState();
}

class _PdfViewState extends State<_PdfView> {
  String? _file;
  int _pages = 0;
  Object? _error;
  final _rendered = <int, Future<Uint8List>>{};

  @override
  void initState() {
    super.initState();
    () async {
      try {
        final p = await widget.path;
        final n = await Media.pdfOpen(p);
        if (mounted) {
          setState(() {
            _file = p;
            _pages = n;
          });
        }
      } catch (e) {
        if (mounted) setState(() => _error = e);
      }
    }();
  }

  @override
  void dispose() {
    if (_file != null) Media.pdfClose(_file!);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) return EmptyState(icon: Icons.picture_as_pdf_outlined, title: "Couldn't read this PDF", message: 'It may be damaged or password-protected.');
    if (_file == null) return const PageLoader(label: 'Reading the PDF…');
    if (_pages == 0) return const EmptyState(icon: Icons.picture_as_pdf_outlined, title: 'This PDF has no pages');
    final width = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round().clamp(600, 1600);
    return Container(
      color: context.colors.surfaceContainerHighest.withValues(alpha: 0.6),
      child: Scrollbar(
        child: ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: Space.sm),
          itemCount: _pages,
          itemBuilder: (context, i) {
            final page = _rendered[i] ??= Media.pdfPage(_file!, i, width);
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.sm, vertical: 4),
              child: Readable(
                child: FutureBuilder<Uint8List>(
                  future: page,
                  builder: (context, snap) {
                    if (!snap.hasData) {
                      return AspectRatio(aspectRatio: 0.707, child: Container(color: Colors.white, child: const Center(child: CircularProgressIndicator(strokeWidth: 2))));
                    }
                    return Semantics(
                      label: 'Page ${i + 1} of $_pages. Tap to zoom.',
                      child: GestureDetector(
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => Scaffold(
                                  backgroundColor: Colors.black,
                                  appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white, title: Text('Page ${i + 1} of $_pages')),
                                  body: _ImageView(bytes: snap.data!),
                                ))),
                        child: DecoratedBox(
                          decoration: BoxDecoration(boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 4, offset: const Offset(0, 1))]),
                          child: Image.memory(snap.data!, fit: BoxFit.fitWidth, gaplessPlayback: true),
                        ),
                      ),
                    );
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// A Word document's text, with its headings and lists, as one scrollable page.
class _DocxView extends StatelessWidget {
  const _DocxView({required this.path});
  final Future<String> path;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, String>>>(
        future: path.then(Media.docx),
        builder: (context, snap) {
          if (snap.hasError) return const EmptyState(icon: Icons.description_outlined, title: "Couldn't read this document", message: 'Only .docx files can be shown here. Use "Open with another app" for others.');
          if (!snap.hasData) return const PageLoader(label: 'Reading the document…');
          final paras = snap.data!;
          if (paras.isEmpty) return const EmptyState(icon: Icons.description_outlined, title: 'This document has no text');
          return Scrollbar(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(Space.lg, Space.md, Space.lg, Space.xl),
              itemCount: paras.length,
              itemBuilder: (context, i) {
                final p = paras[i];
                final t = p['text'] ?? '';
                final style = switch (p['style']) {
                  'h1' => context.text.titleLarge,
                  'h2' => context.text.titleMedium,
                  _ => context.text.bodyMedium?.copyWith(height: 1.5),
                };
                return Readable(
                  child: Container(
                    width: double.infinity, // left-aligned like a page, not centred
                    padding: EdgeInsets.only(bottom: Space.sm, top: p['style']!.startsWith('h') && i > 0 ? Space.md : 0),
                    child: p['style'] == 'list'
                        ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Padding(padding: EdgeInsets.only(top: 9, right: 10, left: 4), child: Icon(Icons.circle, size: 6)),
                            Expanded(child: SelectableText(t, style: style)),
                          ])
                        : SelectableText(t, style: style),
                  ),
                );
              },
            ),
          );
        },
      );
}

// ---------------------------------------------------------------------------------------------
// Voice messages
// ---------------------------------------------------------------------------------------------

/// Sound-wave bars. [progress] (0–1) colours the part already played.
class Waveform extends StatelessWidget {
  const Waveform({super.key, required this.levels, required this.color, required this.played, this.progress = 0, this.height = 32});
  final List<int> levels;
  final Color color, played;
  final double progress, height;

  @override
  Widget build(BuildContext context) => SizedBox(height: height, child: CustomPaint(painter: _WavePainter(levels, color, played, progress), size: Size.infinite));
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.levels, this.color, this.played, this.progress);
  final List<int> levels;
  final Color color, played;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const bar = 3.0, gap = 2.0;
    final count = math.max(1, (size.width / (bar + gap)).floor());
    final src = levels.isEmpty ? List.filled(count, 18) : levels;
    final paint = Paint()..strokeCap = StrokeCap.round..strokeWidth = bar;
    for (var i = 0; i < count; i++) {
      // Spread the recorded bars over the available width.
      final v = src[(i * src.length / count).floor().clamp(0, src.length - 1)].clamp(4, 100) / 100.0;
      final h = math.max(3.0, v * size.height);
      final x = i * (bar + gap) + bar / 2;
      paint.color = (i + 0.5) / count <= progress ? played : color;
      canvas.drawLine(Offset(x, (size.height - h) / 2), Offset(x, (size.height + h) / 2), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) => o.progress != progress || o.levels != levels || o.color != color;
}

String clock(int ms) {
  final s = (ms / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// A voice message: play/pause, its sound wave (filling in as it plays) and its length.
class AudioBubble extends ConsumerStatefulWidget {
  const AudioBubble({super.key, required this.fileId, required this.durationMs, required this.waveform, required this.mine, this.api});
  final String fileId;
  final int durationMs;
  final List<int> waveform;
  final bool mine;
  final ApiClient? api;

  @override
  ConsumerState<AudioBubble> createState() => _AudioBubbleState();
}

class _AudioBubbleState extends ConsumerState<AudioBubble> {
  String? _path;
  bool _loading = false;
  int _pos = 0;
  Timer? _tick;

  bool get _playing => _path != null && Media.playing.value == _path;

  @override
  void initState() {
    super.initState();
    Media.playing.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    if (_playing) {
      _tick ??= Timer.periodic(const Duration(milliseconds: 120), (_) async {
        final p = await Media.position();
        if (mounted && p >= 0) setState(() => _pos = p);
      });
    } else {
      _tick?.cancel();
      _tick = null;
    }
    setState(() {});
  }

  @override
  void dispose() {
    Media.playing.removeListener(_changed);
    _tick?.cancel();
    if (_playing) Media.stopPlaying();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (!Media.supported) return;
    if (_playing) {
      await Media.pause();
      return;
    }
    if (_path == null) {
      setState(() => _loading = true);
      final ApiClient api = widget.api ?? ref.read<ApiClient>(apiProvider);
      final ok = await guard(context, () async {
        final bytes = await fileBytes(api, widget.fileId);
        _path = await Media.saveForOpening(widget.fileId, 'voice.m4a', bytes);
      });
      if (mounted) setState(() => _loading = false);
      if (!ok) return;
    }
    if (_pos >= widget.durationMs - 150) _pos = 0;
    if (!mounted) return;
    await guard(context, () => Media.play(_path!));
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.mine ? context.colors.onPrimary : context.colors.onSurface;
    final progress = widget.durationMs > 0 ? (_pos / widget.durationMs).clamp(0.0, 1.0) : 0.0;
    final shown = _playing || _pos > 0 ? _pos : widget.durationMs;
    return Semantics(
      label: 'Voice message, ${clock(widget.durationMs)}',
      child: SizedBox(
        width: 230,
        child: Row(children: [
          SizedBox(
            width: 40,
            height: 40,
            child: _loading
                ? Padding(padding: const EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2.2, color: fg))
                : IconButton(
                    tooltip: _playing ? 'Pause' : 'Play',
                    padding: EdgeInsets.zero,
                    onPressed: _toggle,
                    icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30, color: fg),
                  ),
          ),
          const SizedBox(width: 6),
          Expanded(child: Waveform(levels: widget.waveform, color: fg.withValues(alpha: 0.35), played: fg, progress: _playing || _pos > 0 ? progress : 0)),
          const SizedBox(width: 8),
          Text(clock(shown), style: TextStyle(fontSize: 12, color: fg.withValues(alpha: 0.8), fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      ),
    );
  }
}

/// The bar shown while a voice message is being recorded: a live sound wave, the time, cancel and send.
/// Returns via [onDone] the recording (path, length, wave) or null when cancelled.
class VoiceRecorderBar extends StatefulWidget {
  const VoiceRecorderBar({super.key, required this.onDone});
  final void Function((String path, int durationMs, List<int> wave)? result) onDone;

  @override
  State<VoiceRecorderBar> createState() => _VoiceRecorderBarState();
}

class _VoiceRecorderBarState extends State<VoiceRecorderBar> {
  final _levels = <int>[];
  final _watch = Stopwatch();
  Timer? _timer;
  bool _started = false, _finishing = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      await Media.recStart();
      _watch.start();
      _started = true;
      _timer = Timer.periodic(const Duration(milliseconds: 100), (_) async {
        final amp = await Media.recLevel();
        // Loudness on a log scale so quiet speech still shows (32767 is the loudest).
        final v = amp <= 0 ? 4 : (math.log(amp) / math.log(32767) * 100).clamp(4, 100).round();
        if (!mounted) return;
        setState(() => _levels.add(v));
        if (_watch.elapsed.inMinutes >= 5) _finish(true); // keep voice messages short
      });
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        toast(context, "Couldn't start recording");
        widget.onDone(null);
      }
    }
  }

  Future<void> _finish(bool send) async {
    if (_finishing) return;
    _finishing = true;
    _timer?.cancel();
    _watch.stop();
    if (!send || !_started) {
      if (_started) await Media.recCancel();
      widget.onDone(null);
      return;
    }
    final r = await Media.recStop();
    if (r == null || r.$2 < 700) {
      if (mounted) toast(context, 'Too short. Keep recording a little longer.');
      widget.onDone(null);
      return;
    }
    widget.onDone((r.$1, r.$2, _bars(_levels, 48)));
  }

  /// Squeezes the samples into [n] bars (each the loudest moment of its slice).
  static List<int> _bars(List<int> s, int n) {
    if (s.length <= n) return List.of(s);
    return [for (var i = 0; i < n; i++) s.sublist((i * s.length / n).floor(), ((i + 1) * s.length / n).floor()).fold(0, math.max)];
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (!_finishing && _started) Media.recCancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final recent = _levels.length > 60 ? _levels.sublist(_levels.length - 60) : _levels;
    return Row(children: [
      IconButton(tooltip: 'Cancel recording', onPressed: () => _finish(false), icon: Icon(Icons.delete_outline_rounded, color: context.tones.danger)),
      Expanded(
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(26), border: Border.all(color: context.colors.primary, width: 1.6)),
          child: Row(children: [
            Icon(Icons.fiber_manual_record_rounded, size: 14, color: context.tones.danger),
            const SizedBox(width: 6),
            Text(clock(_watch.elapsedMilliseconds), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
            const SizedBox(width: 10),
            Expanded(child: Waveform(levels: recent, color: context.colors.primary, played: context.colors.primary, height: 28)),
          ]),
        ),
      ),
      const SizedBox(width: Space.sm),
      SizedBox(
        width: 52,
        height: 52,
        child: IconButton.filled(
          tooltip: 'Send voice message',
          padding: EdgeInsets.zero,
          onPressed: _started ? () => _finish(true) : null,
          icon: const Padding(padding: EdgeInsets.only(left: 3), child: Icon(Icons.send_rounded, size: 22)),
        ),
      ),
    ]);
  }
}
