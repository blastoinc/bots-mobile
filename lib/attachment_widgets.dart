import 'dart:math';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart' show NumberFormat;

import 'attachments.dart';
import 'domain.dart';
import 'localization.dart';
import 'theme.dart';

enum AttachmentSource { files, photos }

/// Opens a device picker. Tests replace it to avoid platform channels.
typedef PickAttachments = Future<List<PendingAttachment>> Function(
  AttachmentSource source,
);

/// Saves a downloaded file and returns false when the user cancels.
typedef SaveAttachment = Future<bool> Function(
  AttachmentRef file,
  Uint8List bytes,
);

Future<List<PendingAttachment>> pickAttachments(AttachmentSource source) async {
  if (source == AttachmentSource.photos) {
    final photos = await ImagePicker().pickMultiImage(
      requestFullMetadata: false,
    );
    return [
      for (final photo in photos)
        PendingAttachment(
          name: photo.name,
          size: await photo.length(),
          read: photo.readAsBytes,
        ),
    ];
  }
  // Pickers cannot filter every source file type, so validation follows.
  return [
    for (final file in await FilePicker.pickFiles())
      PendingAttachment(
        name: file.name,
        size:
            file.lengthSync() ??
            await file.length() ??
            (await file.readAsBytes()).length,
        read: file.readAsBytes,
      ),
  ];
}

Future<bool> saveAttachment(AttachmentRef file, Uint8List bytes) async =>
    await FilePicker.saveFile(
      fileName: file.name,
      bytes: bytes,
      mimeType: file.contentType,
    ) !=
    null;

String formatFileSize(int bytes, String locale) {
  const kb = 1024, mb = 1024 * 1024;
  final large = bytes >= mb;
  final size = NumberFormat(
    '#,##0.#',
    locale,
  ).format(large ? bytes / mb : max(.1, bytes / kb));
  return '$size ${large ? 'MB' : 'KB'}';
}

/// The files of an unsent message, shared by chats and Shared Spaces.
mixin AttachmentDraft<T extends StatefulWidget> on State<T> {
  List<PendingAttachment> files = const [];
  bool uploading = false;

  Future<void> _attach(
    Api api,
    PickAttachments pick,
    AttachmentSource source,
  ) async {
    try {
      final picked = await pick(source);
      if (picked.isEmpty) return;
      final policy = await _policy(api);
      if (!mounted) return;
      final errors = validateAttachmentSelection(
        picked,
        existing: files,
        policy: policy,
      );
      if (errors.isEmpty) {
        setState(() => files = [...files, ...picked]);
      } else {
        _notify(errors.take(3).map(context.attachmentError).join('\n'));
      }
    } on AttachmentError catch (e) {
      if (mounted) _notify(context.attachmentError(e));
    } catch (_) {
      if (mounted) _notify(context.l10n.attachmentInvalid);
    }
  }

  Future<AttachmentPolicy> _policy(Api api) async {
    try {
      return await api.fetchAttachmentPolicy();
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        throw const AttachmentError(AttachmentProblem.unavailable);
      }
    } catch (_) {
      // The built-in limits are enough here. The server checks again.
    }
    return AttachmentPolicy.standard;
  }

  void _notify(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  /// Uploads the files that are still missing and returns every ID.
  Future<List<String>> uploadFiles(
    Api? api, {
    List<PendingAttachment>? sent,
    String? threadId,
    String? spaceId,
  }) async {
    final items = sent ?? files;
    if (api == null || items.isEmpty) return const [];
    if (mounted) setState(() => uploading = true);
    try {
      return [
        for (final file in items)
          (file.uploaded ??= await _upload(api, file, threadId, spaceId)).id,
      ];
    } finally {
      if (mounted) setState(() => uploading = false);
    }
  }

  Future<AttachmentRef> _upload(
    Api api,
    PendingAttachment file,
    String? threadId,
    String? spaceId,
  ) async {
    final List<int> bytes;
    try {
      bytes = await file.read();
    } catch (_) {
      throw AttachmentError(AttachmentProblem.unreadable, name: file.name);
    }
    try {
      return await api.uploadAttachment(
        name: file.name,
        bytes: bytes,
        contentType: file.contentType,
        threadId: threadId,
        spaceId: spaceId,
      );
    } on ApiException catch (e) {
      if (e.serverMessage == null) rethrow;
      throw AttachmentError(
        AttachmentProblem.rejected,
        name: file.name,
        message: e.serverMessage,
      );
    }
  }

  Widget attachButton(
    Api? api,
    PickAttachments pick, {
    required bool enabled,
  }) => PopupMenuButton<AttachmentSource>(
    tooltip: api == null
        ? context.l10n.attachPreview
        : context.l10n.attachFiles,
    enabled: enabled && api != null,
    icon: const Icon(Icons.add),
    onSelected: (source) => _attach(api!, pick, source),
    itemBuilder: (context) => [
      PopupMenuItem(
        value: AttachmentSource.files,
        child: Text(context.l10n.chooseFiles),
      ),
      PopupMenuItem(
        value: AttachmentSource.photos,
        child: Text(context.l10n.choosePhotos),
      ),
    ],
  );

  Widget pendingFiles({required bool enabled}) => files.isEmpty
      ? const SizedBox.shrink()
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 112),
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 6,
                  children: [
                    for (final file in files)
                      Chip(
                        label: Text(
                          context.l10n.detailPair(
                            file.name,
                            formatFileSize(file.size, context.l10n.localeName),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        deleteButtonTooltipMessage: context.l10n.removeFile(
                          file.name,
                        ),
                        onDeleted: enabled
                            ? () => setState(
                                () => files = [
                                  for (final f in files)
                                    if (f != file) f,
                                ],
                              )
                            : null,
                      ),
                  ],
                ),
              ),
            ),
            if (uploading)
              Text(
                context.l10n.uploadingFiles,
                style: Theme.of(context).textTheme.labelMedium,
              ),
          ],
        );
}

/// The files of a sent message. Tap one to download it.
class AttachmentChips extends StatelessWidget {
  const AttachmentChips(
    this.attachments,
    this.api, {
    super.key,
    this.save = saveAttachment,
  });
  final List<AttachmentRef> attachments;
  final Api? api;
  final SaveAttachment save;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 6,
    children: [
      for (final file in attachments)
        _AttachmentChip(file, api, save, key: ValueKey(file.id)),
    ],
  );
}

class _AttachmentChip extends StatefulWidget {
  const _AttachmentChip(this.file, this.api, this.save, {super.key});
  final AttachmentRef file;
  final Api? api;
  final SaveAttachment save;

  @override
  State<_AttachmentChip> createState() => _AttachmentChipState();
}

class _AttachmentChipState extends State<_AttachmentChip> {
  bool busy = false;

  Future<void> download() async {
    final messenger = ScaffoldMessenger.of(context);
    final strings = context.l10n;
    setState(() => busy = true);
    try {
      final bytes = await widget.api!.downloadAttachment(widget.file.id);
      if (await widget.save(widget.file, bytes)) {
        messenger.showSnackBar(SnackBar(content: Text(strings.fileSaved)));
      }
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(strings.downloadFailed)));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final size = formatFileSize(file.size, context.l10n.localeName);
    return ActionChip(
      avatar: busy
          ? const CircularProgressIndicator(strokeWidth: 2)
          : Icon(switch (file.category) {
              'image' => Icons.image_outlined,
              'pdf' => Icons.picture_as_pdf_outlined,
              'spreadsheet' => Icons.table_chart_outlined,
              'audio' => Icons.audiotrack,
              'video' => Icons.movie_outlined,
              'archive' => Icons.folder_zip_outlined,
              _ => Icons.description_outlined,
            }),
      avatarBoxConstraints: const BoxConstraints.tightFor(
        width: 20,
        height: 20,
      ),
      tooltip: context.l10n.downloadFile(file.name),
      onPressed: busy || widget.api == null ? null : download,
      label: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(
            file.extractedFileCount == null
                ? size
                : context.l10n.detailPair(
                    size,
                    context.l10n.archiveFiles('${file.extractedFileCount}'),
                  ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

/// Shows the usage measured by the server. Tap it for the details.
class ContextIndicator extends StatelessWidget {
  const ContextIndicator(this.usage, {super.key});
  final ContextUsage usage;

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final theme = Theme.of(context);
    final number = NumberFormat.decimalPattern(strings.localeName).format;
    return Tooltip(
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 8),
      message: [
        if (usage.model.isNotEmpty) usage.model,
        strings.contextTokens(
          number(usage.usedTokens),
          number(usage.inputBudget),
        ),
        strings.contextMemories(
          number(usage.memoriesIncluded),
          number(usage.memoriesTotal),
        ),
        strings.contextFiles(
          number(usage.filesIncluded),
          number(usage.filesTotal),
        ),
        strings.contextRecent(number(usage.recentMessages)),
        strings.contextSummarized(number(usage.summarizedMessages)),
        strings.contextModel(number(usage.contextWindow)),
        strings.contextReply(number(usage.replyBudget)),
      ].join('\n'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              strings.contextUsed('${usage.utilizationPct}'),
              style: theme.textTheme.labelSmall,
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 44,
              child: LinearProgressIndicator(
                value: (usage.utilizationPct / 100).clamp(0.0, 1.0),
                minHeight: 5,
                backgroundColor: theme.colorScheme.outlineVariant,
                color: switch (usage.level) {
                  'high' => BlastoPalette.of(context).danger,
                  'medium' => BlastoPalette.of(context).warning,
                  _ => BlastoPalette.of(context).success,
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
