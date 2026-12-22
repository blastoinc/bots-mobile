import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'credentials_sheet.dart';
import 'ops_panel.dart';
import 'remote_control.dart';

export 'remote_control.dart';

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
    transform.dispose();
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
      if (session?.sessionId != next?.sessionId ||
          (next is RemoteSession &&
              session is RemoteSession &&
              (session as RemoteSession).mode != next.mode)) {
        transform.value = Matrix4.identity();
        cursor = const Offset(.5, .5);
        prompts = [];
        promptTimer.stop();
      }
      if (next?.controlled != true) drag = false;
      session = next;
      if (next is RemoteSession && client is RemoteControlClient) {
        if (!silent ||
            promptTimer.elapsedMilliseconds >= 2000 ||
            !promptTimer.isRunning) {
          unawaited(checkPrompts(next));
        }
      }
      if (feedback != null) lastTap = feedback;
      if (!client.preview) {
        final delay =
            next is RemoteSession &&
                (next.frameDataUrl != null || next.frameUrl != null)
            ? Duration(milliseconds: (1000 / next.fps.clamp(2, 5)).round())
            : const Duration(seconds: 2);
        poll = Timer(delay, () => load(silent: true));
      }
    } catch (_) {
      if (request != revision) return;
      error = 'Could not verify browser state. Refresh to retry.';
    } finally {
      if (mounted && request == revision) setState(() => busy = false);
    }
  }

  final transform = TransformationController();
  bool trackpad = false, keyboard = false, drag = false;
  Offset cursor = const Offset(.5, .5);
  List<KeyChallenge> prompts = [];
  bool promptError = false;
  RemoteControlClient get remote => client as RemoteControlClient;
  final promptTimer = Stopwatch();
  int promptRevision = 0;
  Future<void> checkPrompts(RemoteSession s) async {
    final request = ++promptRevision;
    promptTimer
      ..reset()
      ..start();
    try {
      final result = await remote.challenges(s);
      if (mounted &&
          promptRevision == request &&
          session?.sessionId == s.sessionId) {
        setState(() {
          prompts = result;
          promptError = false;
        });
      }
    } catch (_) {
      if (mounted &&
          promptRevision == request &&
          session?.sessionId == s.sessionId) {
        setState(() {
          prompts = [];
          promptError = true;
        });
      }
    }
  }

  Future<void> review(RemoteSession s, KeyChallenge c) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Security Key · ${c.operation}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(c.rpId),
              Text(c.origin),
              FilledButton(
                onPressed: () => Navigator.pop(context, 'approve'),
                child: const Text('Approve'),
              ),
              if (!s.controlled)
                TextButton(
                  onPressed: () => Navigator.pop(context, 'takeover'),
                  child: const Text('Take Over'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(context, 'cancel'),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted ||
        action == null ||
        session?.sessionId != s.sessionId ||
        !prompts.any(
          (p) =>
              p.id == c.id &&
              p.origin == c.origin &&
              p.rpId == c.rpId &&
              p.operation == c.operation,
        )) {
      return;
    }
    final current = session!;
    await load(
      action: () async {
        if (action == 'takeover') return client.takeover(current);
        await remote.respond(s, c, approve: action == 'approve');
        prompts.removeWhere((p) => p.id == c.id);
        return current;
      },
    );
  }

  Future<void> passwords(RemoteSession s) async {
    final filled = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => CredentialsSheet(
        remote,
        s,
        canFill: () {
          final current = session;
          return mounted &&
              error == null &&
              !busy &&
              current is RemoteSession &&
              current.controlled &&
              current.sessionId == s.sessionId &&
              current.url == s.url &&
              current.mode == s.mode &&
              current.appName == s.appName &&
              current.activeWindowId == s.activeWindowId;
        },
      ),
    );
    if (mounted && filled == true) await load();
  }

  Future<void> windows(RemoteSession s) async {
    final id = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            if (s.windows.isEmpty)
              const ListTile(title: Text('No open windows')),
            for (final w in s.windows)
              ListTile(
                selected: w.id == s.activeWindowId || w.focused,
                title: Text(w.title),
                subtitle: Text(w.appName),
                onTap: () => Navigator.pop(context, w.id),
              ),
          ],
        ),
      ),
    );
    final current = session;
    if (mounted &&
        id != null &&
        current is RemoteSession &&
        current.sessionId == s.sessionId &&
        current.controlled) {
      await load(action: () => remote.focus(current, RemoteMode.app, id));
    }
  }

  RemotePoint atCursor(RemoteSession s, Offset p) => mapRemotePoint(
    Offset(p.dx * s.viewportWidth, p.dy * s.viewportHeight),
    Size(s.viewportWidth.toDouble(), s.viewportHeight.toDouble()),
    s,
  );

  // Coalesce motion while a network round trip is outstanding.
  Offset? pendingMove;
  bool moving = false;
  Future<void> move(RemoteSession s, Offset start) async {
    pendingMove = cursor;
    if (moving) return;
    moving = true;
    try {
      while (mounted &&
          pendingMove != null &&
          session?.sessionId == s.sessionId &&
          session!.controlled &&
          !busy &&
          error == null) {
        final end = pendingMove!;
        pendingMove = null;
        await remote.input(
          s,
          drag ? 'drag' : 'mouse_move',
          point: atCursor(s, end),
          from: drag ? atCursor(s, start) : null,
        );
        start = end;
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Pointer unavailable. Refresh to retry.');
      }
    } finally {
      moving = false;
    }
  }

  Widget viewer(RemoteSession s, bool enabled) => AspectRatio(
    aspectRatio: s.viewportWidth / s.viewportHeight,
    child: LayoutBuilder(
      builder: (context, box) {
        final size = box.biggest;
        return ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          child: InteractiveViewer(
            transformationController: transform,
            minScale: .5,
            maxScale: 4,
            boundaryMargin: EdgeInsets.all(size.longestSide),
            panEnabled: !trackpad,
            onInteractionUpdate: (event) {
              if (!trackpad || !enabled || event.pointerCount != 1) return;
              final old = cursor;
              final delta =
                  event.focalPointDelta / transform.value.getMaxScaleOnAxis();
              setState(
                () => cursor = Offset(
                  (old.dx + delta.dx / size.width).clamp(0, 1).toDouble(),
                  (old.dy + delta.dy / size.height).clamp(0, 1).toDouble(),
                ),
              );
              move(s, old);
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: !enabled || trackpad
                  ? null
                  : (event) {
                      // Child hit testing already inverts InteractiveViewer's matrix.
                      final p = mapRemotePoint(event.localPosition, size, s);
                      setState(() => cursor = Offset(p.nx, p.ny));
                      load(
                        action: () => remote.input(s, 'click', point: p),
                        feedback: 'Last tap · ${p.x}, ${p.y}',
                      );
                    },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  frame(s),
                  if (trackpad)
                    Positioned(
                      left: cursor.dx * size.width - 12,
                      top: cursor.dy * size.height - 12,
                      child: const IgnorePointer(
                        child: Icon(
                          Icons.my_location,
                          color: Colors.orange,
                          size: 24,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget controls(RemoteSession s, bool enabled) {
    final colors = Theme.of(context).colorScheme;
    final ready = !busy && error == null;
    final paused = s.controller == ControlOwner.paused;
    return OpsPanel(
      client.preview ? 'Live Browser' : 'Remote Computer & Browser',
      busy ? null : () => load(),
      [
        if (client.preview) const Text('Preview · Actions stay on this device'),
        if (error != null) Text(error!, style: TextStyle(color: colors.error)),
        Text(
          s.mode == RemoteMode.browser
              ? s.url
              : s.appName.isEmpty
              ? s.title
              : s.appName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusPill(
              paused
                  ? 'Paused'
                  : s.controlled
                  ? 'You Have Control'
                  : 'AI Controlling',
              s.controlled ? colors.tertiary : colors.primary,
            ),
            if (!s.controlled)
              FilledButton(
                onPressed: ready
                    ? () => load(action: () => remote.takeover(s))
                    : null,
                child: const Text('Take Over'),
              ),
            if (s.controlled || paused)
              FilledButton.tonal(
                onPressed: ready
                    ? () => load(action: () => remote.release(s))
                    : null,
                child: const Text('Hand Back to AI'),
              ),
            if (!paused)
              TextButton(
                onPressed: ready
                    ? () => load(action: () => remote.pauseAi(s))
                    : null,
                child: const Text('Pause AI'),
              ),
          ],
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final mode in RemoteMode.values)
              ChoiceChip(
                selected: s.mode == mode,
                label: Text(switch (mode) {
                  RemoteMode.desktop => 'Full Desktop',
                  RemoteMode.browser => 'Browser',
                  RemoteMode.app => 'Window Picker',
                }),
                onSelected: !enabled
                    ? null
                    : (_) => mode == RemoteMode.app
                          ? windows(s)
                          : load(action: () => remote.focus(s, mode)),
              ),
          ],
        ),
        if (promptError) const Text('Security key prompts unavailable'),
        for (final c in prompts)
          Card(
            child: ListTile(
              leading: const Icon(Icons.key),
              title: Text('Security Key · ${c.operation}'),
              subtitle: Text('${c.rpId}\n${c.origin}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: ready ? () => review(s, c) : null,
            ),
          ),
        viewer(s, enabled),
        LayoutBuilder(
          builder: (context, box) {
            void zoom(double target) {
              final matrix = transform.value;
              final center = Offset(
                box.maxWidth / 2,
                box.maxWidth * s.viewportHeight / s.viewportWidth / 2,
              );
              final scene = transform.toScene(center);
              final scale = target.clamp(.5, 4.0);
              final offset = center - scene * scale;
              transform.value = matrix.clone()
                ..setIdentity()
                ..translateByDouble(offset.dx, offset.dy, 0, 1)
                ..scaleByDouble(scale, scale, 1, 1);
            }

            return Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(
                  onPressed: () => transform.value = Matrix4.identity(),
                  child: const Text('Fit'),
                ),
                TextButton(
                  onPressed: () => zoom(s.viewportWidth / box.maxWidth),
                  child: const Text('100%'),
                ),
                IconButton(
                  tooltip: 'Zoom out',
                  onPressed: () =>
                      zoom(transform.value.getMaxScaleOnAxis() / 1.25),
                  icon: const Icon(Icons.remove),
                ),
                IconButton(
                  tooltip: 'Zoom in',
                  onPressed: () =>
                      zoom(transform.value.getMaxScaleOnAxis() * 1.25),
                  icon: const Icon(Icons.add),
                ),
                IconButton(
                  tooltip: 'Virtual Keyboard',
                  isSelected: keyboard,
                  onPressed: () => setState(() => keyboard = !keyboard),
                  icon: const Icon(Icons.keyboard),
                ),
                IconButton(
                  tooltip: 'Passwords & Secrets',
                  onPressed: enabled && !client.preview
                      ? () => passwords(s)
                      : null,
                  icon: const Icon(Icons.password),
                ),
              ],
            );
          },
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final pad in [false, true])
              ChoiceChip(
                label: Text(pad ? 'Trackpad Mouse Mode' : 'Direct Tap'),
                selected: trackpad == pad,
                onSelected: (_) => setState(() {
                  trackpad = pad;
                  drag = false;
                }),
              ),
          ],
        ),
        if (trackpad)
          Wrap(
            children: [
              for (final (label, type, dy) in [
                ('Left Click', 'click', null),
                ('Right Click', 'right_click', null),
                ('Double Click', 'double_click', null),
                ('Scroll Up', 'scroll', -240),
                ('Scroll Down', 'scroll', 240),
              ])
                TextButton(
                  onPressed: enabled
                      ? () => load(
                          action: () => remote.input(
                            s,
                            type,
                            point: atCursor(s, cursor),
                            deltaY: dy,
                          ),
                        )
                      : null,
                  child: Text(label),
                ),
              FilterChip(
                label: const Text('Drag'),
                selected: drag,
                onSelected: enabled ? (v) => setState(() => drag = v) : null,
              ),
            ],
          )
        else if (lastTap != null)
          Text(lastTap!),
        if (keyboard) ...[
          bar(input, 'Text', 'Send', enabled, () {
            if (input.text.isNotEmpty) {
              load(
                action: () async {
                  final result = await remote.type(s, input.text);
                  if (mounted) input.clear();
                  return result;
                },
              );
            }
          }),
          Wrap(
            children: [
              for (final key in [
                'Esc',
                'Tab',
                'Enter',
                'Ctrl',
                'Cmd',
                'Alt',
                'ArrowLeft',
                'ArrowUp',
                'ArrowDown',
                'ArrowRight',
              ])
                TextButton(
                  onPressed: enabled
                      ? () => load(
                          action: () =>
                              remote.input(s, 'shortcut', keys: [key]),
                        )
                      : null,
                  child: Text(key),
                ),
            ],
          ),
        ],
        if (s.mode == RemoteMode.browser)
          bar(address, 'URL', 'Go', enabled, () {
            final url = address.text.trim();
            if (url.isNotEmpty) load(action: () => remote.navigate(s, url));
          }),
      ],
    );
  }

  Widget frame(BrowserSession s) {
    final surface = Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.language, size: 32),
          Text(
            s.title.isEmpty ? s.url : s.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          Text(s.status),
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
    if (s is RemoteSession && client is RemoteControlClient) {
      return controls(s, enabled);
    }
    return OpsPanel('Live Browser', busy ? null : () => load(), [
      if (client.preview) const Text('Preview · Actions stay on this device'),
      if (error != null) Text(error!, style: TextStyle(color: colors.error)),
      if (s == null && busy) const LinearProgressIndicator(),
      if (s == null && !busy && error == null)
        const Text('No active browser session'),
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
              s.controlled ? 'You have control' : 'AI controlling',
              s.controlled ? colors.tertiary : colors.secondary,
            ),
            FilledButton(
              onPressed: busy || error != null
                  ? null
                  : () => load(
                      action: () =>
                          s.controlled ? client.release(s) : client.takeover(s),
                    ),
              child: Text(s.controlled ? 'Hand back to AI' : 'Take control'),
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
                          feedback: 'Last tap · $x, $y',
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
              ? lastTap ?? 'Tap the frame to interact'
              : 'Take control to navigate, tap or type.',
        ),
        const SizedBox(height: 12),
        bar(address, 'URL', 'Go', enabled, () {
          final url = address.text.trim();
          if (url.isNotEmpty) load(action: () => client.navigate(s, url));
        }),
        const SizedBox(height: 12),
        bar(input, 'Text', 'Send', enabled, () {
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
