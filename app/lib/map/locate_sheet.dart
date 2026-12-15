import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/api.dart';
import '../core/theme.dart';
import '../ui/components.dart';
import 'campus_state.dart';
import 'graph.dart';

/// "Where are you?" — scan a QR checkpoint (exact), type its code, or pick a place from the list.
Future<void> showLocateSheet(BuildContext context, WidgetRef ref) {
  return showAppSheet(context, builder: (ctx) => const _LocateSheet());
}

class _LocateSheet extends ConsumerStatefulWidget {
  const _LocateSheet();

  @override
  ConsumerState<_LocateSheet> createState() => _LocateSheetState();
}

class _LocateSheetState extends ConsumerState<_LocateSheet> {
  final _code = TextEditingController();
  String _filter = '';

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _resolve(String code) async {
    final ok = await guard(context, () async {
      final res = await ref.read(positionProvider.notifier).scan(code);
      if (mounted) toast(context, 'Located: ${res.s('label')}');
    });
    if (ok && mounted) Navigator.pop(context);
  }

  Future<void> _scan() async {
    final code = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const QrScanPage()));
    if (code != null) await _resolve(code);
  }

  @override
  Widget build(BuildContext context) {
    final pos = ref.watch(positionProvider);
    final graph = ref.watch(campusProvider).valueOrNull;
    final places = graph == null
        ? const <Poi>[]
        : (graph.pois.where((p) => p.nodeId != null && p.category != PoiCategory.block).toList()
          ..sort((a, b) => a.name.compareTo(b.name)));
    final q = _filter.toLowerCase();
    final shown = places
        .where((p) => q.isEmpty || p.name.toLowerCase().contains(q) || (p.roomNumber ?? '').toLowerCase().contains(q) || p.building.toLowerCase().contains(q))
        .take(30)
        .toList();
    final name = pos == null || graph == null ? null : (graph.poiByNode[pos.nodeId]?.name ?? graph.nodes[pos.nodeId]?.label);

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Where are you?', style: context.text.titleLarge),
      const SizedBox(height: Space.xs),
      Text(
        'Indoors, phones can\'t tell which floor or room you\'re in. Scan one of the QR signs near entrances and lifts for an exact fix, or pick where you are.',
        style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant),
      ),
      if (pos != null) ...[
        const SizedBox(height: Space.md),
        AppCard(
          padding: const EdgeInsets.all(Space.md),
          child: Row(children: [
            IconTile(Icons.my_location, color: context.tones.info),
            const SizedBox(width: Space.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name ?? 'Unknown spot', style: context.text.titleSmall),
                Text('${pos.source.label} · ±${pos.accuracyMeters} m${pos.stale ? ' · may be out of date' : ''}',
                    style: context.text.bodySmall?.copyWith(color: pos.stale ? context.tones.warning : context.colors.onSurfaceVariant)),
              ]),
            ),
            TextButton(onPressed: () => ref.read(positionProvider.notifier).clear(), child: const Text('Clear')),
          ]),
        ),
      ],
      const SizedBox(height: Space.lg),
      PrimaryButton(label: 'Scan a QR checkpoint', icon: Icons.qr_code_scanner, onPressed: _scan),
      const SizedBox(height: Space.md),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _code,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Or type the code printed on the sign', hintText: 'e.g. NF-SCI-0-ENT'),
            onSubmitted: (v) => v.trim().isEmpty ? null : _resolve(v.trim()),
          ),
        ),
        const SizedBox(width: Space.sm),
        IconButton.filledTonal(
          tooltip: 'Use code',
          onPressed: () => _code.text.trim().isEmpty ? null : _resolve(_code.text.trim()),
          icon: const Icon(Icons.arrow_forward),
        ),
      ]),
      const SizedBox(height: Space.xl),
      Text('Pick where you are', style: context.text.titleSmall),
      const SizedBox(height: Space.sm),
      SearchField(hint: 'Room, place or building', onChanged: (v) => setState(() => _filter = v)),
      const SizedBox(height: Space.sm),
      for (final p in shown)
        Bleed(child: ListTile(
          dense: true,
          contentPadding: tileInset,
          title: Text(p.name),
          subtitle: Text(p.locationLine),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            ref.read(positionProvider.notifier).set(p.nodeId!, PositionSource.manual);
            Navigator.pop(context);
            toast(context, 'Starting point set to ${p.name}');
          },
        )),
    ]);
  }
}

/// Full-screen camera scanner. Returns the first QR payload it reads, or a code typed by hand.
class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key});

  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> with SingleTickerProviderStateMixin {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  late final _sweep = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat(reverse: true);
  bool _done = false;
  MobileScannerErrorCode? _error;

  @override
  void dispose() {
    _sweep.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _failed(MobileScannerException e) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _error != e.errorCode) setState(() => _error = e.errorCode);
    });
  }

  Future<void> _retry() async {
    setState(() => _error = null);
    try {
      await _controller.stop();
      await _controller.start();
    } catch (_) {
      // The error builder reports it again.
    }
  }

  Future<void> _typeCode() async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.keyboard_alt_outlined),
        title: const Text('Type the code'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('It is printed in small letters under the QR sign.'),
          const SizedBox(height: Space.md),
          TextField(
            controller: c,
            autofocus: true,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Code', hintText: 'e.g. NF-SCI-0-ENT'),
            onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Use code')),
        ],
      ),
    );
    if (v != null && v.isNotEmpty && mounted && !_done) {
      _done = true;
      Navigator.pop(context, v);
    }
  }

  @override
  Widget build(BuildContext context) {
    final failed = _error != null;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Scan checkpoint', style: TextStyle(color: Colors.white)),
        actions: [if (!failed) IconButton(onPressed: _controller.toggleTorch, icon: const Icon(Icons.flashlight_on_outlined), tooltip: 'Torch')],
      ),
      body: Stack(fit: StackFit.expand, children: [
        MobileScanner(
          controller: _controller,
          errorBuilder: (context, error) {
            _failed(error);
            return const SizedBox.shrink();
          },
          onDetect: (capture) {
            if (_done) return;
            final v = capture.barcodes.map((b) => b.rawValue).whereType<String>().firstOrNull;
            if (v == null) return;
            _done = true;
            Navigator.pop(context, v);
          },
        ),
        if (failed)
          _CameraProblem(code: _error!, onRetry: _retry, onType: _typeCode)
        else ...[
          Center(child: _ScanFrame(sweep: _sweep)),
          Positioned(
            left: Space.lg,
            right: Space.lg,
            bottom: 32,
            child: SafeArea(
              top: false,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.sm),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(Radii.pill)),
                  child: const Text('Point at the QR sign near an entrance or lift', textAlign: TextAlign.center, style: TextStyle(color: Colors.white)),
                ),
                const SizedBox(height: Space.md),
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: _typeCode,
                  icon: const Icon(Icons.keyboard_alt_outlined),
                  label: const Text('Type the code instead'),
                ),
              ]),
            ),
          ),
        ],
      ]),
    );
  }
}

/// Four rounded corner brackets with a soft line sweeping between them.
class _ScanFrame extends StatelessWidget {
  const _ScanFrame({required this.sweep});
  final Animation<double> sweep;

  @override
  Widget build(BuildContext context) {
    final accent = context.colors.secondary;
    return SizedBox(
      width: 250,
      height: 250,
      child: AnimatedBuilder(
        animation: sweep,
        builder: (_, _) => CustomPaint(painter: _FramePainter(accent, Curves.easeInOut.transform(sweep.value))),
      ),
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter(this.accent, this.t);
  final Color accent;
  final double t;

  @override
  void paint(Canvas canvas, Size s) {
    const len = 42.0, r = 20.0;
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    void corner(Offset o, double sx, double sy) {
      final path = Path()
        ..moveTo(o.dx, o.dy + sy * len)
        ..lineTo(o.dx, o.dy + sy * r)
        ..arcToPoint(Offset(o.dx + sx * r, o.dy), radius: const Radius.circular(r), clockwise: sx * sy > 0)
        ..lineTo(o.dx + sx * len, o.dy);
      canvas.drawPath(path, p);
    }

    corner(Offset.zero, 1, 1);
    corner(Offset(s.width, 0), -1, 1);
    corner(Offset(0, s.height), 1, -1);
    corner(Offset(s.width, s.height), -1, -1);
    final y = 18 + (s.height - 36) * t;
    final line = Rect.fromLTWH(22, y - 1.5, s.width - 44, 3);
    canvas.drawRRect(
      RRect.fromRectAndRadius(line, const Radius.circular(2)),
      Paint()..shader = LinearGradient(colors: [accent.withValues(alpha: 0), accent, accent.withValues(alpha: 0)]).createShader(line),
    );
    final glow = Rect.fromLTWH(22, y - 18, s.width - 44, 18);
    canvas.drawRect(
      glow,
      Paint()..shader = LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [accent.withValues(alpha: 0.22), accent.withValues(alpha: 0)]).createShader(glow),
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.t != t || old.accent != accent;
}

/// What to do when the camera can't start: a plain explanation, retry, and typing the code.
class _CameraProblem extends StatelessWidget {
  const _CameraProblem({required this.code, required this.onRetry, required this.onType});
  final MobileScannerErrorCode code;
  final VoidCallback onRetry, onType;

  @override
  Widget build(BuildContext context) {
    final (icon, title, body) = switch (code) {
      MobileScannerErrorCode.permissionDenied => (
          Icons.no_photography_outlined,
          'Camera access is off',
          'Allow camera access for Solvio in your phone or browser settings, then try again. Or type the code printed under the sign.',
        ),
      MobileScannerErrorCode.unsupported => (
          Icons.videocam_off_outlined,
          'No camera to scan with',
          "This device can't scan QR codes. Type the code printed under the sign instead.",
        ),
      _ => (
          Icons.videocam_off_outlined,
          "The camera didn't start",
          'Another app may be using it. Try again, or type the code printed under the sign.',
        ),
    };
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF1C272D), Color(0xFF0B1013)]),
      ),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Space.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white.withValues(alpha: 0.08), border: Border.all(color: Colors.white24)),
                child: Icon(icon, size: 40, color: Colors.white),
              ),
              const SizedBox(height: Space.lg),
              Text(title, textAlign: TextAlign.center, style: context.text.titleLarge?.copyWith(color: Colors.white)),
              const SizedBox(height: Space.sm),
              Text(body, textAlign: TextAlign.center, style: context.text.bodyMedium?.copyWith(color: Colors.white70)),
              const SizedBox(height: Space.xl),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(onPressed: onType, icon: const Icon(Icons.keyboard_alt_outlined), label: const Text('Type the code')),
              ),
              const SizedBox(height: Space.sm),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white38)),
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Try the camera again'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
