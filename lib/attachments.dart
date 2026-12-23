// Mirrors ATTACHMENT_POLICY in blastoinc/bots. Clients check early and the
// server repeats every check, including the file content.
const _mb = 1024 * 1024;

enum AttachmentCategory {
  image,
  pdf,
  document,
  spreadsheet,
  text,
  audio,
  video,
  archive,
}

/// The size limit in MB and the extensions of each content type.
const _categories = <AttachmentCategory, (int, Map<String, String>)>{
  AttachmentCategory.image: (
    10,
    {
      'image/png': 'png',
      'image/jpeg': 'jpg jpeg',
      'image/webp': 'webp',
      'image/gif': 'gif',
      'image/bmp': 'bmp',
      'image/avif': 'avif',
      'image/heic': 'heic heif',
    },
  ),
  AttachmentCategory.pdf: (25, {'application/pdf': 'pdf'}),
  AttachmentCategory.document: (
    15,
    {
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document':
          'docx',
      'application/vnd.openxmlformats-officedocument.presentationml.presentation':
          'pptx',
      'application/rtf': 'rtf',
      'application/vnd.oasis.opendocument.text': 'odt',
      'application/vnd.oasis.opendocument.presentation': 'odp',
      'application/epub+zip': 'epub',
    },
  ),
  AttachmentCategory.spreadsheet: (
    15,
    {
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet':
          'xlsx',
      'application/vnd.oasis.opendocument.spreadsheet': 'ods',
      'text/csv': 'csv',
      'text/tab-separated-values': 'tsv',
    },
  ),
  AttachmentCategory.text: (
    5,
    {
      'text/plain':
          'txt log toml ini cfg conf properties diff patch ts tsx css scss '
          'less sql graphql go rs java kt swift c h cpp hpp cs dart',
      'text/markdown': 'md markdown',
      'application/json': 'json',
      'application/yaml': 'yaml yml',
    },
  ),
  AttachmentCategory.audio: (
    25,
    {
      'audio/mpeg': 'mp3',
      'audio/wav': 'wav',
      'audio/mp4': 'm4a',
      'audio/ogg': 'ogg',
      'audio/flac': 'flac',
      'audio/aac': 'aac',
      'audio/webm': 'webm',
    },
  ),
  AttachmentCategory.video: (
    25,
    {
      'video/mp4': 'mp4',
      'video/quicktime': 'mov',
      'video/webm': 'webm',
      'video/x-matroska': 'mkv',
    },
  ),
  AttachmentCategory.archive: (
    25,
    {
      'application/zip': 'zip',
      'application/x-tar': 'tar',
      'application/gzip': 'tar.gz tgz gz',
      'application/x-bzip2': 'tar.bz2 bz2',
      'application/x-xz': 'tar.xz xz',
      'application/x-7z-compressed': '7z',
    },
  ),
};

const _blocked =
    // Programs
    'exe dll msi com scr pif cpl elf bin so dylib macho app dmg pkg deb rpm '
    'apk ipa wasm jar class '
    // Scripts
    'sh bash zsh fish bat cmd ps1 psm1 vbs vbe js mjs cjs jse wsf wsh hta py '
    'rb pl php asp aspx jsp cgi lua '
    // Active markup
    'html htm xhtml svg swf '
    // Macro files, shortcuts and disk images
    'docm xlsm pptm dotm xltm potm lnk url reg inf iso img vhd';

Iterable<String> _dotted(String names) => names.split(' ').map((n) => '.$n');

/// The lowercase extension with its dot. Archive suffixes such as .tar.gz win
/// over the last part.
String attachmentExtension(String name) =>
    RegExp(r'\.tar\.(?:gz|bz2|xz)$|\.[^.]*$').stringMatch(
      name.toLowerCase().replaceFirst(RegExp(r'[\s.]+$'), ''),
    ) ??
    '';

({AttachmentCategory category, String contentType})? _typeOf(String name) {
  final extension = attachmentExtension(name);
  ({AttachmentCategory category, String contentType})? found;
  // The last match wins, so .webm is video, as on the server.
  for (final MapEntry(key: category, value: (_, types))
      in _categories.entries) {
    for (final MapEntry(key: contentType, value: names) in types.entries) {
      if (_dotted(names).contains(extension)) {
        found = (category: category, contentType: contentType);
      }
    }
  }
  return found;
}

AttachmentCategory? attachmentCategory(String name) => _typeOf(name)?.category;

int _int(Object? value) => value is num ? value.round() : 0;

class AttachmentPolicy {
  const AttachmentPolicy({
    required this.maxFiles,
    required this.maxTotalBytes,
    required this.limits,
    required this.blocked,
  });

  /// Reads GET /api/attachments/policy and keeps the built-in value of
  /// anything that is missing.
  factory AttachmentPolicy.fromJson(Map<String, dynamic> j) {
    final limits = <String, int>{};
    if (j['categories'] case final Map<String, dynamic> categories) {
      for (final category in categories.values.whereType<Map>()) {
        final max = _int(category['max_bytes']);
        for (final type in (category['types'] as List? ?? []).whereType<Map>()) {
          for (final extension
              in (type['extensions'] as List? ?? []).whereType<String>()) {
            if (max > (limits[extension] ?? 0)) limits[extension] = max;
          }
        }
      }
    }
    final files = _int(j['max_attachments_per_message']);
    final total = _int(j['max_total_bytes']);
    return AttachmentPolicy(
      maxFiles: files > 0 ? files : standard.maxFiles,
      maxTotalBytes: total > 0 ? total : standard.maxTotalBytes,
      limits: limits.isEmpty ? standard.limits : limits,
      blocked: {
        ...standard.blocked,
        ...(j['blocked_extensions'] as List? ?? []).whereType<String>(),
      },
    );
  }

  static final standard = AttachmentPolicy(
    maxFiles: 10,
    maxTotalBytes: 50 * _mb,
    limits: {
      for (final (max, types) in _categories.values)
        for (final names in types.values)
          for (final extension in _dotted(names)) extension: max * _mb,
    },
    blocked: _dotted(_blocked).toSet(),
  );

  final int maxFiles, maxTotalBytes;

  /// Allowed extensions with their size limit in bytes.
  final Map<String, int> limits;
  final Set<String> blocked;
}

enum AttachmentProblem {
  blocked,
  unsupported,
  empty,
  tooLarge,
  tooMany,
  totalTooLarge,

  /// The device could not read the file.
  unreadable,

  /// The server refused the upload and [AttachmentError.message] says why.
  rejected,

  /// The server has no attachment support.
  unavailable,
}

class AttachmentError implements Exception {
  const AttachmentError(this.problem, {this.name, this.limit, this.message});
  final AttachmentProblem problem;
  final String? name, message;

  /// Files for [AttachmentProblem.tooMany], otherwise MB.
  final int? limit;

  @override
  String toString() => 'AttachmentError(${problem.name})';
}

/// Checks newly [selected] files together with the [existing] ones. An empty
/// result means that all of them can be attached.
List<AttachmentError> validateAttachmentSelection(
  List<PendingAttachment> selected, {
  List<PendingAttachment> existing = const [],
  AttachmentPolicy? policy,
}) {
  final rules = policy ?? AttachmentPolicy.standard;
  if (existing.length + selected.length > rules.maxFiles) {
    return [AttachmentError(AttachmentProblem.tooMany, limit: rules.maxFiles)];
  }
  final errors = <AttachmentError>[];
  for (final PendingAttachment(:name, :size) in selected) {
    final extension = attachmentExtension(name);
    final max = rules.limits[extension];
    if (rules.blocked.contains(extension)) {
      errors.add(AttachmentError(AttachmentProblem.blocked, name: name));
    } else if (max == null) {
      errors.add(AttachmentError(AttachmentProblem.unsupported, name: name));
    } else if (size <= 0) {
      errors.add(AttachmentError(AttachmentProblem.empty, name: name));
    } else if (size > max) {
      errors.add(
        AttachmentError(
          AttachmentProblem.tooLarge,
          name: name,
          limit: max ~/ _mb,
        ),
      );
    }
  }
  final total = [...existing, ...selected].fold(0, (sum, f) => sum + f.size);
  if (errors.isEmpty && total > rules.maxTotalBytes) {
    errors.add(
      AttachmentError(
        AttachmentProblem.totalTooLarge,
        limit: rules.maxTotalBytes ~/ _mb,
      ),
    );
  }
  return errors;
}

/// A file chosen on the device. Its bytes are read only when it is uploaded.
class PendingAttachment {
  PendingAttachment({
    required this.name,
    required this.size,
    required this.read,
    String? contentType,
  }) : contentType =
           contentType ??
           _typeOf(name)?.contentType ??
           'application/octet-stream';

  final String name, contentType;
  final int size;
  final Future<List<int>> Function() read;

  /// Set after the upload, so a retry sends only what is missing.
  AttachmentRef? uploaded;
}

/// A file stored by the Bots server.
class AttachmentRef {
  AttachmentRef.fromJson(Map<String, dynamic> j)
    : id = j['id'] ?? '',
      name = j['name'] ?? '',
      contentType = j['content_type'] ?? 'application/octet-stream',
      size = _int(j['size_bytes']),
      category = j['category'] ?? '',
      url = j['download_url'] ?? '/api/attachments/${j['id'] ?? ''}',
      extractedFileCount = j['entry_count'] is num
          ? _int(j['entry_count'])
          : null;

  /// Older servers and messages without files have no list.
  static List<AttachmentRef> list(Object? value) => [
    if (value is List)
      for (final j in value.whereType<Map<String, dynamic>>())
        AttachmentRef.fromJson(j),
  ];

  final String id, name, contentType, url;

  /// The server category as text, so a new one never breaks an older app.
  final String category;
  final int size;

  /// Files found inside an archive that the server opened.
  final int? extractedFileCount;

  Map<String, dynamic> get json => {
    'id': id,
    'name': name,
    'content_type': contentType,
    'size_bytes': size,
    'category': category,
    'download_url': url,
    'entry_count': ?extractedFileCount,
  };
}

/// The model context measured by the server. The app only displays it.
class ContextUsage {
  ContextUsage._(Map<String, dynamic> j)
    : model = j['model'] ?? '',
      level = j['level'] ?? 'low',
      contextWindow = _int(j['context_window']),
      replyBudget = _int(j['reply_budget']),
      inputBudget = _int(j['input_budget']),
      usedTokens = _int(j['used_tokens']),
      utilizationPct = _int(j['utilization_pct']),
      memoriesIncluded = _int(j['memories_included']),
      memoriesTotal = _int(j['memories_total']),
      filesIncluded = _int(j['files_included']),
      filesTotal = _int(j['files_total']),
      recentMessages = _int(j['recent_messages']),
      summarizedMessages = _int(j['summarized_messages']);

  /// Null when the server does not report usage.
  static ContextUsage? read(Object? j) =>
      j is Map<String, dynamic> && j['utilization_pct'] is num
      ? ContextUsage._(j)
      : null;

  final String model;

  /// low, medium or high.
  final String level;
  final int contextWindow, replyBudget, inputBudget, usedTokens;
  final int utilizationPct;
  final int memoriesIncluded, memoriesTotal, filesIncluded, filesTotal;
  final int recentMessages, summarizedMessages;
}
