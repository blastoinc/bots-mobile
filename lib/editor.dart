// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import 'domain.dart';
import 'localization.dart';

class Avatar extends StatelessWidget {
  const Avatar(this.chat, {super.key});
  final Chat chat;
  @override
  Widget build(BuildContext context) => CircleAvatar(
    backgroundColor: chat.color,
    foregroundImage: chat.bytes == null ? null : MemoryImage(chat.bytes!),
    child: chat.group
        ? const Icon(Icons.groups, color: Colors.white)
        : CustomPaint(
            painter: Mark(chat.color.toARGB32()),
            child: Center(
              child: Text(
                chat.name.characters.first.toUpperCase(),
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
  );
}

class Mark extends CustomPainter {
  Mark(this.value);
  final int value;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(value % 17 * .2);
    final paint = Paint()
      ..color = Colors.white30
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRect(
      Rect.fromCenter(center: Offset.zero, width: 25, height: 25),
      paint,
    );
    canvas.drawCircle(
      const Offset(12, 12),
      3,
      paint..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(Mark old) => old.value != value;
}

class Editor extends StatefulWidget {
  const Editor(
    this.group,
    this.bots,
    this.old, {
    this.preview = false,
    this.schedules,
    super.key,
  });
  final bool preview;

  /// Opens the schedules of the bot being edited.
  final VoidCallback? schedules;
  final bool group;
  final List<Chat> bots;
  final Chat? old;
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  Chat? get old => widget.old;
  late String name = old?.name ?? '',
      role = widget.preview
          ? context.l10n.sample(old?.role ?? '')
          : old?.role ?? '',
      instructions = old?.instructions ?? '',
      prompt = old?.prompt ?? '';
  late final members = [...?old?.members];
  late bool pin = old?.pin ?? false;
  late Uint8List? bytes = old?.bytes;
  late Color? tint = old?.tint;
  late String mode = bytes != null
      ? 'Upload'
      : prompt.isEmpty
      ? 'Auto'
      : 'Prompt';
  bool loading = false;
  String? error;
  Future<void> pick() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 256,
        maxHeight: 256,
        imageQuality: 85,
      );
      if (file != null) {
        final data = await file.readAsBytes();
        final color = await dominant(data);
        bytes = data;
        tint = color;
      }
    } catch (_) {
      if (!mounted) return;
      error = context.l10n.imageError;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget field(String label, String value, ValueChanged<String> change) =>
      TextFormField(
        initialValue: value,
        decoration: InputDecoration(labelText: label),
        onChanged: (s) => setState(() => change(s.trim())),
      );

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final chat = Chat(
      old?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name.isEmpty ? '?' : name,
      role,
      visibilityScope: old?.visibilityScope ?? 'workspace',
      workspaceId: old?.workspaceId ?? 'default',
      ownerUserId: old?.ownerUserId,
      isOwner: old?.isOwner,
      instructions: instructions,
      members: group ? members : null,
      pin: pin,
      archived: old?.archived ?? false,
      archivedAt: old?.archivedAt,
      prompt: mode == 'Prompt' ? prompt : '',
      bytes: mode == 'Upload' ? bytes : null,
      tint: mode == 'Upload' ? tint : null,
    );
    // A chat with one bot can keep it.
    final minimum = old?.members?.length == 1 ? 1 : 2;
    final valid =
        !loading &&
        name.isNotEmpty &&
        (group
            ? members.length >= minimum
            : !RegExp('[:@]').hasMatch(name) &&
                  !widget.bots.any(
                    (b) =>
                        b != old && b.name.toLowerCase() == name.toLowerCase(),
                  ) &&
                  (mode == 'Auto' ||
                      mode == 'Prompt' && prompt.isNotEmpty ||
                      mode == 'Upload' && bytes != null));
    return AlertDialog(
      title: Text(
        group
            ? (old == null ? context.l10n.groupTitle : context.l10n.editGroup)
            : (old == null ? context.l10n.botTitle : context.l10n.editBot),
      ),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(
          spacing: 12,
          children: [
            Avatar(chat),
            field(context.l10n.nameLabel, name, (s) => name = s),
            field(
              group ? context.l10n.description : context.l10n.role,
              role,
              (s) => role = s,
            ),
            if (group) ...[
              if (minimum == 2) Text(context.l10n.selectBots),
              for (final b in widget.bots)
                CheckboxListTile(
                  value: members.contains(b.id),
                  title: Text(b.name),
                  onChanged: (v) => setState(() {
                    if (v!) {
                      members.add(b.id);
                    } else {
                      members.remove(b.id);
                    }
                  }),
                ),
            ] else ...[
              field(
                context.l10n.instructions,
                instructions,
                (s) => instructions = s,
              ),
              Wrap(
                spacing: 5,
                children: [
                  for (final m in ['Auto', 'Upload', 'Prompt'])
                    ChoiceChip(
                      label: Text(context.l10n.label(m)),
                      selected: m == mode,
                      onSelected: (_) => setState(() => mode = m),
                    ),
                ],
              ),
              if (mode == 'Prompt')
                field(context.l10n.iconPrompt, prompt, (s) => prompt = s),
              if (mode == 'Upload')
                TextButton(
                  onPressed: loading ? null : pick,
                  child: Text(context.l10n.chooseImage),
                ),
              if (error != null) Text(error!),
            ],
            if (widget.schedules case final open?)
              ListTile(
                leading: const Icon(Icons.event_repeat),
                title: Text(context.l10n.schedules),
                trailing: const Icon(Icons.chevron_right),
                onTap: open,
              ),
            SwitchListTile(
              title: Text(context.l10n.pinned),
              value: pin,
              onChanged: (v) => setState(() => pin = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: valid ? () => Navigator.pop(context, chat) : null,
          child: Text(context.l10n.save),
        ),
      ],
    );
  }
}
