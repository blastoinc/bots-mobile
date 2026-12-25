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
    this.catalog = const ModelCatalog(),
    this.preview = false,
    super.key,
  });
  final ModelCatalog catalog;
  final bool preview;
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
  late BotRouting? routing = old?.routing;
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

  Widget choice<T>(
    String label,
    T value,
    Map<T, String> options,
    ValueChanged<T> change,
  ) => InputDecorator(
    decoration: InputDecoration(labelText: label),
    child: DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        isExpanded: true,
        isDense: true,
        value: value,
        items: [
          for (final option in options.entries)
            DropdownMenuItem(
              value: option.key,
              child: Text(option.value, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => change(v as T),
      ),
    ),
  );

  List<Widget> routingFields() {
    final l10n = context.l10n;
    final catalog = widget.catalog;
    final current = routing ?? const BotRouting();
    final BotRouting(:difficulty, :provider) = current;
    final model = catalog.pinned(current) ?? Model.auto;
    void save(BotRouting next) => setState(() => routing = next);
    return [
      choice(
        l10n.difficulty,
        difficulty,
        {
          for (final d in BotRouting.difficulties)
            d: switch (d) {
              'low' => l10n.low,
              'medium' => l10n.medium,
              'high' => l10n.high,
              _ => l10n.auto,
            },
        },
        (d) => save(current.copyWith(difficulty: d)),
      ),
      choice(
        l10n.provider,
        provider,
        {
          '': l10n.auto,
          for (final p in catalog.providers) p: p,
          if (provider.isNotEmpty) provider: provider,
        },
        (p) => save(
          current.copyWith(
            provider: p,
            // A model is pinned with its provider, so keep it only if the
            // new provider serves it.
            model:
                p.isNotEmpty && catalog.choices(p).any((m) => m.id == model.id)
                ? null
                : '',
          ),
        ),
      ),
      choice(
        l10n.model,
        model,
        {
          Model.auto: l10n.auto,
          for (final m in catalog.choices(provider)) m: context.modelInfo(m),
          if (model != Model.auto) model: context.modelInfo(model),
        },
        (m) => save(
          m == Model.auto
              ? current.copyWith(model: '')
              : current.copyWith(model: m.id, provider: m.provider),
        ),
      ),
      if (catalog.smartRouting)
        SwitchListTile(
          title: Text(l10n.smartRouting),
          subtitle: Text(l10n.smartRoutingHint),
          value: current.smartRouting != false,
          onChanged: (v) => save(current.copyWith(smartRouting: v)),
        ),
    ];
  }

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
      routing: routing,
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
              ...routingFields(),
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
