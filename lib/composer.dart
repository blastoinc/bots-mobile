import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:record/record.dart';

import 'attachment_widgets.dart';
import 'chat_status.dart';
import 'domain.dart';
import 'features.dart';
import 'localization.dart';
import 'theme.dart';

class Composer extends StatefulWidget {
  const Composer(
    this.api,
    this.chat,
    this.catalog,
    this.send, {
    super.key,
    this.threadId,
    this.pick = pickAttachments,
    this.bot,
    this.features = const Features(),
  });
  final Api? api;
  final Chat chat;
  final ModelCatalog catalog;
  final String? threadId;
  final PickAttachments pick;

  /// The only bot that answers here, if there is just one.
  final Chat? bot;
  final Features features;
  final Future<bool> Function(
    String,
    Model?,
    Model?, {
    List<String> attachmentIds,
  })
  send;
  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> with AttachmentDraft<Composer> {
  final draft = TextEditingController();
  Model? model, voice;
  bool conversation = false, busy = false, recording = false;
  AudioRecorder? recorder;
  Timer? limit;
  final audio = <int>[];

  /// Null means Auto, including when Core no longer serves the picked model.
  Model? get selectedModel =>
      widget.catalog.choices().where((m) => m == model).firstOrNull;

  @override
  void dispose() {
    limit?.cancel();
    recorder?.dispose();
    draft.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final text = draft.text.trim();
    if ((text.isEmpty && files.isEmpty) || busy || recording) return;
    setState(() => busy = true);
    var ok = false;
    try {
      final ids = await uploadFiles(widget.api, threadId: widget.threadId);
      ok = await widget.send(
        text,
        selectedModel,
        conversation ? voice ?? voices.first : null,
        attachmentIds: ids,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.requestError(e))));
      }
    }
    if (!mounted) return;
    if (ok) {
      draft.clear();
      files = const [];
    }
    setState(() => busy = false);
  }

  Future<void> mic() async {
    setState(() => busy = true);
    try {
      final input = recorder ??= AudioRecorder();
      if (!recording) {
        if (!await input.hasPermission()) {
          if (!mounted) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(context.l10n.micPermission)));
          return;
        }
        audio.clear();
        final stream = await input.startStream(
          const RecordConfig(
            encoder: AudioEncoder.pcm16bits,
            sampleRate: 16000,
            numChannels: 1,
          ),
        );
        stream.listen(audio.addAll);
        recording = true;
        limit = Timer(const Duration(seconds: 30), () {
          if (mounted && recording && !busy) mic();
        });
      } else {
        limit?.cancel();
        await input.stop();
        recording = false;
        final result = await widget.api!.call(
          'voice/transcribe',
          data: {
            'audio': base64Encode(audio),
            'format': 'pcm16le',
            'sample_rate': 16000,
            'model': (voice ?? voices.first).id,
          },
        );
        if (mounted) draft.text = result['text'];
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ApiException
                  ? context.requestError(e)
                  : context.l10n.voiceUnavailable,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Chat? get bot => widget.bot ?? (widget.chat.group ? null : widget.chat);

  String label(Model? selected, Model? active) {
    final l10n = context.l10n;
    if (!widget.features.modelDetails) return selected?.name ?? l10n.auto;
    if (selected != null) return context.modelInfo(selected);
    if (active != null) {
      return l10n.detailPair(l10n.auto, context.modelInfo(active));
    }
    // Each member of a group uses its own routing.
    return bot == null
        ? l10n.auto
        : l10n.detailPair(l10n.auto, l10n.coreChoice);
  }

  Widget picker(bool sound) {
    final palette = BlastoPalette.of(context);
    final selected = sound ? voice : selectedModel;
    final options = sound ? voices : widget.catalog.choices().toList();
    final active =
        selected ??
        (sound ? voices.first : widget.catalog.pinned(bot?.routing));
    return PopupMenuButton<int>(
      tooltip: sound ? context.l10n.voiceModel : context.l10n.model,
      enabled: !recording && !busy,
      onSelected: (i) => setState(() {
        final value = i < 0 ? null : options[i];
        if (sound) {
          voice = value;
        } else {
          model = value;
        }
      }),
      itemBuilder: (_) => [
        PopupMenuItem(value: -1, child: Text(context.l10n.auto)),
        for (var i = 0; i < options.length; i++)
          PopupMenuItem(
            value: i,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(options[i].name),
                Text(
                  context.modelDetails(options[i]),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
      ],
      borderRadius: BorderRadius.circular(radiusPill),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: touchTarget),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (sound) Icon(Icons.graphic_eq, size: 16, color: palette.muted),
              Flexible(
                child: Text(
                  label(selected, active),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: palette.muted, fontSize: 14),
                ),
              ),
              Icon(Icons.expand_more, size: 18, color: palette.muted),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = BlastoPalette.of(context);
    final l10n = context.l10n;
    final ready =
        !busy &&
        !recording &&
        (draft.text.trim().isNotEmpty || files.isNotEmpty);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: palette.raised,
        borderRadius: BorderRadius.circular(radiusComposer),
        border: Border.all(color: palette.lineStrong),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (files.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
              child: pendingFiles(enabled: !busy),
            ),
          TextField(
            controller: draft,
            enabled: !busy && !recording,
            minLines: 1,
            maxLines: 6,
            textInputAction: TextInputAction.send,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(
              hintText: switch (bot) {
                final bot? => l10n.messageTo(bot.name),
                null => l10n.messageMention,
              },
              hintMaxLines: 1,
              hintStyle: TextStyle(color: palette.muted),
              filled: false,
              isDense: true,
              contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
          ),
          if (conversation)
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                picker(true),
                TextButton.icon(
                  onPressed: widget.api == null || busy ? null : mic,
                  icon: Icon(recording ? Icons.stop : Icons.mic),
                  label: Text(
                    widget.api == null
                        ? l10n.voicePreview
                        : recording
                        ? l10n.transcribe
                        : l10n.speak,
                  ),
                ),
                if (recording) ChatStatus(l10n.statusListening),
              ],
            ),
          Row(
            children: [
              attachButton(
                widget.api,
                widget.pick,
                enabled: !busy && !recording,
              ),
              IconButton(
                tooltip: l10n.conversationMode,
                isSelected: conversation,
                color: conversation ? palette.accentText : palette.muted,
                onPressed: recording
                    ? null
                    : () => setState(() => conversation = !conversation),
                icon: const Icon(Icons.graphic_eq),
              ),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: picker(false),
                ),
              ),
              IconButton(
                tooltip: l10n.send,
                // Looks off until there is something to send. [submit] checks again.
                onPressed: submit,
                style: IconButton.styleFrom(
                  backgroundColor: ready ? palette.accent : palette.alt,
                  foregroundColor: ready ? palette.onAccent : palette.muted,
                ),
                icon: const Icon(Icons.arrow_upward),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
