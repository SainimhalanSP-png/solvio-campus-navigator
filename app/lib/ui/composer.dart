import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// Emojis offered in chats, replies and posts, grouped the way people look for them.
const emojiGroups = <(String, List<String>)>[
  ('Smileys', ['😀', '😃', '😄', '😁', '😆', '😅', '😂', '🤣', '🥲', '😊', '😇', '🙂', '🙃', '😉', '😌', '😍', '🥰', '😘', '😗', '😚', '😋', '😛', '😜', '🤪', '😝', '🤑', '🤗', '🤭', '🫢', '🤫', '🤔', '🫡', '🤐', '🤨', '😐', '😑', '😶', '🫥', '😏', '😒', '🙄', '😬', '😮‍💨', '🤥', '😴', '😪', '🤤', '😷', '🤒', '🤕', '🤢', '🤮', '🥵', '🥶', '🥴', '😵', '😵‍💫', '🤯', '🤠', '🥳', '🥸', '😎', '🤓', '🧐', '😕', '🫤', '😟', '🙁', '😮', '😯', '😲', '😳', '🥺', '🥹', '😦', '😧', '😨', '😰', '😥', '😢', '😭', '😱', '😖', '😣', '😞', '😓', '😩', '😫', '🥱', '😤', '😡', '😠', '🤬', '😈', '💀', '🤡', '👻', '👽', '🤖', '💩', '😺', '😹', '😻', '🙈', '🙉', '🙊']),
  ('Gestures & people', ['👍', '👎', '👏', '🙌', '🫶', '👐', '🤲', '🙏', '🤝', '👌', '🤌', '🤏', '✌️', '🤞', '🫰', '🤟', '🤘', '🤙', '👈', '👉', '👆', '👇', '☝️', '✋', '🤚', '🖐️', '🖖', '👋', '✍️', '💪', '🦾', '🧠', '👀', '👁️', '👂', '👃', '👄', '🫦', '🙋', '🙆', '🙅', '🤷', '🤦', '🙇', '💁', '🧑‍🎓', '🧑‍🏫', '🧑‍💻', '🧑‍🔬', '🧑‍🎨', '🏃', '🚶', '💃', '🕺', '🧘', '👯', '🫂']),
  ('Hearts & symbols', ['❤️', '🧡', '💛', '💚', '💙', '🩵', '💜', '🤎', '🖤', '🩶', '🤍', '🩷', '💔', '❤️‍🔥', '❤️‍🩹', '💕', '💞', '💓', '💗', '💖', '💘', '💝', '💯', '💢', '💥', '💫', '💦', '💨', '💬', '💭', '💤', '✨', '🔥', '⭐', '🌟', '⚡', '💡', '✅', '☑️', '✔️', '❌', '❎', '❗', '❓', '‼️', '⁉️', '⚠️', '🚫', '⛔', '🔴', '🟠', '🟡', '🟢', '🔵', '🟣', '⚫', '⚪', '➕', '➖', '➡️', '⬅️', '⬆️', '⬇️', '🔁', '🆗', '🆕', '🆒', '🔝']),
  ('Campus & study', ['📚', '📖', '📕', '📗', '📘', '📙', '📓', '📒', '📝', '✏️', '🖊️', '🖍️', '📏', '📐', '📎', '🖇️', '📌', '📍', '✂️', '🗂️', '📁', '📂', '🗒️', '📅', '📆', '🗓️', '⏰', '⏳', '⌛', '🕐', '🎓', '🏫', '🧪', '🧫', '🧬', '🔬', '🔭', '🧮', '💻', '🖥️', '⌨️', '🖱️', '📱', '🔋', '🔌', '📊', '📈', '📉', '🗃️', '🎒', '🧾', '📢', '📣', '🔔', '🔕', '🔒', '🔑', '🏛️', '🧑‍🤝‍🧑']),
  ('Food & drink', ['☕', '🍵', '🧋', '🥤', '🧃', '🥛', '🍺', '🍕', '🍔', '🍟', '🌭', '🥪', '🌮', '🌯', '🥗', '🍜', '🍝', '🍛', '🍣', '🍱', '🥟', '🍚', '🍙', '🥐', '🍞', '🥯', '🥞', '🧇', '🍳', '🥚', '🍗', '🍖', '🧀', '🍎', '🍌', '🍇', '🍓', '🍉', '🍊', '🥭', '🍍', '🥑', '🌽', '🥕', '🍿', '🍩', '🍪', '🎂', '🍰', '🧁', '🍫', '🍬', '🍭', '🍦']),
  ('Activities', ['⚽', '🏀', '🏈', '⚾', '🎾', '🏐', '🏉', '🏏', '🏑', '🏸', '🏓', '🥊', '🏋️', '🤸', '🚴', '🏊', '🧗', '⛳', '🎳', '♟️', '🎮', '🕹️', '🎲', '🧩', '🎯', '🎵', '🎶', '🎤', '🎧', '🎸', '🎹', '🥁', '🎺', '🎻', '🎬', '🎭', '🎨', '📷', '📸', '🎥', '📺', '🏆', '🥇', '🥈', '🥉', '🏅', '🎖️']),
  ('Travel & places', ['🚌', '🚍', '🚎', '🚐', '🚕', '🚗', '🛺', '🏍️', '🛵', '🚲', '🛴', '🚶', '🚆', '🚇', '🚉', '✈️', '🚀', '🛸', '🚦', '🚧', '🅿️', '⛽', '🏠', '🏡', '🏢', '🏬', '🏥', '🏦', '🏨', '🏪', '⛪', '🕌', '🛕', '🏟️', '🗺️', '🧭', '⛰️', '🏖️', '🏕️', '🌆', '🌃', '🌉', '🌅', '🌄']),
  ('Nature & weather', ['☀️', '🌤️', '⛅', '🌥️', '☁️', '🌦️', '🌧️', '⛈️', '🌩️', '🌨️', '❄️', '☃️', '🌬️', '🌪️', '🌫️', '🌈', '☔', '💧', '🌊', '🌙', '🌛', '🌝', '🌞', '🌍', '🪐', '🌱', '🌿', '☘️', '🍀', '🌵', '🌴', '🌳', '🌲', '🍁', '🍂', '🌸', '🌼', '🌻', '🌺', '🌹', '🌷', '💐', '🐶', '🐱', '🐭', '🐰', '🦊', '🐻', '🐼', '🐨', '🐯', '🦁', '🐮', '🐷', '🐸', '🐵', '🐔', '🐧', '🐦', '🦉', '🦋', '🐝', '🐞', '🐢', '🐍', '🐬', '🐳', '🦄']),
  ('Celebrate', ['🎉', '🎊', '🎈', '🎂', '🎁', '🎀', '🪅', '🎆', '🎇', '🧨', '🏆', '🥂', '🍾', '🪩', '🎶', '🌟', '💐', '🙌', '🤩', '🥳', '🫶', '💌', '🪔', '🎃', '🎄', '🎋', '🎍', '🧧'])
];

/// Puts [text] where the cursor is in [c], replacing any selection.
void insertAtCursor(TextEditingController c, String text) {
  final value = c.value;
  final sel = value.selection;
  final start = sel.isValid ? sel.start : value.text.length;
  final end = sel.isValid ? sel.end : value.text.length;
  c.value = TextEditingValue(
    text: value.text.replaceRange(start, end, text),
    selection: TextSelection.collapsed(offset: start + text.length),
  );
}

/// Opens the emoji panel. Each tap adds an emoji to [c]; the panel stays open so several can be added.
Future<void> showEmojiPicker(BuildContext context, TextEditingController c) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
    builder: (ctx) => ListView(
      padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.lg),
      children: [
        for (final (label, emojis) in emojiGroups) ...[
          Padding(
            padding: const EdgeInsets.only(top: Space.sm, bottom: Space.xs),
            child: Text(label, style: ctx.text.labelLarge?.copyWith(color: ctx.colors.onSurfaceVariant)),
          ),
          // As many 48 px cells as fit, stretched so the rows fill the width evenly.
          LayoutBuilder(builder: (context, box) {
            final perRow = (box.maxWidth / 48).floor().clamp(1, 12);
            final cell = box.maxWidth / perRow;
            return Wrap(children: [
              for (final e in emojis)
                Semantics(
                  button: true,
                  label: 'Add $e',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(Radii.sm),
                    onTap: () => insertAtCursor(c, e),
                    child: SizedBox(width: cell, height: 48, child: Center(child: Text(e, style: const TextStyle(fontSize: 26)))),
                  ),
                ),
            ]);
          }),
        ],
      ],
    ),
  );
}

/// Emoji button for the end of a text field.
class EmojiButton extends StatelessWidget {
  const EmojiButton({super.key, required this.controller, this.compact = false});
  final TextEditingController controller;

  /// Smaller, for inside a one-line message box, so it doesn't make the box taller.
  final bool compact;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Emoji',
        visualDensity: compact ? VisualDensity.compact : null,
        icon: const Icon(Icons.emoji_emotions_outlined),
        onPressed: () => showEmojiPicker(context, controller),
      );
}

/// The message bar under chats and replies: optional buttons on the left, a text box with an
/// emoji button, and a round send button. Everything is 52 px tall and lines up, and the send
/// button stays at the bottom when the text grows to several lines. While a message is sending,
/// the button shows a spinner and can't be pressed twice.
class ComposerBar extends StatefulWidget {
  const ComposerBar({
    super.key,
    required this.controller,
    required this.onSend,
    this.hint = 'Message',
    this.leading = const [],
    this.focusNode,
    this.maxLines = 5,
    this.onMic,
    this.onTyping,
  });

  final TextEditingController controller;

  /// Sends the text. Return true when it went through, so the box is cleared.
  final Future<bool> Function(String text) onSend;
  final String hint;
  final List<Widget> leading;
  final FocusNode? focusNode;
  final int maxLines;

  /// When set, the round button records a voice message while the box is empty.
  final VoidCallback? onMic;

  /// Called as the person types (for "typing…").
  final VoidCallback? onTyping;

  @override
  State<ComposerBar> createState() => _ComposerBarState();
}

class _ComposerBarState extends State<ComposerBar> {
  static const _h = 52.0;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  bool _empty = true;
  String _last = '';

  void _changed() {
    final text = widget.controller.text;
    if (text != _last && text.trim().isNotEmpty) widget.onTyping?.call();
    _last = text;
    final empty = text.trim().isEmpty;
    if (empty != _empty && mounted) setState(() => _empty = empty);
  }

  Future<void> _send() async {
    final text = widget.controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      if (await widget.onSend(text) && mounted) widget.controller.clear();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
      for (final w in widget.leading) SizedBox(height: _h, child: Center(child: w)),
      Expanded(
        child: TextField(
          controller: widget.controller,
          focusNode: widget.focusNode,
          minLines: 1,
          maxLines: widget.maxLines,
          textCapitalization: TextCapitalization.sentences,
          keyboardType: TextInputType.multiline,
          decoration: InputDecoration(
            hintText: widget.hint,
            isDense: true,
            constraints: const BoxConstraints(minHeight: _h),
            contentPadding: const EdgeInsets.fromLTRB(18, 14, 4, 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: context.colors.outline)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: context.colors.outline)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide(color: context.colors.primary, width: 1.6)),
            suffixIcon: EmojiButton(controller: widget.controller, compact: true),
            suffixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 40),
          ),
        ),
      ),
      const SizedBox(width: Space.sm),
      SizedBox(
        width: _h,
        height: _h,
        child: IconButton.filled(
          tooltip: widget.onMic != null && _empty && !_sending ? 'Record a voice message' : 'Send',
          padding: EdgeInsets.zero,
          onPressed: widget.onMic != null && _empty && !_sending ? widget.onMic : _send,
          icon: widget.onMic != null && _empty && !_sending
              ? const Icon(Icons.mic_rounded, size: 24)
              : _sending
              ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4, color: context.colors.onPrimary))
              // The send glyph's weight sits left of its box; nudge it so it looks centred in the circle.
              : const Padding(padding: EdgeInsets.only(left: 3), child: Icon(Icons.send_rounded, size: 22)),
        ),
      ),
    ]);
  }
}
