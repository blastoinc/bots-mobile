import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_switcher.dart';
import 'attachment_widgets.dart';
import 'car_voice.dart';
import 'composer.dart';
import 'conversations.dart';
import 'core_sso.dart';
import 'domain.dart';
import 'editor.dart';
import 'help_screen.dart';
import 'live_browser.dart';
import 'localization.dart';
import 'notifications.dart';
import 'questions.dart';
import 'schedules.dart';
import 'schedules_page.dart';
import 'shared_panel.dart';
import 'shared_spaces.dart';
import 'switcher_bar.dart';
import 'system_context.dart';
import 'theme.dart';
import 'vcs.dart';
import 'vcs_panel.dart';
import 'vibe_sync.dart';
import 'worker_info.dart';
import 'worksheets.dart';

class Workspace extends StatefulWidget {
  const Workspace(
    this.prefs,
    this.api,
    this.connect, {
    super.key,
    this.device,
    this.serverSettings,
    this.themes,
  });
  final SharedPreferences prefs;
  final Api? api;
  final Connect connect;
  final ThemeController? themes;
  final Widget? serverSettings;
  final PushDevice? device;
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  late final voice = CarVoiceController(widget.prefs, widget.api);
  late final contextClient = SystemContextClient(widget.api);
  late final worksheets = WorksheetClient(widget.api);
  late final vibe = VibeSyncClient(widget.api);
  late final vcs = VcsClient(widget.api);
  late final store = Conversations(widget.prefs, widget.api);
  late final unread = Unread(widget.prefs, 'unread:${store.scope}');
  PushNotificationService? push;
  String? current, parent;
  bool loadFailed = false;
  bool settings = false, loading = true, leaving = false;
  final scaffold = GlobalKey<ScaffoldState>();
  final sending = <String>{};
  Timer? timer;
  Timer? revisionTimer;
  late final switcher = SwitcherController(widget.api);

  void monitorSwitcher() {
    revisionTimer?.cancel();
    if (widget.api != null && !leaving) {
      revisionTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        unawaited(switcher.checkRevision());
      });
    }
  }

  AppLifecycleListener? lifecycle;
  Chat? get active => store.find(current);
  bool get wide => MediaQuery.sizeOf(context).width >= 760;
  @override
  void initState() {
    super.initState();
    unread.addListener(update);
    switcher.addListener(update);
    unawaited(switcher.refresh());
    monitorSwitcher();
    lifecycle = AppLifecycleListener(
      onInactive: () => revisionTimer?.cancel(),
      onResume: () async {
        monitorSwitcher();
        unawaited(switcher.refresh(resumed: true));
        await widget.prefs.reload();
        if (!mounted) return;
        unread.restore();
        update();
        if (current != null && !settings) await refresh(current!);
        if (!mounted || loading || loadFailed) return;
        try {
          await store.refreshCatalog();
          update();
        } catch (_) {
          // Keep the last known models until the server is reachable.
        }
      },
    );
    load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    voice.useAppLanguage(context.l10n.localeName);
  }

  void update() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    timer?.cancel();
    lifecycle?.dispose();
    revisionTimer?.cancel();
    switcher.removeListener(update);
    switcher.dispose();
    voice.dispose();
    unread.dispose();
    push?.dispose();
    super.dispose();
  }

  void fail(Object e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          e is ApiException
              ? context.l10n.httpError(e.statusCode)
              : e is String
              ? e
              : context.l10n.unreachable,
        ),
      ),
    );
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      loadFailed = false;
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
      loadFailed = true;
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
      for (final thread in {null, if (id == current) parent}) {
        unawaited(store.loadUsage(id, thread).then((_) => update()));
      }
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
      fail(context.l10n.conversationUnavailable);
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
      builder: (_) => Editor(
        group,
        store.bots,
        old,
        catalog: store.catalog,
        preview: widget.api == null,
      ),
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

  /// Opens Core's sign-out page when the app could not confirm the sign-out.
  Future<void> finishSignOut(CoreSession core) async {
    if (mounted) fail(context.l10n.coreSignOutPending);
    final url = core.logoutUrl;
    if (url == null) return;
    try {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      // The message above says how to finish.
    }
  }

  Future<void> leave(bool logout) async {
    revisionTimer?.cancel();
    switcher.clear();
    setState(() => leaving = true);
    try {
      if (push?.registered != null) {
        await push!.setEnabled(false);
        if (push!.registered != null) {
          if (mounted) fail(context.l10n.unregisterFailed);
          await widget.prefs.remove(push!.key);
        }
      }
      if (widget.api != null) {
        final core = widget.api!.core;
        if (logout) {
          try {
            await widget.api!.call('logout', data: {});
          } catch (e) {
            // Core sign-out below also ends the server's session.
            if (core == null) fail(e);
          }
          if (core != null && !await core.signOut()) await finishSignOut(core);
        }
        core?.close();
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
                tooltip: group ? context.l10n.newGroup : context.l10n.newBot,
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
          subtitle: c.group ? null : scopeBadge(context, c.visibilityScope),
          onTap: () => open(c.id),
          trailing: IconButton(
            tooltip: c.pin
                ? context.l10n.unpin(c.name)
                : context.l10n.pin(c.name),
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
                switch (store
                    .history(c.id)
                    .where((m) => m.id == t.parent)
                    .firstOrNull) {
                  null => context.l10n.thread,
                  final message => context.messageText(
                    message,
                    widget.api == null,
                  ),
                },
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
            title: Text(
              context.l10n.appTitle,
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            subtitle: Text(
              widget.api?.url ?? context.l10n.localPreview,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Divider(),
          if (widget.api != null)
            ListTile(
              leading: const Icon(Icons.workspaces_outline),
              title: Text(context.l10n.personalWorkspace),
              subtitle: Text(context.l10n.sharedSpaces),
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
          if (widget.api case final api?)
            ListTile(
              leading: const Icon(Icons.event_repeat),
              title: Text(context.l10n.schedules),
              onTap: loading || leaving || loadFailed
                  ? null
                  : () {
                      scaffold.currentState?.closeDrawer();
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => SchedulesPage(
                            ScheduleClient(api),
                            store.chats
                                .where((chat) => chat.group || store.owns(chat))
                                .toList(),
                          ),
                        ),
                      );
                    },
            ),
          section(context.l10n.pinned, store.chats.where((c) => c.pin)),
          section(context.l10n.bots, store.bots, group: false),
          section(
            context.l10n.groups,
            store.chats.where((c) => c.group),
            group: true,
          ),
          const Divider(),
          ListTile(
            leading: count(unread.total, const Icon(Icons.done_all)),
            title: Text(context.l10n.markRead),
            onTap: unread.clear,
          ),
          ListTile(
            leading: const Icon(Icons.help_outline),
            title: Text(context.l10n.helpTitle),
            onTap: leaving
                ? null
                : () {
                    scaffold.currentState?.closeDrawer();
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => HelpScreen(widget.api),
                      ),
                    );
                  },
          ),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: Text(context.l10n.settings),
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
        title: Text(context.l10n.server),
        subtitle: Text(widget.api?.url ?? context.l10n.localPreview),
        onTap: leaving ? null : () => leave(false),
        trailing: const Icon(Icons.swap_horiz),
      ),
      OutlinedButton(
        onPressed: leaving || push?.busy == true ? null : () => leave(false),
        child: Text(context.l10n.switchServer),
      ),
      if (widget.themes case final themes?)
        ListenableBuilder(
          listenable: themes,
          builder: (context, _) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.l10n.theme),
                  subtitle: DropdownButton<String>(
                    isExpanded: true,
                    value: themes.preference,
                    items: [
                      DropdownMenuItem(
                        value: 'system',
                        child: Text(context.l10n.themeSystem),
                      ),
                      DropdownMenuItem(
                        value: 'light',
                        child: Text(context.l10n.themeLight),
                      ),
                      DropdownMenuItem(
                        value: 'dark',
                        child: Text(context.l10n.themeDark),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) themes.select(value);
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  themes.synced
                      ? context.l10n.themeHint
                      : context.l10n.themeLocalOnly,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      SwitchListTile(
        title: Text(context.l10n.pushNotifications),
        subtitle: Text(
          push == null
              ? context.l10n.previewUnavailable
              : context.l10n.label(push!.status),
        ),
        value: push?.registered != null,
        onChanged: push == null || push!.busy
            ? null
            : (v) => push!.setEnabled(v),
      ),
      if (push != null)
        TextButton(
          onPressed: push!.busy ? null : () => push!.setEnabled(true),
          child: Text(context.l10n.register),
        ),
      ListTile(
        title: Text(context.l10n.markRead),
        trailing: Badge.count(count: unread.total),
        onTap: unread.clear,
      ),
      ListTile(
        title: Text(context.l10n.learnedContext),
        onTap: () => openPanel(SystemContextPanel(contextClient)),
      ),
      ListTile(
        title: Text(context.l10n.planningWorksheets),
        onTap: () => openPanel(WorksheetsPanel(worksheets)),
      ),
      for (final bot in store.bots)
        SwitchListTile(
          title: Text(bot.name),
          subtitle: Text(context.l10n.systemVisibility),
          value: bot.visibilityScope == 'system_wide',
          onChanged: store.owns(bot) && !changingScope.contains(bot.id)
              ? (enabled) => changeScope(bot, enabled)
              : null,
        ),
      ListTile(
        leading: const Icon(Icons.directions_car_outlined),
        title: Text(context.l10n.carTitle),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => CarVoiceModeScreen(voice)),
        ),
      ),
      ?widget.serverSettings,
      if (widget.api != null)
        OutlinedButton(
          onPressed: leaving || push?.busy == true ? null : () => leave(true),
          child: Text(
            widget.api!.core == null
                ? context.l10n.signOut
                : context.l10n.coreSignOut,
          ),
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
          borderRadius: BorderRadius.circular(radiusCard),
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
                  m.sender == 'You' ? context.l10n.you : m.sender,
                  style: TextStyle(
                    color: colors.text,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (m.text.isNotEmpty && m.text != question?.question)
                  Text(
                    context.messageText(m, widget.api == null),
                    style: TextStyle(color: colors.text),
                  ),
                if (m.attachments.isNotEmpty)
                  AttachmentChips(m.attachments, widget.api),
                if (question != null && response != null) ...[
                  Text(context.l10n.sample(question.question)),
                  Text(
                    context.l10n.yourAnswer(response.text),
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
                    child: Text(context.l10n.openWorksheet),
                  ),
                if (!root)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, right: 8),
                    child: count(
                      n,
                      Text(
                        replies == 0
                            ? context.l10n.reply
                            : replies == 1
                            ? context.l10n.oneReply
                            : context.l10n.replies(replies),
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
            title: Text(context.l10n.thread),
            leading: IconButton(
              tooltip: context.l10n.back,
              onPressed: back,
              icon: const Icon(Icons.arrow_back),
            ),
            trailing: IconButton(
              tooltip: context.l10n.closeThread,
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
                Text(context.l10n.originalUnavailable)
              else if (items.isEmpty)
                Text(
                  chat.group
                      ? store.bots
                            .where((b) => chat.members!.contains(b.id))
                            .map((b) => '@${b.name}')
                            .join(' · ')
                      : widget.api == null
                      ? context.l10n.sample(chat.role)
                      : chat.role,
                ),
            ],
          ),
        ),
        if (store.thinking.contains(chat.id) || sending.contains(chat.id))
          const LinearProgressIndicator(),
        if (store.usage[(chat.id, thread)] case final usage?)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ContextIndicator(usage),
          ),
        Composer(
          widget.api,
          chat,
          store.catalog,
          (text, model, voice, {attachmentIds = const []}) => send(
            chat,
            thread,
            text,
            model,
            voice,
            attachmentIds: attachmentIds,
          ),
          threadId: chat.id,
          key: ValueKey((chat.id, thread)),
        ),
      ],
    );
  }

  Future<bool> send(
    Chat chat,
    String? thread,
    String text,
    Model? model,
    Model? voice, {
    List<String> attachmentIds = const [],
  }) async {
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
        attachmentIds: attachmentIds,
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
    if (switcher.suspended) {
      return Scaffold(
        appBar: SwitcherBar(switcher),
        body: SafeArea(
          child: Center(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                Text(context.l10n.billingBody),
                TextButton(
                  onPressed: () => switcher.refresh(),
                  child: Text(context.l10n.switcher_retry),
                ),
                TextButton(
                  onPressed: leaving ? null : () => leave(true),
                  child: Text(context.l10n.signOut),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final chat = active;
    final split = wide && parent != null && !settings && chat != null;
    return PopScope(
      canPop: parent == null && !settings,
      onPopInvokedWithResult: (done, _) {
        if (!done) back();
      },
      child: Scaffold(
        key: scaffold,
        appBar: SwitcherBar(switcher),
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
                            tooltip: context.l10n.menu,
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
                                  ? context.l10n.settings
                                  : chat?.name ?? context.l10n.appTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ),
                        if (!settings) ...[
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: context.l10n.liveBrowser,
                            icon: const Icon(Icons.language),
                            onPressed: () => openPanel(
                              LiveBrowserPanel(RemoteControlClient(widget.api)),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: context.l10n.workerInfo,
                            icon: const Icon(Icons.dns_outlined),
                            onPressed: () => openPanel(
                              WorkerInfoPanel(WorkerInfoClient(widget.api)),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            tooltip: context.l10n.vcs,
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
                            tooltip: context.l10n.refresh,
                            onPressed: () => refresh(chat.id),
                            icon: const Icon(Icons.refresh),
                          ),
                          IconButton(
                            tooltip: context.l10n.edit,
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
                          : loadFailed
                          ? Center(
                              child: TextButton(
                                onPressed: load,
                                child: Text(context.l10n.workspaceError),
                              ),
                            )
                          : chat == null
                          ? Center(
                              child: TextButton(
                                onPressed: () => edit(false),
                                child: Text(context.l10n.newBot),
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

class CarVoiceModeScreen extends StatelessWidget {
  const CarVoiceModeScreen(this.voice, {super.key});

  final CarVoiceController voice;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: voice,
    builder: (context, child) {
      final strings = voice.strings;
      final status = switch (voice.state) {
        CarVoiceState.idle => strings.carReady,
        CarVoiceState.listening => strings.carListening,
        CarVoiceState.thinking => strings.carThinking,
        CarVoiceState.speaking => strings.carSpeaking,
        CarVoiceState.error => strings.carError,
      };
      return Scaffold(
        appBar: AppBar(title: Text(voice.title)),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ListTile(
              leading: const Icon(Icons.settings_voice_outlined),
              title: Text(status),
              subtitle: Text(
                voice.platform.isEmpty
                    ? strings.carBridgeUnavailable
                    : voice.platform,
              ),
            ),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'en', label: Text(strings.carEnglish)),
                ButtonSegment(value: 'es', label: Text(strings.carSpanish)),
              ],
              selected: {voice.locale},
              onSelectionChanged: voice.busy
                  ? null
                  : (values) => voice.language(values.single),
            ),
            SwitchListTile(
              title: Text(strings.carReadAloud),
              value: voice.autoRead,
              onChanged: voice.readout,
            ),
            FilledButton.icon(
              icon: const Icon(Icons.mic),
              onPressed: voice.busy ? null : () => voice.run('listen'),
              label: Text(strings.carSpeak),
            ),
            if (voice.reply.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(voice.reply),
                ),
              ),
            for (final item in voice.labels.entries)
              ListTile(
                title: Text(item.value),
                trailing: const Icon(Icons.play_arrow_outlined),
                onTap: voice.busy ? null : () => voice.run(item.key),
              ),
          ],
        ),
      );
    },
  );
}
