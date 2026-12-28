import 'dart:async';
import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:record/record.dart';

import 'attachment_widgets.dart';
import 'attachments.dart';
import 'chat_status.dart';
import 'domain.dart';
import 'localization.dart';
import 'theme.dart';

/// What a chat still has to send. It outlives the composer, which closes with
/// the chat. A message that fails goes to the composer that is open for the
/// chat now, or to the next one.
class UnsentMessage extends ChangeNotifier {
  /// Ends when the last message is done, so messages keep their order.
  Future<void> last = Future.value();
  String _text = '';
  List<PendingAttachment> _files = const [];

  /// What a person was still writing when the composer closed.
  String _typed = '';
  List<PendingAttachment> _picked = const [];

  void keep(String text, List<PendingAttachment> files) {
    _text = _join(_text, text);
    _files = [..._files, ...files];
    notifyListeners();
  }

  (String, List<PendingAttachment>) take() {
    final kept = (_text, _files);
    _text = '';
    _files = const [];
    return kept;
  }

  /// Keeps what a closing composer holds: the messages that came back, and what
  /// was written below them.
  void close(
    (String, List<PendingAttachment>) failed,
    (String, List<PendingAttachment>) draft,
  ) {
    if (hasListeners) {
      // The chat moved to another composer, as when the phone is turned.
      scheduleMicrotask(
        () => keep(_join(failed.$1, draft.$1), [...failed.$2, ...draft.$2]),
      );
      return;
    }
    _text = failed.$1;
    _files = failed.$2;
    _typed = draft.$1;
    _picked = draft.$2;
  }

  (String, List<PendingAttachment>) takeDraft() {
    final kept = (_typed, _picked);
    _typed = '';
    _picked = const [];
    return kept;
  }
}

String _join(String first, String second) =>
    [first, second].where((s) => s.isNotEmpty).join('\n');

class Composer extends StatefulWidget {
  const Composer(
    this.api,
    this.chat,
    this.send, {
    super.key,
    this.threadId,
    this.pick = pickAttachments,
    this.bot,
    this.waiting = false,
    this.unsent,
    this.onSending,
  });
  final Api? api;
  final Chat chat;
  final String? threadId;
  final PickAttachments pick;

  /// The only bot that answers here, if there is just one.
  final Chat? bot;

  /// A bot is replying, so a new message waits in the queue.
  final bool waiting;
  final UnsentMessage? unsent;

  /// Reports a message when it leaves the composer and when it is done.
  final void Function(Message message, bool sending)? onSending;
  final Future<bool> Function(
    String,
    Model?, {
    List<String> attachmentIds,
  })
  send;
  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> with AttachmentDraft<Composer> {
  final draft = TextEditingController();
  bool conversation = false, busy = false, recording = false;
  AudioRecorder? recorder;
  Timer? limit;
  final audio = <int>[];
  late final unsent = widget.unsent ?? UnsentMessage();

  /// What failed messages put back. The next one goes below it.
  String returned = '';
  List<PendingAttachment> returnedFiles = const [];

  @override
  void initState() {
    super.initState();
    final (text, kept) = unsent.take();
    final (typed, picked) = unsent.takeDraft();
    draft.text = _join(text, typed);
    returned = text;
    files = [...kept, ...picked];
    returnedFiles = kept;
    unsent.addListener(restore);
  }

  void restore() {
    final (text, kept) = unsent.take();
    giveBack(text, kept);
  }

  /// The text that failed messages put back, and what was typed below it.
  (String, String) get parts {
    final typed = draft.text;
    if (returned.isEmpty || !typed.startsWith(returned)) return ('', typed);
    final since = typed.substring(returned.length);
    return (returned, since.startsWith('\n') ? since.substring(1) : since);
  }

  /// How many files failed messages put back.
  int get earlier => files.takeWhile(returnedFiles.contains).length;

  @override
  void dispose() {
    unsent.removeListener(restore);
    final (first, since) = parts;
    unsent.close(
      (first, files.take(earlier).toList()),
      (since, files.skip(earlier).toList()),
    );
    limit?.cancel();
    recorder?.dispose();
    draft.dispose();
    super.dispose();
  }

  /// The message leaves the composer at once and comes back if it fails.
  Future<void> submit() async {
    final text = draft.text.trim(), sent = files;
    if ((text.isEmpty && sent.isEmpty) || busy || recording) return;
    final voice = conversation ? voices.first : null;
    final message = Message(
      'sending-${DateTime.now().microsecondsSinceEpoch}',
      'You',
      text,
      null,
      null,
      [
        for (final (i, file) in sent.indexed)
          AttachmentRef.fromJson({
            'id': 'sending-$i',
            'name': file.name,
            'content_type': file.contentType,
            'size_bytes': file.size,
          }),
      ],
    );
    final previous = unsent.last, done = Completer<void>();
    unsent.last = done.future;
    setState(() {
      draft.clear();
      files = const [];
    });
    returned = '';
    returnedFiles = const [];
    widget.onSending?.call(message, true);
    await previous;
    var ok = false;
    try {
      final ids = await uploadFiles(
        widget.api,
        sent: sent,
        threadId: widget.threadId,
      );
      ok = await widget.send(text, voice, attachmentIds: ids);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.requestError(e))));
      }
    }
    if (!ok) giveBack(text, sent);
    widget.onSending?.call(message, false);
    done.complete();
  }

  /// Puts an unsent message back above anything typed since, and below the
  /// messages that failed before it.
  void giveBack(String text, List<PendingAttachment> sent) {
    if (!mounted) {
      unsent.keep(text, sent);
      return;
    }
    final (first, since) = parts;
    returned = _join(first, text);
    final value = _join(returned, since);
    final earlier = this.earlier;
    returnedFiles = [...returnedFiles, ...sent];
    setState(() {
      draft.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
      files = [...files.take(earlier), ...sent, ...files.skip(earlier)];
    });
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
            'model': voices.first.id,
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
              const Spacer(),
              IconButton(
                tooltip: widget.waiting ? l10n.queueMessage : l10n.send,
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
