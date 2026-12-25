import 'dart:async';
import 'dart:math' show min;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_switcher.dart';
import 'attachment_widgets.dart';
import 'car_voice.dart';
import 'chat_status.dart';
import 'composer.dart';
import 'conversations.dart';
import 'core/i18n/date_time_format.dart';
import 'core/i18n/locale_controller.dart';
import 'core_sso.dart';
import 'domain.dart';
import 'editor.dart';
import 'features.dart';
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
    this.locales,
    this.features = const Features(),
  });
  final SharedPreferences prefs;
  final Api? api;
  final Connect connect;
  final ThemeController? themes;
  final LocaleController? locales;
  final Features features;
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

  /// A new chat. The server creates it with the first message, so it never
  /// starts with old messages or links.
  Chat? draft;

  /// The draft each new chat came from, so its composer keeps unsent text.
  final drafts = <String, String>{};
  bool sidebarOpen = true;
  bool loadFailed = false;
  bool settings = false, loading = true, leaving = false;
  final scaffold = GlobalKey<ScaffoldState>();
  final sending = <String>{};

  /// Why the last message in a chat was not sent. Shown above its composer.
  final problems = <String, String>{};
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
  Chat? get active => draft ?? store.find(current);
  Features get features => widget.features;

  /// Room for a chat and its thread side by side.
  bool get wide => MediaQuery.sizeOf(context).width >= 760;

  /// Room to keep the navigation open beside the chat.
  bool get docked => MediaQuery.sizeOf(context).width >= 1024;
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
      SnackBar(content: Text(e is String ? e : context.requestError(e))),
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
      current = store.active.firstOrNull?.id ?? store.chats.firstOrNull?.id;
      if (current != null) await refresh(current!);
      if (!mounted || widget.api == null) return;
      // The chat is ready. Notifications can finish setting up behind it.
      setState(() => loading = false);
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
      if (features.contextMeter) {
        for (final thread in {null, if (id == current) parent}) {
          unawaited(store.loadUsage(id, thread).then((_) => update()));
        }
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
      draft = null;
      settings = false;
    });
    refresh(id);
  }

  /// Starts a chat with [bot], or with the bot of the open chat.
  void newChat({Chat? bot, bool keepDraft = false}) {
    if (loading || loadFailed) return;
    scaffold.currentState?.closeDrawer();
    final open = active;
    bot ??=
        (open == null ? null : store.partner(open)) ??
        store.bots.where((b) => !b.archived).firstOrNull ??
        store.bots.firstOrNull;
    if (bot == null) {
      unawaited(edit(false));
      return;
    }
    timer?.cancel();
    setState(() {
      draft = Chat(
        keepDraft ? (draft?.id ?? store.id()) : store.id(),
        context.l10n.newChat,
        '',
        members: [bot!.id],
      );
      current = parent = null;
      settings = false;
    });
  }

  /// Creates a new chat named after the first line of [text].
  Future<Chat> create(Chat chat, String text) async {
    final line = text.trim().split('\n').first.trim();
    final title = line.runes.length > 40
        ? '${String.fromCharCodes(line.runes.take(39)).trim()}…'
        : line;
    final saved = await store.edit(
      Chat(
        chat.id,
        title.isEmpty ? chat.name : title,
        '',
        members: chat.members,
      ),
      true,
    );
    drafts[saved.id] = chat.id;
    if (draft?.id == chat.id) {
      current = saved.id;
      draft = null;
    }
    return saved;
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
      final saved = await store.edit(result, old == null);
      if (mounted) open(saved.id);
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

  /// Closes the drawer and opens a full page.
  void showPage(Widget page) {
    scaffold.currentState?.closeDrawer();
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Widget row(
    Widget title, {
    Widget? leading,
    Widget? trailing,
    VoidCallback? onTap,
    VoidCallback? onLongPress,
    bool selected = false,
    double indent = 0,
  }) => ListTile(
    minTileHeight: touchTarget,
    minVerticalPadding: 4,
    horizontalTitleGap: 10,
    contentPadding: EdgeInsets.only(left: 10 + indent, right: 4),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusInput),
    ),
    selected: selected,
    selectedColor: BlastoPalette.of(context).ink,
    selectedTileColor: BlastoPalette.of(context).alt,
    titleTextStyle: Theme.of(context).textTheme.bodyLarge
        ?.copyWith(color: BlastoPalette.of(context).ink, fontSize: 15),
    leading: leading,
    title: title,
    trailing: trailing,
    onTap: onTap,
    onLongPress: onLongPress,
  );

  Widget line(String text) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);

  Widget heading(String text, [Widget? action]) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 12, 4, 0),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: BlastoPalette.of(context).muted,
              fontSize: 13,
            ),
          ),
        ),
        action ?? const SizedBox(height: touchTarget),
      ],
    ),
  );

  void togglePin(Chat chat) => setState(() {
    chat.pin = !chat.pin;
    store.save();
  });

  List<PopupMenuEntry<VoidCallback>> chatActions(Chat chat) => [
    PopupMenuItem(
      value: () => refresh(chat.id),
      child: Text(context.l10n.refresh),
    ),
    PopupMenuItem(
      value: () => togglePin(chat),
      child: Text(chat.pin ? context.l10n.unpinLabel : context.l10n.pinLabel),
    ),
    PopupMenuItem(
      value: () => edit(chat.group, chat),
      child: Text(context.l10n.edit),
    ),
    if (store.conversationArchive && !identical(chat, draft)) ...[
      PopupMenuItem(
        value: () => chat.archived ? restoreChat(chat) : archiveChat(chat),
        child: Text(
          chat.archived ? context.l10n.restore : context.l10n.archiveLabel,
        ),
      ),
      PopupMenuItem(
        value: () => deleteChat(chat),
        child: Text(context.l10n.deleteLabel),
      ),
    ],
  ];

  Chat? nextActive([String? skip]) =>
      store.chats.where((c) => !c.archived && c.id != skip).firstOrNull;

  void leaveConversation(String id) {
    if (current != id) return;
    final next = nextActive(id);
    if (next != null) {
      open(next.id);
      return;
    }
    newChat();
  }

  Future<void> archiveChat(Chat chat) async {
    try {
      await store.setArchived(chat, true);
      if (!mounted) return;
      leaveConversation(chat.id);
      update();
    } catch (e) {
      fail(e);
    }
  }

  Future<void> restoreChat(Chat chat) async {
    try {
      await store.setArchived(chat, false);
      if (!mounted) return;
      update();
    } catch (e) {
      fail(e);
    }
  }

  Future<bool> confirmDelete(Chat chat) async {
    final strings = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.deleteConversation(chat.name)),
        content: Text(strings.deleteConversationBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.deleteLabel),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> deleteChat(Chat chat) async {
    if (!await confirmDelete(chat) || !mounted) return;
    try {
      await store.deleteConversation(chat);
      if (!mounted) return;
      unread.forget(chat.id);
      leaveConversation(chat.id);
      update();
    } catch (e) {
      if (e is ApiException && e.statusCode == 400) {
        fail(context.l10n.conversationBusy);
      } else {
        fail(e);
      }
    }
  }

  /// Long press opens the same menu on every row.
  Future<void> showChatActions(BuildContext context, Chat chat) async {
    final row = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final action = await showMenu<VoidCallback>(
      context: context,
      position: RelativeRect.fromRect(
        row.localToGlobal(Offset(row.size.width, 0), ancestor: overlay) &
            Size.zero,
        Offset.zero & overlay.size,
      ),
      items: chatActions(chat),
    );
    action?.call();
  }

  Widget chatRow(Chat chat, {bool threads = true, String section = 'chat'}) {
    final selected = current == chat.id && !settings;
    final unreadCount = unread.conversation(chat.id);
    final archivedAt = chat.archived
        ? formatTimestamp(chat.archivedAt, context.l10n.localeName)
        : null;
    final tile = Column(
      children: [
        Builder(
          builder: (context) => row(
            features.sidebarDetails && !chat.group
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      line(chat.name),
                      scopeBadge(context, chat.visibilityScope),
                    ],
                  )
                : archivedAt == null
                ? line(chat.name)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      line(chat.name),
                      Text(
                        archivedAt,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: BlastoPalette.of(context).muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
            selected: selected,
            leading: chat.group && !features.sidebarDetails
                ? null
                : count(
                    unreadCount,
                    SizedBox.square(
                      dimension: 26,
                      child: FittedBox(child: Avatar(chat)),
                    ),
                  ),
            onTap: () => open(chat.id),
            onLongPress: () => showChatActions(context, chat),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (features.sidebarDetails)
                  IconButton(
                    tooltip: chat.pin
                        ? context.l10n.unpin(chat.name)
                        : context.l10n.pin(chat.name),
                    icon: Icon(
                      chat.pin ? Icons.push_pin : Icons.push_pin_outlined,
                      size: 18,
                    ),
                    onPressed: () => togglePin(chat),
                  )
                else if (chat.group && unreadCount > 0)
                  Badge.count(count: unreadCount),
                if (selected)
                  PopupMenuButton<VoidCallback>(
                    tooltip: context.l10n.moreOptions,
                    icon: const Icon(Icons.more_horiz, size: 20),
                    onSelected: (action) => action(),
                    itemBuilder: (_) => chatActions(chat),
                  ),
              ],
            ),
          ),
        ),
        if (threads)
          for (final t in unread.threads(chat.id))
            row(
              line(switch (store
                  .history(chat.id)
                  .where((m) => m.id == t.parent)
                  .firstOrNull) {
                null => context.l10n.thread,
                final message => context.messageText(
                  message,
                  widget.api == null,
                ),
              }),
              indent: 24,
              leading: const Icon(Icons.subdirectory_arrow_right, size: 18),
              trailing: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Badge.count(count: unread.count(t)),
              ),
              onTap: () => open(chat.id, t.parent),
            ),
      ],
    );
    if (!store.conversationArchive) return tile;
    final palette = BlastoPalette.of(context);
    return Dismissible(
      key: ValueKey('$section:${chat.id}'),
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          await (chat.archived ? restoreChat(chat) : archiveChat(chat));
        } else {
          await deleteChat(chat);
        }
        return false;
      },
      background: ColoredBox(
        color: palette.alt,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              chat.archived ? context.l10n.restore : context.l10n.archiveLabel,
            ),
          ),
        ),
      ),
      secondaryBackground: ColoredBox(
        color: palette.alt,
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(context.l10n.deleteLabel),
          ),
        ),
      ),
      child: tile,
    );
  }

  Widget sidebar() {
    final l10n = context.l10n;
    final ready = !loading && !loadFailed && !leaving;
    List<Chat> pinnedFirst(Iterable<Chat> chats) => [
      ...chats.where((c) => c.pin),
      ...chats.where((c) => !c.pin),
    ];
    final list = [
      row(
        line(l10n.newChat),
        leading: const Icon(Icons.edit_square, size: 20),
        onTap: ready ? newChat : null,
      ),
      if (widget.api case final api?) ...[
        row(
          line(l10n.sharedSpaces),
          leading: const Icon(Icons.workspaces_outline, size: 20),
          onTap: () => showPage(SharedSpacesPage(SpacesClient(api))),
        ),
        row(
          line(l10n.schedules),
          leading: const Icon(Icons.event_repeat, size: 20),
          onTap: ready
              ? () => showPage(
                  SchedulesPage(
                    ScheduleClient(api),
                    store.chats
                        .where((chat) => chat.group || store.owns(chat))
                        .toList(),
                  ),
                )
              : null,
        ),
      ],
      if (unread.total > 0)
        row(
          line(l10n.markRead),
          leading: count(unread.total, const Icon(Icons.done_all, size: 20)),
          onTap: unread.clear,
        ),
      if (features.sidebarDetails) ...[
        heading(l10n.pinned),
        for (final chat in store.chats.where((c) => c.pin && !c.archived))
          chatRow(chat, threads: false, section: 'pin'),
      ],
      heading(
        l10n.bots,
        PopupMenuButton<bool>(
          tooltip: l10n.create,
          enabled: ready,
          icon: const Icon(Icons.add, size: 20),
          onSelected: edit,
          itemBuilder: (_) => [
            PopupMenuItem(value: false, child: Text(l10n.newBot)),
            PopupMenuItem(value: true, child: Text(l10n.newGroup)),
          ],
        ),
      ),
      for (final chat in pinnedFirst(store.bots.where((c) => !c.archived)))
        chatRow(chat, section: 'bot'),
      if (store.chats.any((c) => c.group && !c.archived)) heading(l10n.recents),
      for (final chat in pinnedFirst(
        store.chats.reversed.where((c) => c.group && !c.archived),
      ))
        chatRow(chat, section: 'room'),
      if (store.conversationArchive) ...[
        heading(l10n.archived),
        if (store.archived.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
            child: Text(
              l10n.noArchived,
              style: TextStyle(
                color: BlastoPalette.of(context).muted,
                fontSize: 13,
              ),
            ),
          )
        else
          for (final chat in store.archived)
            chatRow(chat, threads: false, section: 'archived'),
      ],
    ];
    final footer = [const Divider(height: 9), quickSettings(), account()];
    const padding = EdgeInsets.symmetric(horizontal: 8);
    return Material(
      color: BlastoPalette.of(context).sunken,
      child: SafeArea(
        right: false,
        child: LayoutBuilder(
          builder: (context, size) {
            final short = size.maxHeight < 520;
            return Column(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  child: Row(
                    children: [
                      const SizedBox(width: 8),
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: SwitcherMark(switcher),
                        ),
                      ),
                      if (docked)
                        IconButton(
                          tooltip: l10n.hideSidebar,
                          onPressed: () => setState(() => sidebarOpen = false),
                          icon: const Icon(Icons.menu_open),
                        ),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    key: const Key('sidebar'),
                    padding: padding,
                    children: [...list, if (short) ...footer],
                  ),
                ),
                if (!short)
                  Padding(
                    padding: padding.copyWith(bottom: 4),
                    child: Column(children: footer),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Settings, with one-tap theme and language menus.
  Widget quickSettings() {
    final l10n = context.l10n;
    return row(
      line(l10n.settings),
      leading: const Icon(Icons.settings_outlined, size: 20),
      selected: settings,
      onTap: () {
        scaffold.currentState?.closeDrawer();
        setState(() {
          settings = true;
          parent = null;
        });
      },
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.themes case final themes?)
            PopupMenuButton<String>(
              tooltip: l10n.theme,
              icon: const Icon(Icons.contrast, size: 20),
              initialValue: themes.preference,
              onSelected: themes.select,
              itemBuilder: (_) => [
                PopupMenuItem(value: 'system', child: Text(l10n.themeSystem)),
                PopupMenuItem(value: 'light', child: Text(l10n.themeLight)),
                PopupMenuItem(value: 'dark', child: Text(l10n.themeDark)),
              ],
            ),
          if (widget.locales case final locales?)
            PopupMenuButton<String>(
              tooltip: l10n.language,
              icon: const Icon(Icons.language, size: 20),
              initialValue: locales.value?.languageCode ?? '',
              onSelected: locales.select,
              itemBuilder: (_) => [
                PopupMenuItem(value: '', child: Text(l10n.systemDefault)),
                PopupMenuItem(value: 'en', child: Text(l10n.english)),
                PopupMenuItem(value: 'es', child: Text(l10n.spanish)),
              ],
            ),
        ],
      ),
    );
  }

  bool get canLeave => !leaving && push?.busy != true;

  String get signOutLabel => widget.api?.core == null
      ? context.l10n.signOut
      : context.l10n.coreSignOut;

  Widget account() {
    final l10n = context.l10n;
    final palette = BlastoPalette.of(context);
    final url = widget.api?.url;
    final name = url == null ? l10n.localPreview : Uri.parse(url).host;
    return PopupMenuButton<bool>(
      tooltip: l10n.account,
      borderRadius: BorderRadius.circular(radiusInput),
      enabled: canLeave,
      onSelected: leave,
      itemBuilder: (_) => [
        PopupMenuItem(value: false, child: Text(l10n.switchServer)),
        if (widget.api != null)
          PopupMenuItem(value: true, child: Text(signOutLabel)),
      ],
      child: row(
        line(name),
        leading: CircleAvatar(
          radius: 13,
          backgroundColor: palette.ink,
          foregroundColor: palette.canvas,
          child: Text(
            name.characters.first.toUpperCase(),
            textScaler: TextScaler.noScaling,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
        trailing: const Padding(
          padding: EdgeInsets.only(right: 12),
          child: Icon(Icons.unfold_more, size: 18),
        ),
      ),
    );
  }

  Widget preferences() => LayoutBuilder(
    builder: (context, size) => ListView(
      padding: EdgeInsets.symmetric(
        horizontal: readableInset(size.maxWidth, 8),
        vertical: 8,
      ),
      children: [
        if (widget.themes case final themes?)
          ListenableBuilder(
            listenable: themes,
            builder: (context, _) => ListTile(
              title: Text(context.l10n.theme),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButton<String>(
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
                  Text(
                    themes.synced
                        ? context.l10n.themeHint
                        : context.l10n.themeLocalOnly,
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
        ListTile(
          title: Text(context.l10n.carTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showPage(CarVoiceModeScreen(voice)),
        ),
        ListTile(
          title: Text(context.l10n.helpTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: leaving ? null : () => showPage(HelpScreen(widget.api)),
        ),
        ?widget.serverSettings,
        if (features.systemContext)
          ListTile(
            title: Text(context.l10n.learnedContext),
            onTap: () => openPanel(SystemContextPanel(contextClient)),
          ),
        if (features.worksheets)
          ListTile(
            title: Text(context.l10n.planningWorksheets),
            onTap: () => openPanel(WorksheetsPanel(worksheets)),
          ),
        if (store.bots.isNotEmpty)
          ExpansionTile(
            title: Text(context.l10n.systemVisibility),
            maintainState: true,
            children: [
              for (final bot in store.bots)
                SwitchListTile(
                  title: Text(bot.name),
                  value: bot.visibilityScope == 'system_wide',
                  onChanged: store.owns(bot) && !changingScope.contains(bot.id)
                      ? (enabled) => changeScope(bot, enabled)
                      : null,
                ),
            ],
          ),
        ListTile(
          title: Text(context.l10n.switchServer),
          subtitle: Text(widget.api?.url ?? context.l10n.localPreview),
          onTap: canLeave ? () => leave(false) : null,
        ),
        if (widget.api != null)
          ListTile(
            title: Text(signOutLabel),
            textColor: Theme.of(context).colorScheme.error,
            onTap: canLeave ? () => leave(true) : null,
          ),
      ],
    ),
  );

  Widget message(Chat chat, Message m, {bool root = false}) {
    final mine = m.sender == 'You';
    final bot = mine
        ? null
        : store.bots.where((b) => b.name == m.sender).firstOrNull;
    final palette = BlastoPalette.of(context);
    final thread = store.history(chat.id).where((v) => v.parent == m.id);
    final replies = thread.length;
    final question = mine ? null : m.question;
    final response = question == null
        ? null
        : thread.where((v) => v.sender == 'You').firstOrNull;
    final n = unread.count((chat: chat.id, parent: m.id));
    final tint = features.botBubbles && !mine
        ? bubble(bot?.color ?? palette.muted, palette.dark)
        : null;
    // Only name the bot when more than one can answer.
    final named = !mine && (tint != null || store.partner(chat) == null);
    final style = mine
        ? TextStyle(color: palette.ink, fontSize: 16, height: 1.5)
        : replyStyle(context);
    final content = InkWell(
      borderRadius: BorderRadius.circular(radiusBubble),
      onTap: root ? null : () => open(chat.id, m.id),
      child: Padding(
        padding: mine || tint != null
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 10)
            : const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            if (named)
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  if (bot != null)
                    SizedBox.square(
                      dimension: 22,
                      child: FittedBox(child: Avatar(bot)),
                    ),
                  Flexible(
                    child: Text(
                      m.sender,
                      style: TextStyle(
                        color: palette.muted,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            if (m.text.isNotEmpty && m.text != question?.question)
              Text(context.messageText(m, widget.api == null), style: style),
            if (m.attachments.isNotEmpty)
              AttachmentChips(m.attachments, widget.api),
            if (question != null && response != null) ...[
              Text(context.l10n.sample(question.question), style: style),
              Text(
                context.l10n.yourAnswer(response.text),
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ] else if (question != null)
              QuestionCard(
                question,
                (text) => send(chat, m.id, text, null, null),
                key: ValueKey(m.id),
              ),
            if (m.worksheetId != null)
              OutlinedButton(
                onPressed: () =>
                    openPanel(WorksheetsPanel(worksheets, id: m.worksheetId)),
                child: Text(context.l10n.openWorksheet),
              ),
            if (!root && (replies > 0 || n > 0 || features.replyLinks))
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: count(
                  n,
                  Text(switch (replies) {
                    0 => context.l10n.reply,
                    1 => context.l10n.oneReply,
                    _ => context.l10n.replies(replies),
                  }, style: TextStyle(color: palette.muted, fontSize: 13)),
                ),
              ),
          ],
        ),
      ),
    );
    return Padding(
      key: ValueKey(m.id),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Align(
        alignment: mine
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: FractionallySizedBox(
          widthFactor: mine ? .85 : 1,
          child: Align(
            alignment: mine
                ? AlignmentDirectional.centerEnd
                : AlignmentDirectional.centerStart,
            child: Semantics(
              container: true,
              label: mine
                  ? context.l10n.you
                  : named
                  ? null
                  : m.sender,
              child: Material(
                color: mine ? palette.alt : tint?.bg ?? Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(radiusBubble),
                  side: tint == null
                      ? BorderSide.none
                      : BorderSide(color: tint.border),
                ),
                child: content,
              ),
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

  /// A short greeting for a chat without messages.
  Widget greeting(Chat chat) {
    final bot = store.partner(chat);
    final choose = identical(chat, draft) && store.bots.length > 1;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          spacing: 12,
          children: [
            Text(
              context.l10n.greeting,
              textAlign: TextAlign.center,
              style: replyStyle(context).copyWith(fontSize: 26, height: 1.25),
            ),
            if (choose && bot != null)
              PopupMenuButton<Chat>(
                tooltip: context.l10n.chooseBot,
                borderRadius: BorderRadius.circular(radiusPill),
                onSelected: (b) => newChat(bot: b, keepDraft: true),
                itemBuilder: (_) => [
                  for (final b in store.bots)
                    PopupMenuItem(value: b, child: Text(b.name)),
                ],
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: touchTarget),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        SizedBox.square(
                          dimension: 22,
                          child: FittedBox(child: Avatar(bot)),
                        ),
                        Flexible(child: line(bot.name)),
                        const Icon(Icons.expand_more, size: 18),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget pane(Chat chat, String? thread) {
    final all = store.history(chat.id);
    final root = all.where((m) => m.id == thread).firstOrNull;
    final items = all
        .where((m) => m.parent == thread)
        .toList()
        .reversed
        .toList();
    final status = store.thinking.contains(chat.id)
        ? context.l10n.statusThinking
        : sending.contains(chat.id)
        ? context.l10n.statusWorking
        : null;
    final problem = problems[chat.id];
    return Column(
      children: [
        if (thread == null && features.vibeBar && !identical(chat, draft))
          VibeContextBar(
            vibe,
            widget.prefs,
            chat.id,
            items,
            bot: chat.group ? null : chat,
            key: ValueKey(chat.id),
          ),
        if (thread != null)
          Row(
            children: [
              IconButton(
                tooltip: context.l10n.back,
                onPressed: back,
                icon: const Icon(Icons.arrow_back),
              ),
              Expanded(child: line(context.l10n.thread)),
              IconButton(
                tooltip: context.l10n.closeThread,
                onPressed: () => open(chat.id),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, size) {
              final inset = readableInset(size.maxWidth);
              return Column(
                children: [
                  Expanded(
                    child:
                        thread == null &&
                            items.isEmpty &&
                            status == null &&
                            problem == null
                        ? greeting(chat)
                        : ListView(
                            key: ValueKey((chat.id, thread)),
                            reverse: true,
                            padding: EdgeInsets.symmetric(
                              horizontal: inset,
                              vertical: 12,
                            ),
                            children: [
                              if (problem != null)
                                Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    problem,
                                    style: TextStyle(
                                      color: BlastoPalette.of(context)
                                          .dangerText,
                                    ),
                                  ),
                                ),
                              if (status != null)
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: ChatStatus(status),
                                  ),
                                ),
                              for (final m in items) message(chat, m),
                              if (root != null)
                                message(chat, root, root: true)
                              else if (thread != null)
                                Text(context.l10n.originalUnavailable),
                            ],
                          ),
                  ),
                  // Scrolls when a keyboard or large text leaves little room.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: size.maxHeight * .8,
                      maxWidth: readableWidth + 48,
                    ),
                    child: SingleChildScrollView(
                      reverse: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (store.usage[(chat.id, thread)] case final usage?
                              when features.contextMeter)
                            ContextIndicator(usage),
                          Composer(
                            widget.api,
                            chat,
                            store.catalog,
                            (text, model, voice, {attachmentIds = const []}) =>
                                send(
                                  chat,
                                  thread,
                                  text,
                                  model,
                                  voice,
                                  attachmentIds: attachmentIds,
                                ),
                            bot: store.partner(chat),
                            features: features,
                            // The server only accepts files for chats it has.
                            threadId: identical(chat, draft) ? null : chat.id,
                            key: ValueKey((drafts[chat.id] ?? chat.id, thread)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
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
    final started = chat.id;
    if (!sending.add(started)) return false;
    problems.remove(started);
    update();
    try {
      if (store.find(chat.id) == null) {
        chat = await create(chat, text);
        sending.add(chat.id);
        update();
      }
      await store.send(
        chat,
        text,
        thread,
        model,
        voice,
        // A hidden bar cannot show or undo the link, so do not send one.
        vibeProjectId: features.vibeBar
            ? widget.prefs.getString(vibe.linkKey(chat.id))
            : null,
        attachmentIds: attachmentIds,
      );
      if (mounted) await refresh(chat.id);
      return true;
    } catch (e) {
      if (mounted) problems[chat.id] = context.requestError(e);
      return false;
    } finally {
      sending.removeAll({started, chat.id});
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
    final showSidebar = docked && sidebarOpen;
    return PopScope(
      canPop: parent == null && !settings,
      onPopInvokedWithResult: (done, _) {
        if (!done) back();
      },
      child: Scaffold(
        key: scaffold,
        drawer: docked
            ? null
            : Drawer(
                width: min(304, MediaQuery.sizeOf(context).width * .84),
                child: sidebar(),
              ),
        body: Row(
          children: [
            if (showSidebar) SizedBox(width: 264, child: sidebar()),
            Expanded(
              key: const ValueKey('main'),
              child: SafeArea(
                left: !showSidebar,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          topBar(chat, menu: !showSidebar),
                          Expanded(
                            child: settings
                                ? preferences()
                                : loading
                                ? Center(
                                    child: ChatStatus(
                                      context.l10n.statusConnecting,
                                    ),
                                  )
                                : loadFailed
                                ? Center(
                                    child: TextButton(
                                      onPressed: load,
                                      child: Text(context.l10n.workspaceError),
                                    ),
                                  )
                                : chat == null
                                ? Center(
                                    child: FilledButton(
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
            ),
          ],
        ),
        bottomSheet: !wide && parent != null && chat != null
            ? FractionallySizedBox(
                heightFactor: .9,
                child: SafeArea(top: false, child: pane(chat, parent)),
              )
            : null,
      ),
    );
  }

  Widget topBar(Chat? chat, {required bool menu}) {
    final l10n = context.l10n;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Row(
        children: [
          const SizedBox(width: 4),
          if (settings)
            IconButton(
              tooltip: l10n.back,
              onPressed: back,
              icon: const Icon(Icons.arrow_back),
            )
          else if (menu)
            IconButton(
              tooltip: l10n.menu,
              icon: count(unread.total, const Icon(Icons.menu)),
              onPressed: () => docked
                  ? setState(() => sidebarOpen = true)
                  : scaffold.currentState!.openDrawer(),
            ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                settings ? l10n.settings : chat?.name ?? l10n.appTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          if (!settings) ...[
            if (features.liveBrowser)
              IconButton(
                tooltip: l10n.liveBrowser,
                icon: const Icon(Icons.travel_explore),
                onPressed: () => openPanel(
                  LiveBrowserPanel(RemoteControlClient(widget.api)),
                ),
              ),
            if (features.opsPanel)
              IconButton(
                tooltip: l10n.workerInfo,
                icon: const Icon(Icons.dns_outlined),
                onPressed: () =>
                    openPanel(WorkerInfoPanel(WorkerInfoClient(widget.api))),
              ),
            if (features.vcsPanel)
              IconButton(
                tooltip: l10n.vcs,
                icon: const Icon(Icons.account_tree_outlined),
                onPressed: () => showPage(VcsPanel(vcs)),
              ),
            IconButton(
              tooltip: l10n.newChat,
              icon: const Icon(Icons.edit_square),
              onPressed: loading || loadFailed ? null : newChat,
            ),
          ],
          const SizedBox(width: 4),
        ],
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
