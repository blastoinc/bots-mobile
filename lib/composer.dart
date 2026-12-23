import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:record/record.dart';

import 'attachment_widgets.dart';
import 'attachments.dart';
import 'domain.dart';
import 'localization.dart';

class Composer extends StatefulWidget {
  const Composer(
    this.api,
    this.chat,
    this.catalog,
    this.send, {
    super.key,
    this.threadId,
    this.pick = pickAttachments,
  });
  final Api? api;
  final Chat chat;
  final ModelCatalog catalog;
  final String? threadId;
  final PickAttachments pick;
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

class _ComposerState extends State<Composer>
    with AttachmentDraft<Composer> {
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(switch (e) {
              AttachmentError() => context.attachmentError(e),
              ApiException() => context.l10n.httpError(e.statusCode),
              _ => context.l10n.unreachable,
            }),
          ),
        );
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
                  ? context.l10n.httpError(e.statusCode)
                  : context.l10n.voiceUnavailable,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget picker(bool sound) {
    final selected = sound ? voice : selectedModel;
    final options = sound ? voices : widget.catalog.choices().toList();
    final active =
        selected ??
        (sound ? voices.first : widget.catalog.pinned(widget.chat.routing));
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
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Icon(
              sound ? Icons.graphic_eq : Icons.auto_awesome_outlined,
              size: 16,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                selected != null
                    ? context.modelInfo(selected)
                    : active != null
                    ? context.l10n.detailPair(
                        context.l10n.auto,
                        context.modelInfo(active),
                      )
                    // Each member of a group uses its own routing.
                    : widget.chat.group
                    ? context.l10n.auto
                    : context.l10n.detailPair(
                        context.l10n.auto,
                        context.l10n.coreChoice,
                      ),
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
            const Icon(Icons.expand_more, size: 18),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(child: picker(false)),
            attachButton(
              widget.api,
              widget.pick,
              enabled: !busy && !recording,
            ),
          ],
        ),
        if (conversation) picker(true),
        pendingFiles(enabled: !busy),
        TextField(
          controller: draft,
          enabled: !busy && !recording,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => submit(),
          decoration: InputDecoration(
            hintText: widget.chat.group
                ? context.l10n.messageMention
                : context.l10n.message,
            prefixIcon: IconButton(
              tooltip: context.l10n.conversationMode,
              isSelected: conversation,
              onPressed: recording
                  ? null
                  : () => setState(() => conversation = !conversation),
              icon: const Icon(Icons.graphic_eq),
            ),
            suffixIcon: IconButton(
              tooltip: context.l10n.send,
              onPressed: submit,
              icon: const Icon(Icons.arrow_upward),
            ),
          ),
        ),
        if (conversation)
          TextButton.icon(
            onPressed: widget.api == null || busy ? null : mic,
            icon: Icon(recording ? Icons.stop : Icons.mic),
            label: Text(
              widget.api == null
                  ? context.l10n.voicePreview
                  : recording
                  ? context.l10n.transcribe
                  : context.l10n.speak,
            ),
          ),
      ],
    ),
  );
}
