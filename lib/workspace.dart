import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'composer.dart';
import 'conversations.dart';
import 'domain.dart';
import 'editor.dart';
import 'live_browser.dart';
import 'notifications.dart';
import 'questions.dart';
import 'shared_panel.dart';
import 'shared_spaces.dart';
import 'system_context.dart';
import 'vcs.dart';
import 'vcs_panel.dart';
import 'vibe_sync.dart';
import 'worker_info.dart';
import 'worksheets.dart';

class Workspace extends StatefulWidget {
  const Workspace(
    this.prefs,
    this.api,
    this.connect,
    this.toggleTheme, {
    super.key,
    this.device,
    this.serverSettings,
  });
  final SharedPreferences prefs;
  final Api? api;
  final Connect connect;
  final VoidCallback toggleTheme;
  final Widget? serverSettings;
  final PushDevice? device;
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  late final contextClient = SystemContextClient(widget.api);
  late final worksheets = WorksheetClient(widget.api);
  late final vibe = VibeSyncClient(widget.api);
  late final vcs = VcsClient(widget.api);
  late final store = Conversations(widget.prefs, widget.api);
  late final unread = Unread(widget.prefs, 'unread:${store.scope}');
  PushNotificationService? push;
  String? current, parent, error;
  bool settings = false, loading = true, leaving = false;
  final scaffold = GlobalKey<ScaffoldState>();
  final sending = <String>{};
  Timer? timer;
  AppLifecycleListener? lifecycle;
  Chat? get active => store.find(current);
  bool get wide => MediaQuery.sizeOf(context).width >= 760;
  @override
  void initState() {
    super.initState();
    unread.addListener(update);
    lifecycle = AppLifecycleListener(
      onResume: () async {
        await widget.prefs.reload();
        if (!mounted) return;
        unread.restore();
        update();
        if (current != null && !settings) await refresh(current!);
      },
    );
    load();
  }

  void update() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    timer?.cancel();
    lifecycle?.dispose();
    unread.dispose();
    push?.dispose();
    super.dispose();
  }

  void fail(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          e is FormatException
              ? e.message
              : 'Could not reach server. Try again.',
        ),
      ),
    );
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      await store.load();
      if (!mounted) return;
      current = store.chats.firstOrNull?.id;
      if (current != null) await refresh(current!);
      if (!mounted || widget.api == null) return;
      final device = widget.device ?? await FirebaseDevice.load();
      if (!mounted) return;
      push = PushNotificationService(
        widget.api!,
        device,
        widget.prefs,
        notification,
      )..addListener(update);
      try {
        await push!.start();
      } catch (_) {
        push?.error = "Notifications unavailable";
      }
    } catch (e) {
      error = 'Could not load workspace. Check your server or sign in again.';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> refresh(String id) async {
    try {
      await store.refresh(id);
      if (!mounted) return;
      if (id == current) {
        if (!settings) unread.read((chat: id, parent: null));
        if (parent != null) unread.read((chat: id, parent: parent));
        timer?.cancel();
        if (store.thinking.contains(id)) {
          timer = Timer(const Duration(seconds: 2), () => refresh(id));
        }
      }
      update();
    } catch (e) {
      fail(e);
    }
  }

  void notification(Target t, bool opened) {
    if (opened) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      open(t.chat, t.parent);
    } else {
      unread.receive(t);
      if (current == t.chat && !settings) refresh(t.chat);
    }
  }

  void open(String id, [String? thread]) {
    scaffold.currentState?.closeDrawer();
    if (store.find(id) == null) {
      fail(const FormatException('Conversation unavailable'));
      return;
    }
    setState(() {
      current = id;
      parent = thread;
      settings = false;
    });
    refresh(id);
  }

  Future<void> edit(bool group, [Chat? old]) async {
    scaffold.currentState?.closeDrawer();
    final result = await showDialog<Chat>(
      context: context,
      builder: (_) => Editor(group, store.bots, old),
    );
    if (result == null || !mounted) return;
    try {
      await store.edit(result, old == null);
      if (mounted) open(old?.id ?? store.chats.last.id);
    } catch (e) {
      fail(e);
    }
  }

  final changingScope = <String>{};

  Future<void> changeScope(Chat bot, bool enabled) async {
    if (!store.owns(bot) || !changingScope.add(bot.id)) return;
    update();
    final scope = enabled ? 'system_wide' : 'workspace';
    try {
      await widget.api?.setBotScope(bot.id, scope);
      if (!mounted) return;
      store.find(bot.id)?.visibilityScope = scope;
      store.save();
    } catch (e) {
      fail(e);
    } finally {
      changingScope.remove(bot.id);
      update();
    }
  }

  Future<void> leave(bool logout) async {
    setState(() => leaving = true);
    try {
      if (push?.registered != null) {
        await push!.setEnabled(false);
        if (push!.registered != null) {
          fail(
            const FormatException(
              'Server could not unregister this device. Remote alerts may continue.',
            ),
          );
          await widget.prefs.remove(push!.key);
        }
      }
      if (widget.api != null) {
        if (logout) {
          try {
            await widget.api!.call('logout', data: {});
          } catch (e) {
            fail(e);
          }
        }
        await storage.delete(key: widget.api!.url);
      }
      if (!mounted) return;
      await platformBadge(0);
      if (mounted) widget.connect(null, false);
    } catch (e) {
      fail(e);
    } finally {
      if (mounted) setState(() => leaving = false);
    }
  }

  Widget count(int n, Widget child) =>
      Badge.count(count: n, isLabelVisible: n > 0, child: child);
  Widget section(String name, Iterable<Chat> chats, {bool? group}) => Column(
    children: [
      ListTile(
        title: Text(name, style: Theme.of(context).textTheme.titleSmall),
        trailing: group == null
            ? null
            : IconButton(
                tooltip: group ? 'New group' : 'New bot',
                onPressed: () => edit(group),
                icon: const Icon(Icons.add),
              ),
      ),
      for (final c in chats) ...[
        ListTile(
          selected: current == c.id && !settings,
          selectedTileColor: Theme.of(context).colorScheme.primary
              .withValues(alpha: .08),
          leading: count(unread.conversation(c.id), Avatar(c)),
          title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: c.group ? null : scopeBadge(c.visibilityScope),
          onTap: () => open(c.id),
          trailing: IconButton(
            tooltip: c.pin ? 'Unpin ${c.name}' : 'Pin ${c.name}',
            icon: Icon(
              c.pin ? Icons.push_pin : Icons.push_pin_outlined,
              size: 18,
            ),
            onPressed: () => setState(() {
              c.pin = !c.pin;
              store.save();
            }),
          ),
        ),
        if (group != null)
          for (final t in unread.threads(c.id))
            ListTile(
              contentPadding: const EdgeInsets.only(left: 48, right: 20),
              leading: const Icon(Icons.subdirectory_arrow_right),
              title: Text(
                store
                        .history(c.id)
                        .where((m) => m.id == t.parent)
                        .firstOrNull
                        ?.text ??
                    'Thread',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Badge.count(count: unread.count(t)),
              onTap: () => open(c.id, t.parent),
            ),
      ],
    ],
  );
  Widget sidebar() => Material(
    color: Theme.of(context).colorScheme.surface,
    child: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(8),
        children: [
          ListTile(
            leading: const Icon(Icons.bolt),
            title: const Text(
              'Blasto Bots',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              widget.api?.url ?? 'Local preview',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Divider(),
          if (widget.api != null)
            ListTile(
              leading: const Icon(Icons.workspaces_outline),
              title: const Text('Personal Workspace'),
              subtitle: const Text('Shared Spaces'),
              trailing: const Icon(Icons.swap_horiz),
              onTap: () {
                scaffold.currentState?.closeDrawer();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SharedSpacesPage(SpacesClient(widget.api!)),
                  ),
                );
              },
            ),
          section('Pinned', store.chats.where((c) => c.pin)),
          section('Bots', store.bots, group: false),
          section('Groups', store.chats.where((c) => c.group), group: true),
          const Divider(),
          ListTile(
            leading: count(unread.total, const Icon(Icons.done_all)),
            title: const Text('Mark all read'),
            onTap: unread.clear,
          ),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('Settings'),
            onTap: () {
              scaffold.currentState?.closeDrawer();
              setState(() {
                settings = true;
                parent = null;
              });
            },
          ),
        ],
      ),
    ),
  );
  Widget preferences() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      ListTile(
        title: const Text('Server'),
        subtitle: Text(widget.api?.url ?? 'Local preview'),
        onTap: leaving ? null : () => leave(false),
        trailing: const Icon(Icons.swap_horiz),
      ),
      OutlinedButton(
        onPressed: leaving || push?.busy == true ? null : () => leave(false),
        child: const Text('Switch server'),
      ),
      SwitchListTile(
        title: const Text('Dark theme'),
        value: Theme.of(context).brightness == Brightness.dark,
        onChanged: (_) => widget.toggleTheme(),
      ),
      SwitchListTile(
        title: const Text('Push notifications'),
        subtitle: Text(push?.status ?? 'Unavailable in preview'),
        value: push?.registered != null,
        onChanged: push == null || push!.busy
            ? null
            : (v) => push!.setEnabled(v),
      ),
      if (push != null)
        TextButton(
          onPressed: push!.busy ? null : () => push!.setEnabled(true),
          child: const Text('Request permission and register'),
        ),
      ListTile(
        title: const Text('Mark all read'),
        trailing: Badge.count(count: unread.total),
        onTap: unread.clear,
      ),
      ListTile(
        title: const Text('System-Wide Learned Context'),
        onTap: () => openPanel(SystemContextPanel(contextClient)),
      ),
      ListTile(
        title: const Text('Planning worksheets'),
        onTap: () => openPanel(WorksheetsPanel(worksheets)),
      ),
      for (final bot in store.bots)
        SwitchListTile(
          title: Text(bot.name),
          subtitle: const Text('System-Wide visibility'),
          value: bot.visibilityScope == 'system_wide',
          onChanged: store.owns(bot) && !changingScope.contains(bot.id)
              ? (enabled) => changeScope(bot, enabled)
              : null,
        ),
      ?widget.serverSettings,
      if (widget.api != null)
        OutlinedButton(
          onPressed: leaving || push?.busy == true ? null : () => leave(true),
          child: const Text('Sign out'),
        ),
    ],
  );
  Widget message(Chat chat, Message m, {bool root = false}) {
    final bot = store.bots.where((b) => b.name == m.sender).firstOrNull;
    final theme = Theme.of(context);
    final colors = bubble(
      bot?.color ?? theme.colorScheme.secondary,
      theme.brightness == Brightness.dark,
    );
    final thread = store.history(chat.id).where((v) => v.parent == m.id);
    final replies = thread.length;
    final question = m.sender == 'You' ? null : m.question;
    final response = question == null
        ? null
        : thread.where((v) => v.sender == 'You').firstOrNull;
    final n = unread.count((chat: chat.id, parent: m.id));
    return Align(
      key: ValueKey(m.id),
      alignment: m.sender == 'You'
          ? Alignment.centerRight
          : Alignment.centerLeft,
      child: Card(
        elevation: 0,
        color: colors.bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: root ? null : () => open(chat.id, m.id),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (bot != null)
                  SizedBox.square(dimension: 30, child: Avatar(bot)),
                Text(
                  m.sender,
                  style: TextStyle(
                    color: colors.text,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (m.text.isNotEmpty && m.text != question?.question)
                  Text(m.text, style: TextStyle(color: colors.text)),
                if (question != null && response != null) ...[
                  Text(question.question),
                  Text(
                    'Your answer · ${response.text}',
                    style: theme.textTheme.labelLarge,
                  ),
                ] else if (question != null)
                  QuestionCard(
                    question,
                    (text) => send(chat, m.id, text, null, null),
                    key: ValueKey(m.id),
                  ),
                if (m.worksheetId != null)
                  OutlinedButton(
                    onPressed: () => openPanel(
                      WorksheetsPanel(worksheets, id: m.worksheetId),
                    ),
                    child: const Text('Open worksheet'),
                  ),
                if (!root)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, right: 8),
                    child: count(
                      n,
                      Text(
                        replies == 0
                            ? 'Reply'
                            : '$replies ${replies == 1 ? "reply" : "replies"}',
                        style: TextStyle(
                          color: colors.text,
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void back() {
    if (settings) {
      setState(() => settings = false);
      if (current != null) refresh(current!);
      return;
    }
    final previous = store
        .history(current!)
        .where((m) => m.id == parent)
        .firstOrNull
        ?.parent;
    open(current!, previous);
  }

  Widget pane(Chat chat, String? thread) {
    final all = store.history(chat.id);
    final root = all.where((m) => m.id == thread).firstOrNull;
    final items = all
        .where((m) => m.parent == thread)
        .toList()
        .reversed
        .toList();
    return Column(
      children: [
        if (thread == null)
          VibeContextBar(
            vibe,
            widget.prefs,
            chat.id,
            items,
            bot: chat.group ? null : chat,
            key: ValueKey(chat.id),
          ),
        if (thread != null)
          ListTile(
            title: const Text('Thread'),
            leading: IconButton(
              tooltip: 'Back',
              onPressed: back,
              icon: const Icon(Icons.arrow_back),
            ),
            trailing: IconButton(
              tooltip: 'Close thread',
              onPressed: () => open(chat.id),
              icon: const Icon(Icons.close),
            ),
          ),
        Expanded(
          child: ListView(
            key: ValueKey((chat.id, thread)),
            reverse: true,
            padding: const EdgeInsets.all(10),
            children: [
              for (final m in items) message(chat, m),
              if (root != null)
                message(chat, root, root: true)
              else if (thread != null)
                const Text('Original message unavailable')
              else if (items.isEmpty)
                Text(
                  chat.group
                      ? store.bots
                            .where((b) => chat.members!.contains(b.id))
                            .map((b) => '@${b.name}')
                            .join(' · ')
                      : chat.role,
                ),
            ],
          ),
        ),
        if (store.thinking.contains(chat.id) || sending.contains(chat.id))
          const LinearProgressIndicator(),
        Composer(widget.api, chat.group, (text, model, voice) async {
          return send(chat, thread, text, model, voice);
        }, key: ValueKey((chat.id, thread))),
      ],
    );
  }

  Future<bool> send(
    Chat chat,
    String? thread,
    String text,
    Model? model,
    Model? voice,
  ) async {
    if (!sending.add(chat.id)) return false;
    update();
    try {
      await store.send(
        chat,
        text,
        thread,
        model,
        voice,
        vibeProjectId: widget.prefs.getString(vibe.linkKey(chat.id)),
      );
      if (mounted) await refresh(chat.id);
      return true;
    } catch (e) {
      fail(e);
      return false;
    } finally {
      sending.remove(chat.id);
      update();
    }
  }

  void openPanel(Widget panel) {
    if (wide) {
      showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          clipBehavior: Clip.antiAlias,
          child: SizedBox(width: 680, height: 820, child: panel),
        ),
      );
    } else {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        clipBehavior: Clip.antiAlias,
        builder: (_) => FractionallySizedBox(heightFactor: .94, child: panel),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = active;
    final split = wide && parent != null && !settings && chat != null;
    return PopScope(
      canPop: parent == null && !settings,
      onPopInvokedWithResult: (done, _) {
        if (!done) back();
      },
      child: Scaffold(
        key: scaffold,
        drawer: wide ? null : Drawer(child: sidebar()),
        body: SafeArea(
          child: Row(
            children: [
              if (wide) ...[
                SizedBox(width: 240, child: sidebar()),
                const VerticalDivider(width: 1),
              ],
              Expanded(
                child: Column(
                  children: [
                    Row(
                      children: [
                        if (!wide)
                          IconButton(
                            tooltip: 'Menu',
                            icon: count(unread.total, const Icon(Icons.menu)),
                            onPressed: () =>
                                scaffold.currentState!.openDrawer(),
                          ),
                        if (settings)
                          IconButton(
                            onPressed: back,
                            icon: const Icon(Icons.arrow_back),
                          ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              settings
                                  ? 'Settings'
                                  : chat?.name ?? 'Blasto Bots',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ),
                        if (!settings) ...[
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Live Browser',
                            icon: const Icon(Icons.language),
                            onPressed: () => openPanel(
                              LiveBrowserPanel(RemoteControlClient(widget.api)),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Worker System Info',
                            icon: const Icon(Icons.dns_outlined),
                            onPressed: () => openPanel(
                              WorkerInfoPanel(WorkerInfoClient(widget.api)),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: "Source Control (VCS)",
                            icon: const Icon(Icons.account_tree_outlined),
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => VcsPanel(vcs),
                              ),
                            ),
                          ),
                        ],
                        if (chat != null && !settings) ...[
                          IconButton(
                            tooltip: 'Refresh',
                            onPressed: () => refresh(chat.id),
                            icon: const Icon(Icons.refresh),
                          ),
                          IconButton(
                            tooltip: 'Edit',
                            onPressed: () => edit(chat.group, chat),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                        ],
                      ],
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: settings
                          ? preferences()
                          : loading
                          ? const Center(child: CircularProgressIndicator())
                          : error != null
                          ? Center(
                              child: TextButton(
                                onPressed: load,
                                child: Text('$error Retry'),
                              ),
                            )
                          : chat == null
                          ? Center(
                              child: TextButton(
                                onPressed: () => edit(false),
                                child: const Text('New bot'),
                              ),
                            )
                          : pane(chat, null),
                    ),
                  ],
                ),
              ),
              if (split) ...[
                const VerticalDivider(width: 1),
                Expanded(child: pane(chat, parent)),
              ],
            ],
          ),
        ),
        bottomSheet: !wide && parent != null && chat != null
            ? FractionallySizedBox(
                heightFactor: .9,
                child: SafeArea(child: pane(chat, parent)),
              )
            : null,
      ),
    );
  }
}
