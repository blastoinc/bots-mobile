import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' show ClientException;

import 'domain.dart';
import 'localization.dart';
import 'ops_panel.dart';

class BrowserSession {
  BrowserSession.fromJson(Json json)
    : _fields = json,
      sessionId = (json['sessionId'] ?? json['id'])?.toString() ?? '',
      url = json['url'] ?? '',
      title = json['title'] ?? '',
      controlOwner = json['controlOwner'] == 'user' ? 'user' : 'ai',
      frameDataUrl = json['frameDataUrl'],
      frameUrl = json['frameUrl'],
      viewportWidth = json['viewportWidth'] ?? 1280,
      viewportHeight = json['viewportHeight'] ?? 720,
      status = json['status'] ?? 'active' {
    if (viewportWidth <= 0 || viewportHeight <= 0 || sessionId.isEmpty) {
      throw const FormatException('Invalid browser session');
    }
  }
  final Json _fields;
  final String sessionId, url, title, controlOwner, status;
  final String? frameDataUrl, frameUrl;
  final int viewportWidth, viewportHeight;
  bool get controlled => controlOwner == 'user';
}

class LiveBrowserClient {
  LiveBrowserClient(this.api);
  final Api? api;
  bool preview = false;

  final Json _demo = {
    'sessionId': 'preview',
    'url': 'https://example.org',
    'title': 'Example page',
    'status': 'Preview',
  };

  Future<BrowserSession?> current({bool allowPreview = true}) async {
    final server = api;
    if (server != null) {
      try {
        final result = await server.call('browser/sessions');
        final sessions = (result['sessions'] as List? ?? []).whereType<Json>();
        final Json? session =
            result['session'] ??
            sessions.where((s) => s['status'] == 'active').firstOrNull ??
            sessions.firstOrNull ??
            (result.containsKey('sessionId') ? result : null);
        preview = false;
        return session == null ? null : BrowserSession.fromJson(session);
      } catch (e) {
        if (!allowPreview ||
            (e is! ClientException && e is! TimeoutException)) {
          rethrow;
        }
      }
    }
    preview = true;
    return BrowserSession.fromJson(_demo);
  }

  Future<BrowserSession> _post(
    BrowserSession session,
    String action, [
    Json body = const {},
  ]) async {
    if (!session.controlled && action != 'takeover') {
      throw StateError('Take control first');
    }
    final result = preview
        ? <String, dynamic>{}
        : await api!.call(
            'browser/sessions/${Uri.encodeComponent(session.sessionId)}/$action',
            data: body,
          );
    final Json changes = result['session'] ?? result;
    final fields = {
      ...session._fields,
      if (action == 'takeover') 'controlOwner': 'user',
      if (action == 'release') 'controlOwner': 'ai',
      if (action == 'navigate') 'url': body['url'],
      ...changes,
    };
    if (preview) _demo.addAll(fields);
    return BrowserSession.fromJson(fields);
  }

  Future<BrowserSession> takeover(BrowserSession s) => _post(s, 'takeover');
  Future<BrowserSession> release(BrowserSession s) => _post(s, 'release');
  Future<BrowserSession> navigate(BrowserSession s, String url) =>
      _post(s, 'navigate', {'url': url});
  Future<BrowserSession> tap(BrowserSession s, int x, int y) =>
      _post(s, 'tap', {'x': x, 'y': y});
  Future<BrowserSession> type(BrowserSession s, String text) =>
      _post(s, 'type', {'text': text});
}

class LiveBrowserPanel extends StatefulWidget {
  const LiveBrowserPanel(this.client, {super.key});
  final LiveBrowserClient client;
  @override
  State<LiveBrowserPanel> createState() => _LiveBrowserPanelState();
}

class _LiveBrowserPanelState extends State<LiveBrowserPanel> {
  final address = TextEditingController();
  final input = TextEditingController();
  BrowserSession? session;
  Timer? poll;
  int revision = 0;
  bool busy = false;
  String? error, lastTap;
  LiveBrowserClient get client => widget.client;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    poll?.cancel();
    address.dispose();
    input.dispose();
    super.dispose();
  }

  Future<void> load({
    Future<BrowserSession> Function()? action,
    bool silent = false,
    String? feedback,
  }) async {
    if (busy) return;
    poll?.cancel();
    // Input can supersede an in-flight background poll.
    final request = ++revision;
    if (!silent) {
      setState(() {
        busy = true;
        error = null;
      });
    }
    try {
      final next = action == null
          ? await client.current(allowPreview: !silent && session == null)
          : await action();
      if (!mounted || request != revision) return;
      if (session?.sessionId != next?.sessionId || next?.controlled != true) {
        input.clear();
        lastTap = null;
        address.text = next?.url ?? '';
      } else if (session?.url != next?.url) {
        address.text = next!.url;
        lastTap = null;
      }
      session = next;
      if (feedback != null) lastTap = feedback;
      if (!client.preview) {
        poll = Timer(const Duration(seconds: 2), () => load(silent: true));
      }
    } catch (_) {
      if (!mounted || request != revision) return;
      error = context.l10n.browserError;
    } finally {
      if (mounted && request == revision) setState(() => busy = false);
    }
  }

  Widget frame(BrowserSession s) {
    final surface = Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.language, size: 32),
          Text(
            s.title.isEmpty
                ? s.url
                : client.preview
                ? context.l10n.sample(s.title)
                : s.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(
            client.preview
                ? context.l10n.sample(s.status)
                : context.l10n.label(s.status),
          ),
        ],
      ),
    );
    final data = s.frameDataUrl;
    if (data != null) {
      try {
        return Image.memory(
          UriData.parse(data).contentAsBytes(),
          fit: BoxFit.fill,
          errorBuilder: (_, _, _) => surface,
        );
      } on FormatException {
        return surface;
      }
    }
    final url = s.frameUrl;
    if (url == null || url.isEmpty) return surface;
    return Image.network(
      Uri.parse('${client.api?.url}/').resolve(url).toString(),
      fit: BoxFit.fill,
      errorBuilder: (_, _, _) => surface,
    );
  }

  Widget bar(
    TextEditingController controller,
    String label,
    String button,
    bool enabled,
    VoidCallback submit,
  ) => Row(
    spacing: 8,
    children: [
      Expanded(
        child: TextField(
          controller: controller,
          enabled: enabled,
          decoration: InputDecoration(labelText: label),
          keyboardType: controller == address
              ? TextInputType.url
              : TextInputType.text,
          onSubmitted: (_) => submit(),
        ),
      ),
      FilledButton.tonal(
        onPressed: enabled ? submit : null,
        child: Text(button),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final s = session;
    final enabled = s?.controlled == true && !busy && error == null;
    return OpsPanel(context.l10n.liveBrowser, busy ? null : () => load(), [
      if (client.preview) Text(context.l10n.previewActions),
      if (error != null) Text(error!, style: TextStyle(color: colors.error)),
      if (s == null && busy) const LinearProgressIndicator(),
      if (s == null && !busy && error == null) Text(context.l10n.noSession),
      if (s != null) ...[
        Text(
          s.url,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(
              s.controlled ? context.l10n.userControl : context.l10n.aiControl,
              s.controlled ? colors.tertiary : colors.secondary,
            ),
            FilledButton(
              onPressed: busy || error != null
                  ? null
                  : () => load(
                      action: () =>
                          s.controlled ? client.release(s) : client.takeover(s),
                    ),
              child: Text(
                s.controlled
                    ? context.l10n.returnControl
                    : context.l10n.takeControl,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card.outlined(
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          child: AspectRatio(
            aspectRatio: s.viewportWidth / s.viewportHeight,
            child: LayoutBuilder(
              builder: (context, constraints) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: !enabled
                    ? null
                    : (event) {
                        final point = event.localPosition;
                        final x =
                            (point.dx * s.viewportWidth / constraints.maxWidth)
                                .floor()
                                .clamp(0, s.viewportWidth - 1);
                        final y =
                            (point.dy *
                                    s.viewportHeight /
                                    constraints.maxHeight)
                                .floor()
                                .clamp(0, s.viewportHeight - 1);
                        load(
                          action: () => client.tap(s, x, y),
                          feedback: context.l10n.lastTap(x, y),
                        );
                      },
                child: frame(s),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          s.controlled
              ? lastTap ?? context.l10n.tapFrame
              : context.l10n.controlHint,
        ),
        const SizedBox(height: 12),
        bar(address, 'URL', context.l10n.go, enabled, () {
          final url = address.text.trim();
          if (url.isNotEmpty) load(action: () => client.navigate(s, url));
        }),
        const SizedBox(height: 12),
        bar(input, context.l10n.textLabel, context.l10n.send, enabled, () {
          if (input.text.isEmpty) return;
          load(
            action: () async {
              final result = await client.type(s, input.text);
              if (mounted) input.clear();
              return result;
            },
          );
        }),
      ],
    ]);
  }
}
