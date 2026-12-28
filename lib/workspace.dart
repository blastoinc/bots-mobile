import 'dart:async';
import 'dart:math' show max, min;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_switcher.dart';
import 'attachment_widgets.dart';
import 'car_voice.dart';
import 'chat_markdown.dart';
import 'chat_status.dart';
import 'composer.dart';
import 'conversations.dart';
import 'core/i18n/date_time_format.dart';
import 'core_settings.dart';
import 'core_sso.dart';
import 'domain.dart';
import 'editor.dart';
import 'help_screen.dart';
import 'localization.dart';
import 'message_list.dart';
import 'notifications.dart';
import 'ops_panel.dart';
import 'qr_login.dart';
import 'qr_scan.dart';
import 'questions.dart';
import 'schedules.dart';
import 'schedules_page.dart';
import 'shared_accounts.dart';
import 'shared_panel.dart';
import 'shared_spaces.dart';
import 'switcher_bar.dart';
import 'theme.dart';

class Workspace extends StatefulWidget {
  const Workspace(
    this.prefs,
    this.api,
    this.connect, {
    super.key,
    this.device,
    this.serverSettings,
    this.themes,
    this.addAccount,
    this.switchAccount,
    this.relocate,
    this.scanQr,
  });
  final SharedPreferences prefs;
  final Api? api;
  final Connect connect;
  final ThemeController? themes;
  final Widget? serverSettings;
  final PushDevice? device;
  final Future<void> Function()? addAccount;
  final Future<bool> Function(String id)? switchAccount;

  /// Looks for the server again when it does not answer.
  final Future<void> Function()? relocate;
  final Future<String?> Function(BuildContext context)? scanQr;
  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  late final voice = CarVoiceController(widget.prefs, widget.api);
  late final store = Conversations(widget.prefs, widget.api);
  late final unread = Unread(widget.prefs, 'unread:${store.scope}');
  PushNotificationService? push;
  Future<void>? pushStart;

  /// A tapped notification for a chat that the workspace has not loaded yet.
  Target? tapped;
  String? current, parent;

  /// The chat the app opened by itself, until the server answers or the person
  /// uses it.
  String? picked;

  /// A new chat. The server creates it with the first message, so it never
  /// starts with old messages or links.
  Chat? draft;

  /// The draft each new chat came from, so its composer keeps unsent text.
  final drafts = <String, String>{};
  bool sidebarOpen = true;
  bool loadFailed = false, opening = false;

  /// How often the workspace did not load since it last did, or since the
  /// person tried again.
  int failures = 0;
  bool settings = false, loading = true, leaving = false;
  final scaffold = GlobalKey<ScaffoldState>();

  /// Messages on their way to the server, by [place].
  final outgoing = <(String, String?), List<Message>>{};
  final sending = <(String, String?)>[];

  /// What a closed composer still had to send, by [place].
  final unsent = <(String, String?), UnsentMessage>{};

  /// How far up each chat and reply thread is scrolled, by [place].
  final scrolls = <(String, String?), ChatScroll>{};

  /// The rows built for messages, and what they show besides the message. The
  /// same row again costs nothing.
  final rows = Expando<(Object, Widget)>(), roots = Expando<(Object, Widget)>();

  /// The chats and reply threads that were read, or could not be.
  final tried = <(String, String?)>{};

  /// [Conversations.changes] when the screen was drawn last.
  int drawn = 0;

  /// Why the last message in a [place] was not sent. Shown above its composer.
  final problems = <(String, String?), String>{};

  /// The newest bot message shown in each chat and reply thread.
  final newest = <(String, String?), String>{};
  List<SharedSpace> spaces = const [];
  bool showArchived = false, searching = false, hidden = false;

  /// Another page is over the chat.
  bool covered = false;
  bool menuOpen = false;
  final search = TextEditingController();

  /// The next reads of the open chat and its open reply thread, by thread.
  final timers = <String?, Timer>{};

  /// The newest read of each chat and reply thread.
  final reads = <(String, String?), Object>{};
  Timer? menuTimer;
  Timer? revisionTimer;
  late final switcher = SwitcherController(widget.api);
  BlastoAccounts accounts = const BlastoAccounts();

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

  /// The workspace did not load and this phone has no saved chats to show.
  bool get failed => loadFailed && store.chats.isEmpty;

  /// A chat or one of its reply threads. A new chat keeps its place after the
  /// server creates it.
  (String, String?) place(Chat chat, String? thread) =>
      (drafts[chat.id] ?? chat.id, thread);

  /// Room for a chat and its thread side by side.
  bool get wide => MediaQuery.sizeOf(context).width >= 760;

  /// Room to keep the navigation open beside the chat.
  bool get docked => MediaQuery.sizeOf(context).width >= 1024;
  @override
  void initState() {
    super.initState();
    widget.api?.onApproval = decide;
    unread.addListener(update);
    switcher.addListener(update);
    unawaited(switcher.refresh());
    unawaited(loadAccounts());
    monitorSwitcher();
    lifecycle = AppLifecycleListener(
      onInactive: () => revisionTimer?.cancel(),
      onHide: () {
        hidden = true;
        pause();
      },
      onResume: () async {
        final away = hidden;
        hidden = false;
        monitorSwitcher();
        unawaited(switcher.refresh(resumed: true));
        unawaited(loadAccounts());
        unawaited(watchMenu());
        await widget.prefs.reload();
        if (!mounted) return;
        unread.restore();
        update();
        // Reads the open chat and the list, and leaves them on screen.
        if (away && !opening) return load(quiet: true);
        unawaited(loadSpaces());
        if (current != null && !settings) await refresh(current!);
      },
    );
    load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    voice.useAppLanguage(context.l10n.localeName);
    // A wider window keeps the menu on screen.
    if (!loading) unawaited(watchMenu());
  }

  void update() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    pause();
    menuTimer?.cancel();
    lifecycle?.dispose();
    revisionTimer?.cancel();
    widget.api?.onApproval = null;
    switcher.removeListener(update);
    switcher.dispose();
    search.dispose();
    for (final scroll in scrolls.values) {
      scroll.dispose();
    }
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

  /// Reads the workspace. Chats that are here show at once and stay while the
  /// server answers. A [quiet] try reports no error and keeps an earlier one.
  Future<void> load({bool quiet = false}) async {
    if (!quiet) {
      loadFailed = false;
      failures = 0;
    }
    if (opening) {
      update();
      return;
    }
    opening = true;
    store.restore();
    // A new chat is not on the server yet.
    final saved = draft != null
        ? null
        : current ??= picked = nextActive()?.id;
    setState(() => loading = store.chats.isEmpty);
    final reading = saved == null ? null : refresh(saved, quiet: true);
    // A tapped notification opens its chat without waiting for the server.
    if (!loading) unawaited(pushStart ??= startPush());
    try {
      await store.load();
      if (!mounted) return;
      loadFailed = false;
      failures = 0;
      final shown = store.find(current);
      // It may have been archived on another device since it was saved here.
      final stale =
          picked == current && shown?.archived == true && nextActive() != null;
      picked = null;
      if (draft == null && (shown == null || stale)) {
        current = nextActive()?.id ?? store.chats.firstOrNull?.id;
        parent = null;
        // The message box is ready before the messages are.
        setState(() => loading = false);
        if (current != null) await refresh(current!);
      } else if (reading != null && !await reading && current == saved) {
        await refresh(saved!);
      }
      if (!mounted || widget.api == null) return;
      // The chat is ready. Notifications can finish setting up behind it.
      setState(() => loading = false);
      unawaited(loadSpaces());
      unawaited(watchMenu());
      unawaited(pushStart ??= startPush());
      if (tapped case final target?) {
        tapped = null;
        openTapped(target);
      }
    } catch (e) {
      final refusal =
          e is ApiException && const {302, 401, 403}.contains(e.statusCode);
      if (!quiet || refusal) loadFailed = true;
      // The server may have moved. The app tries again every few seconds, but
      // looks for another address only about once a minute.
      if (mounted && failures++ % 10 == 0) unawaited(widget.relocate?.call());
      if (refusal) refused();
    } finally {
      opening = false;
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> startPush() async {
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
  }

  /// The server no longer accepts this account, so its chats leave the screen
  /// and the phone.
  void refused() {
    unawaited(store.forget());
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    pause();
    current = parent = draft = null;
    spaces = const [];
  }

  /// Shared chats for the navigation. Servers without them show none.
  Future<void> loadSpaces() async {
    final api = widget.api;
    if (api == null) return;
    try {
      final next = await SpacesClient(api).spaces();
      if (mounted) setState(() => spaces = next);
    } catch (_) {
      // The shared chats page explains errors.
    }
  }

  /// Reads a chat and its open reply thread. A [quiet] read runs by itself, so
  /// it never reports an error. True once the server answered.
  Future<bool> refresh(String id, {bool quiet = false}) async {
    final errors = await Future.wait([
      read(id, null),
      if (id == current && parent != null) read(id, parent),
    ]);
    final error = errors.nonNulls.firstOrNull;
    if (error != null && !quiet) fail(error);
    return error == null;
  }

  /// Reads a chat or reply thread, plans the next read and returns the error,
  /// if any. With [wait], the server answers when something changes.
  Future<Object?> read(String id, String? thread, {bool wait = false}) async {
    final place = (id, thread), turn = reads[place] = Object();
    final cursor = store.cursor(id, thread), clock = Stopwatch()..start();
    Object? error;
    try {
      await (thread == null
          ? store.refresh(id, wait: wait)
          : store.refreshThread(id, thread, wait: wait));
    } catch (e) {
      error = e;
    }
    // A newer read of the same messages goes on from here.
    if (!mounted || reads[place] != turn) return error;
    final shown = id == current && (thread == null || thread == parent);
    if (error == null && shown && !settings && !covered && !hidden) {
      seen(id, thread);
    }
    final first = tried.add(place);
    // The status of a reply also changes with the time.
    if (first || store.changes != drawn || store.replying(id, thread)) update();
    // The chat was deleted or is no longer shared with this person.
    final gone =
        error is ApiException &&
        (error.statusCode == 403 || error.statusCode == 404);
    if (!shown || gone) return error;
    if (error != null || !live(id, thread)) {
      follow(thread);
      return error;
    }
    // The server holds the next answer back until there is news. If it did not,
    // it has no room for that, and the usual pace applies.
    final pace = wait && cursor == store.cursor(id, thread) ? 1500 : 500;
    follow(
      thread,
      Duration(milliseconds: max(0, pace - clock.elapsedMilliseconds)),
    );
    return error;
  }

  /// Whether a bot is replying and the server can wait for its next words.
  bool live(String id, String? thread) =>
      failures == 0 &&
      store.cursor(id, thread) != null &&
      store.replying(id, thread);

  /// Late replies, scheduled messages and queued messages arrive on their own,
  /// so the open chat and its open reply thread check for them.
  void watch() {
    follow(null);
    if (parent != null) follow(parent);
  }

  /// Plans the next read of the open chat or its reply [thread].
  void follow(String? thread, [Duration? next]) {
    timers.remove(thread)?.cancel();
    final id = current;
    if (!mounted || widget.api == null || id == null) return;
    if (settings || hidden || covered || leaving) return;
    final active = store.replying(id, null) || store.replying(id, parent);
    final pace = failures == 0 && active
        ? const Duration(milliseconds: 1500)
        : const Duration(seconds: 6);
    timers[thread] = Timer(next ?? pace, () {
      if (leaving || busySending(id)) {
        follow(thread);
      } else if (failures == 0 || opening) {
        read(id, thread, wait: live(id, thread));
      } else if (thread == null) {
        load(quiet: true);
      } else {
        // The chat's turn reads everything again.
        follow(thread);
      }
    });
  }

  void pause() {
    for (final timer in timers.values) {
      timer.cancel();
    }
    timers.clear();
  }

  /// Reads older messages when the person gets near the first ones here.
  void loadOlder(String id) => scheduleMicrotask(() async {
    await store.loadOlder(id);
    if (mounted && store.changes != drawn) update();
  });

  /// This chat has a message on its way. Reading it now could miss that one.
  bool busySending(String id) =>
      sending.any((spot) => spot.$1 == (drafts[id] ?? id));

  /// Keeps the status of the chats current while the menu is on screen.
  Future<void> watchMenu() async {
    bool shown() =>
        mounted &&
        !hidden &&
        !covered &&
        !leaving &&
        (docked ? sidebarOpen : menuOpen);
    menuTimer?.cancel();
    if (widget.api == null || !shown()) return;
    await store.loadActivity();
    if (!shown()) return;
    if (store.changes != drawn) update();
    menuTimer?.cancel();
    menuTimer = Timer(
      store.activity.containsValue('working')
          ? const Duration(milliseconds: 1500)
          : const Duration(seconds: 6),
      watchMenu,
    );
  }

  /// Clears the badge here and, once per opening and new reply, on other
  /// devices.
  void seen(String id, String? thread) {
    unread.read((chat: id, parent: thread));
    final last = store
        .thread(id, thread)
        .where((m) => m.sender != 'You' && !m.system)
        .lastOrNull;
    if (last == null || newest[(id, thread)] == last.id) return;
    newest[(id, thread)] = last.id;
    unawaited(store.markRead(id, thread));
  }

  /// Shows an action that waits for a person. True once it is approved.
  Future<bool> decide(Approval approval) async {
    if (!mounted) return false;
    final l10n = context.l10n;
    final approve = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.pendingApprovals),
        content: Text(approval.summary ?? l10n.approvalRequired),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n.deny),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n.approveAndRun),
          ),
        ],
      ),
    );
    if (approve == null) return false;
    final id = Uri.encodeComponent(approval.id);
    final result = await widget.api!.call(
      'trust/approvals/$id/${approve ? 'approve' : 'deny'}',
      data: {'surface': 'mobile'},
    );
    final decided = result['approval'];
    return approve && decided is Json && decided['status'] == 'approved';
  }

  void notification(Target t, bool opened) {
    if (opened) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      if (opening && store.find(t.chat) == null) {
        tapped = t;
      } else {
        openTapped(t);
      }
    } else {
      unread.receive(t);
      // Coming back to the app reads everything.
      if (hidden) return;
      if (store.find(t.chat) == null) {
        unawaited(load(quiet: true));
        return;
      }
      if (current == t.chat && !settings) refresh(t.chat, quiet: true);
      unawaited(store.loadActivity().then((_) => update()));
    }
  }

  /// Shows the message a notification is about, which is the newest one.
  void openTapped(Target t) {
    scrolls[(drafts[t.chat] ?? t.chat, t.parent)]?.toNewest();
    open(t.chat, t.parent);
  }

  void open(String id, [String? thread]) {
    pause();
    scaffold.currentState?.closeDrawer();
    if (store.find(id) == null) {
      fail(context.l10n.conversationUnavailable);
      return;
    }
    setState(() {
      current = id;
      parent = thread;
      draft = picked = null;
      settings = false;
    });
    // Tells the server again, in case it missed the last time.
    newest.remove((id, thread));
    refresh(id);
  }

  /// Starts a chat with [bot], or with the bot of the open chat.
  void newChat({Chat? bot, bool keepDraft = false}) {
    if (loading || failed) return;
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
    pause();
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
      builder: (_) =>
          Editor(group, store.bots, old, preview: widget.api == null),
    );
    if (result == null || !mounted) return;
    final saving = store.edit(result, old == null);
    // A change shows at once. A new chat gets its ID from the server.
    final shown = store.find(result.id) != null;
    if (shown) open(result.id);
    try {
      final saved = await saving;
      if (!mounted || shown) return update();
      tried.add((saved.id, null));
      open(saved.id);
    } catch (e) {
      update();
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
        await store.saved.clear();
        await storage.delete(key: widget.api!.url);
      }
      if (!mounted) return;
      await platformBadge(0);
      if (logout) {
        final active = accounts.active;
        if (active != null) {
          final nextStore = await SharedAccounts.instance.remove(active.id);
          final next = nextStore.active;
          if (next != null && widget.switchAccount != null) {
            if (await widget.switchAccount!(next.id)) return;
          }
        }
      }
      if (mounted) widget.connect(null, false);
    } catch (e) {
      fail(e);
    } finally {
      if (mounted) setState(() => leaving = false);
      watch();
    }
  }

  Widget count(int n, Widget child) =>
      Badge.count(count: n, isLabelVisible: n > 0, child: child);

  /// Closes the drawer and opens a full page. New replies in the chat below
  /// stay unread until it closes.
  Future<void> showPage(Widget page) async {
    scaffold.currentState?.closeDrawer();
    covered = true;
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
    covered = false;
    if (current case final id? when mounted && !settings) {
      unawaited(refresh(id, quiet: true));
    }
    unawaited(watchMenu());
  }

  /// Opens a shared chat page. Names and members can change there.
  Future<void> showShared(Widget page) async {
    await showPage(page);
    await loadSpaces();
  }

  /// Shares a chat's bots with one person in a new shared chat.
  Future<void> shareChat(Chat chat) async {
    final l10n = context.l10n;
    final person = await askText(context, l10n.shareChat, l10n.sharePerson);
    if (person == null || !mounted) return;
    final client = SpacesClient(widget.api!);
    try {
      final space = await client.shareChat(
        chat.name,
        chat.members ?? [chat.id],
        person,
      );
      if (mounted) await showShared(sharedChat(client, space));
    } catch (e) {
      fail(e);
      await loadSpaces();
    }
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
    if (widget.api != null && !identical(chat, draft))
      PopupMenuItem(
        value: () => shareChat(chat),
        child: Text(context.l10n.shareChat),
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
    final archiving = store.setArchived(chat, true);
    final left = current == chat.id;
    leaveConversation(chat.id);
    final next = active?.id;
    update();
    try {
      await archiving;
    } catch (e) {
      // Back to the chat, unless the person went on to another one.
      if (mounted && left && active?.id == next) open(chat.id);
      fail(e);
    }
    update();
  }

  Future<void> restoreChat(Chat chat) async {
    final restoring = store.setArchived(chat, false);
    update();
    try {
      await restoring;
    } catch (e) {
      fail(e);
    }
    update();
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
    final name = Row(
      children: [
        StatusDot(
          selected && store.replying(chat.id, null)
              ? 'working'
              : store.activity[chat.id],
        ),
        Expanded(child: line(chat.name)),
      ],
    );
    final archivedAt = chat.archived
        ? formatTimestamp(chat.archivedAt, context.l10n.localeName)
        : null;
    final tile = Column(
      children: [
        Builder(
          builder: (context) => row(
            archivedAt == null
                ? name
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      name,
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
            leading: chat.group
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
                if (chat.group && unreadCount > 0)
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
              line(switch (store.original(chat.id, t.parent)) {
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

  /// A row until it is tapped, so the message box stays the main field.
  Widget searchRow(bool ready) {
    final l10n = context.l10n;
    if (!searching) {
      return row(
        line(l10n.searchChats),
        leading: const Icon(Icons.search, size: 20),
        onTap: ready ? () => setState(() => searching = true) : null,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: TextField(
        controller: search,
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: l10n.searchChats,
          prefixIcon: const Icon(Icons.search, size: 20),
          suffixIcon: IconButton(
            tooltip: l10n.close,
            icon: const Icon(Icons.close, size: 20),
            onPressed: () => setState(() {
              searching = false;
              search.clear();
            }),
          ),
        ),
        onChanged: (_) => update(),
      ),
    );
  }

  Widget sidebar() {
    final l10n = context.l10n;
    final ready = !loading && !failed && !leaving;
    final query = search.text.trim().toLowerCase();
    bool matches(String text) => text.toLowerCase().contains(query);
    List<Chat> shown(Iterable<Chat> chats) {
      final found = chats.where((c) => matches('${c.name} ${c.role}'));
      return [...found.where((c) => c.pin), ...found.where((c) => !c.pin)];
    }

    final archive = store.conversationArchive && showArchived;
    final bots = shown(store.bots.where((c) => !c.archived));
    final recents = shown(
      store.chats.reversed.where((c) => c.group && !c.archived),
    );
    final archived = shown(store.archived);
    final shared = spaces.where((s) => matches(s.name)).toList();
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Text(
        text,
        style: TextStyle(color: BlastoPalette.of(context).muted, fontSize: 13),
      ),
    );
    final list = [
      row(
        line(l10n.newChat),
        leading: const Icon(Icons.edit_square, size: 20),
        onTap: ready ? newChat : null,
      ),
      searchRow(ready),
      if (store.conversationArchive)
        row(
          line(archive ? l10n.activeChats : l10n.archived),
          leading: Icon(
            archive ? Icons.chat_bubble_outline : Icons.archive_outlined,
            size: 20,
          ),
          onTap: () => setState(() => showArchived = !showArchived),
        ),
      if (widget.api case final api?)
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
      if (unread.total > 0)
        row(
          line(l10n.markRead),
          leading: count(unread.total, const Icon(Icons.done_all, size: 20)),
          onTap: unread.clear,
        ),
      if (archive) ...[
        heading(l10n.archived),
        if (archived.isEmpty)
          note(query.isEmpty ? l10n.noArchived : l10n.noMatchingChats)
        else
          for (final chat in archived)
            chatRow(chat, threads: false, section: 'archived'),
      ] else ...[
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
        if (loading) const LoadingRows(padding: EdgeInsets.all(10)),
        for (final chat in bots) chatRow(chat, section: 'bot'),
        if (recents.isNotEmpty) heading(l10n.recents),
        for (final chat in recents) chatRow(chat, section: 'room'),
        if (widget.api case final api?) ...[
          heading(
            l10n.sharedSpaces,
            IconButton(
              tooltip: l10n.manageSharedChats,
              icon: const Icon(Icons.group_add_outlined, size: 20),
              onPressed: () => showShared(SharedSpacesPage(SpacesClient(api))),
            ),
          ),
          for (final space in shared)
            row(
              line(space.name),
              leading: const Icon(Icons.groups_outlined, size: 20),
              onTap: () => showShared(sharedChat(SpacesClient(api), space)),
            ),
        ],
        if (query.isNotEmpty &&
            bots.isEmpty &&
            recents.isEmpty &&
            shared.isEmpty)
          note(l10n.noMatchingChats),
      ],
    ];
    final footer = [const Divider(height: 9), settingsRow()];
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

  /// Settings, with the account menu at its end.
  Widget settingsRow() => row(
    line(context.l10n.settings),
    leading: const Icon(Icons.settings_outlined, size: 20),
    selected: settings,
    onTap: () {
      pause();
      scaffold.currentState?.closeDrawer();
      setState(() {
        settings = true;
        parent = null;
      });
    },
    trailing: account(),
  );

  bool get canLeave => !leaving && push?.busy != true;

  String get signOutLabel => widget.api?.core == null
      ? context.l10n.signOut
      : context.l10n.coreSignOut;

  Future<void> loadAccounts() async {
    final next = await SharedAccounts.instance.load();
    if (mounted) setState(() => accounts = next);
  }

  Future<void> onAccountAction(String value) async {
    if (value == 'add') {
      await widget.addAccount?.call();
      return;
    }
    if (value == 'signout') {
      await leave(true);
      return;
    }
    if (value == 'switch') {
      await leave(false);
      return;
    }
    if (value == 'qr') {
      await scanApprove();
      return;
    }
    if (value.startsWith('account:')) {
      await widget.switchAccount?.call(value.substring(8));
    }
  }

  String approveToken() {
    final core = widget.api?.core?.accessToken ?? '';
    if (core.isNotEmpty) return core;
    final shared = accounts.active?.accessToken ?? '';
    if (shared.isNotEmpty) return shared;
    return widget.api?.session ?? '';
  }

  Future<void> scanApprove() async {
    final raw = await (widget.scanQr ?? scanQrCode)(context);
    if (raw == null || !mounted) return;
    final link = QrLoginLink.parse(raw);
    if (link == null || !link.isApprove) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.invalidQr)));
      return;
    }
    final allowed = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(
              context.l10n.approveDevice(link.host),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(context.l10n.approveDeviceHint),
            FilledButton(
              onPressed: () => Navigator.pop(sheet, true),
              child: Text(context.l10n.allowSignIn),
            ),
            TextButton(
              onPressed: () => Navigator.pop(sheet, false),
              child: Text(context.l10n.cancel),
            ),
          ],
        ),
      ),
    );
    if (allowed != true || !mounted) return;
    try {
      await approveQrLogin(
        link,
        token: approveToken(),
        client: widget.api?.client,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.qrApproved)));
    } on Exception {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.qrApproveFailed)));
    }
  }

  Widget account() {
    final l10n = context.l10n;
    final palette = BlastoPalette.of(context);
    final url = widget.api?.url;
    final active = accounts.active;
    final name =
        active?.label ??
        (url == null ? l10n.localPreview : Uri.parse(url).host);
    return PopupMenuButton<String>(
      tooltip: l10n.account,
      borderRadius: BorderRadius.circular(radiusInput),
      enabled: canLeave,
      onSelected: onAccountAction,
      itemBuilder: (_) => [
        PopupMenuItem(enabled: false, child: Text(name)),
        for (final account in accounts.accounts)
          if (account.id != active?.id)
            PopupMenuItem(
              value: 'account:${account.id}',
              child: Text(account.label),
            ),
        if (widget.addAccount != null)
          PopupMenuItem(value: 'add', child: Text(l10n.addAnotherAccount)),
        if (widget.api != null)
          PopupMenuItem(value: 'qr', child: Text(l10n.scanQrApprove)),
        PopupMenuItem(value: 'switch', child: Text(l10n.switchServer)),
        if (widget.api != null)
          PopupMenuItem(value: 'signout', child: Text(signOutLabel)),
      ],
      child: SizedBox.square(
        dimension: touchTarget,
        child: Center(
          child: CircleAvatar(
            radius: 13,
            backgroundColor: palette.ink,
            foregroundColor: palette.canvas,
            child: Text(
              name.characters.first.toUpperCase(),
              textScaler: TextScaler.noScaling,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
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
        if (widget.api case final api?)
          CoreSettings(
            api,
            switcher,
            userId: store.userId,
            managesGlobalKeys: store.managesGlobalKeys,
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
        if (widget.addAccount != null)
          ListTile(
            title: Text(context.l10n.addAnotherAccount),
            onTap: canLeave ? () => widget.addAccount!() : null,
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

  /// Focused Dark draws a line under a [ruled] reply, as the web app does.
  Widget message(
    Chat chat,
    Message m, {
    bool root = false,
    bool ruled = false,
  }) {
    final palette = BlastoPalette.of(context);
    if (m.system) {
      return Padding(
        key: ValueKey(m.id),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: ChatMarkdown(
          context.messageText(m, false),
          style: TextStyle(color: palette.muted, fontSize: 13),
        ),
      );
    }
    final mine = m.sender == 'You';
    final bot = mine
        ? null
        : store.bots.where((b) => b.name == m.sender).firstOrNull;
    final thread = store.thread(chat.id, m.id);
    final replies = max(thread.length, m.replyCount);
    final question = mine ? null : m.question;
    // Older answers are replies. Others follow the question.
    final response = question == null
        ? null
        : thread.where((v) => v.sender == 'You').firstOrNull;
    final answered =
        response != null ||
        m.replyCount > 0 ||
        (question != null &&
            store
                .thread(chat.id, m.parent)
                .skipWhile((v) => v.id != m.id)
                .any((v) => v.sender == 'You'));
    final n = unread.count((chat: chat.id, parent: m.id));
    // Only name the bot when more than one can answer.
    final named = !mine && (m.to != null || store.partner(chat) == null);
    final name = m.to == null ? m.sender : '${m.sender} → ${m.to}';
    // The server keeps one level of replies. Older ones allow more.
    final leaf =
        m.parent != null && store.replies.containsKey((chat.id, m.parent));
    final rule = ruled && !mine && palette.dark;
    final label = Theme.of(context).textTheme.labelLarge;
    final built = root ? roots : rows;
    final facts = (
      chat,
      bot,
      replies,
      response,
      answered,
      n,
      named,
      leaf,
      rule,
      context.l10n,
      palette,
      label,
    );
    if (built[m] case (final before, final same) when before == facts) {
      return same;
    }
    final style = mine
        ? TextStyle(color: palette.ink, fontSize: 16, height: 1.5)
        : replyStyle(context);
    final content = InkWell(
      borderRadius: BorderRadius.circular(radiusBubble),
      onTap: root || leaf ? null : () => open(chat.id, m.id),
      child: Padding(
        padding: mine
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
                      name,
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
              mine
                  ? Text(
                      context.messageText(m, widget.api == null),
                      style: style,
                    )
                  : ChatMarkdown(
                      context.messageText(m, widget.api == null),
                      style: style,
                    ),
            if (m.attachments.isNotEmpty)
              AttachmentChips(m.attachments, widget.api),
            if (m.interrupted) StatusPill(context.l10n.stoppedReply),
            if (question != null && answered) ...[
              Text(context.l10n.sample(question.question), style: style),
              if (response != null)
                Text(
                  context.l10n.yourAnswer(response.text),
                  style: label,
                ),
            ] else if (question != null)
              QuestionCard(
                question,
                // Answer where the question was asked, so the bot goes on here.
                (text) => answer(chat, root ? m.id : m.parent, text),
                key: ValueKey(m.id),
              ),
            if (m.scheduleName case final schedule?)
              Text(
                schedule,
                style: TextStyle(color: palette.muted, fontSize: 13),
              ),
            if (!root && (replies > 0 || n > 0))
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
    final row = Padding(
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
                  : name,
              child: Material(
                color: mine ? palette.alt : Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(radiusBubble),
                ),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
    final next = DecoratedBox(
      key: ValueKey(m.id),
      decoration: BoxDecoration(
        border: rule ? Border(bottom: BorderSide(color: palette.line)) : null,
      ),
      child: rule
          ? Padding(padding: const EdgeInsets.only(bottom: 16), child: row)
          : row,
    );
    built[m] = (facts, next);
    return next;
  }

  void back() {
    if (settings) {
      setState(() => settings = false);
      if (current != null) refresh(current!);
      return;
    }
    open(current!, store.original(current!, parent)?.parent);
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
              style: headingStyle(context, 28),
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
    final root = thread == null ? null : store.original(chat.id, thread);
    final items = store.thread(chat.id, thread).reversed.toList();
    final spot = place(chat, thread);
    final outbox = outgoing[spot] ?? const <Message>[];
    final queued = store.queued[(chat.id, thread)] ?? const <Message>[];
    final replying = store.replying(chat.id, thread);
    final writing = replying ? store.writing(chat.id, thread) : null;
    final status = replying
        ? replyProgress(
            context.l10n,
            store.tail(chat.id, thread),
            store.waited(chat.id, thread),
          )
        : outbox.isNotEmpty || sending.contains(spot)
        ? context.l10n.statusWorking
        : null;
    final problem = problems[spot];
    // Nothing is known about the messages yet. An empty chat would mislead.
    final waiting =
        widget.api != null &&
        items.isEmpty &&
        !identical(chat, draft) &&
        !tried.contains((chat.id, thread)) &&
        (thread == null || root == null || root.replyCount > 0);
    // The list is reversed, so the newest is first.
    final below = <Widget>[
      if (problem != null)
        Semantics(
          key: const ValueKey('problem'),
          liveRegion: true,
          child: Text(
            problem,
            style: TextStyle(color: BlastoPalette.of(context).dangerText),
          ),
        ),
      ...[
        for (final (i, m) in queued.indexed)
          waitingRow(chat, thread, m, i, sent: true),
        if (replying)
          for (final (i, m) in outbox.indexed)
            waitingRow(chat, thread, m, queued.length + i),
      ].reversed,
      if (writing != null)
        // The label stays the same, so a screen reader says it once and is not
        // interrupted by every word.
        Semantics(
          key: const ValueKey('writing'),
          container: true,
          explicitChildNodes: true,
          liveRegion: true,
          label: context.l10n.statusWriting,
          child: IgnorePointer(child: message(chat, writing, root: true)),
        )
      else if (status != null)
        Align(
          key: const ValueKey('status'),
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ChatStatus(status),
          ),
        ),
      if (!replying)
        for (final m in outbox.reversed)
          Opacity(
            key: ValueKey(m.id),
            opacity: .6,
            child: IgnorePointer(child: message(chat, m, root: true)),
          ),
      if (waiting && thread != null)
        LoadingRows(
          key: const ValueKey('loading'),
          label: context.l10n.statusConnecting,
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
    ];
    Widget top() => thread == null
        ? LoadingRows(
            key: const ValueKey('older'),
            label: context.l10n.statusConnecting,
            padding: const EdgeInsets.symmetric(vertical: 12),
          )
        : root == null
        ? Text(
            key: const ValueKey('original'),
            context.l10n.originalUnavailable,
          )
        : message(
            chat,
            root,
            root: true,
            ruled: items.isNotEmpty || writing != null,
          );

    return Column(
      children: [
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
                            queued.isEmpty &&
                            status == null &&
                            problem == null
                        ? waiting
                              ? LoadingRows(
                                  label: context.l10n.statusConnecting,
                                  padding: EdgeInsets.symmetric(
                                    horizontal: inset,
                                    vertical: 16,
                                  ),
                                )
                              : greeting(chat)
                        : MessageList(
                            key: ValueKey((chat.id, thread)),
                            scroll: scrolls.putIfAbsent(spot, ChatScroll.new),
                            padding: EdgeInsets.symmetric(
                              horizontal: inset,
                              vertical: 12,
                            ),
                            ids: [
                              for (final row in below)
                                (row.key! as ValueKey<String>).value,
                              for (final m in items) m.id,
                              if (thread == null) ...[
                                if (store.hasOlder(chat.id)) 'older',
                              ] else if (root != null || !waiting)
                                root?.id ?? 'original',
                            ],
                            row: (_, index) {
                              final i = index - below.length;
                              // The loading row itself does not count. It moves
                              // to the new end when a page arrives.
                              if (thread == null &&
                                  i > items.length - 10 &&
                                  i < items.length &&
                                  store.hasOlder(chat.id)) {
                                loadOlder(chat.id);
                              }
                              return i < 0
                                  ? below[index]
                                  : i < items.length
                                  ? message(
                                      chat,
                                      items[i],
                                      ruled: i > 0 || writing != null,
                                    )
                                  : top();
                            },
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
                          Composer(
                            widget.api,
                            chat,
                            (text, voice, {attachmentIds = const []}) => send(
                              chat,
                              thread,
                              text,
                              voice,
                              attachmentIds: attachmentIds,
                            ),
                            bot: store.partner(chat),
                            waiting: replying,
                            unsent: unsent.putIfAbsent(spot, UnsentMessage.new),
                            onSending: (message, sending) =>
                                track(spot, message, sending),
                            // The server only accepts files for chats it has.
                            threadId: identical(chat, draft) ? null : chat.id,
                            key: ValueKey(spot),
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

  /// A message that goes out after the current reply.
  Widget waitingRow(
    Chat chat,
    String? thread,
    Message m,
    int index, {
    bool sent = false,
  }) => Padding(
    key: ValueKey('queue:${m.id}'),
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      spacing: 8,
      children: [
        StatusPill(
          index == 0 ? context.l10n.nextUp : context.l10n.queuedMessage,
          status: BlastoStatus.queued,
        ),
        Expanded(child: line(context.messageText(m, false))),
        if (sent)
          IconButton(
            tooltip: context.l10n.removeQueued,
            icon: const Icon(Icons.close, size: 20),
            onPressed: () => unqueue(chat, thread, m),
          )
        else
          const SizedBox(height: touchTarget),
      ],
    ),
  );

  Future<void> unqueue(Chat chat, String? thread, Message m) async {
    try {
      await store.removeQueued(chat.id, thread, m.id);
      update();
    } catch (e) {
      // It may have gone out already.
      fail(e);
      await refresh(chat.id, quiet: true);
    }
  }

  /// Shows a message from the moment it is sent until it is done.
  void track((String, String?) spot, Message message, bool sending) {
    final list = outgoing.putIfAbsent(spot, () => []);
    if (sending) {
      problems.remove(spot);
      list.add(message);
      scrolls[spot]?.toNewest();
    } else {
      list.remove(message);
    }
    update();
  }

  /// Sends the answer to a question. Like any message, it shows at once.
  Future<bool> answer(Chat chat, String? thread, String text) async {
    final spot = place(chat, thread);
    final message = Message('sending-${store.id()}', 'You', text);
    track(spot, message, true);
    final sent = await send(chat, thread, text, null);
    track(spot, message, false);
    return sent;
  }

  Future<bool> send(
    Chat chat,
    String? thread,
    String text,
    Model? voice, {
    List<String> attachmentIds = const [],
  }) async {
    final spot = place(chat, thread);
    if (store.find(chat.id) == null) {
      // An earlier message may have created this chat in the meantime.
      final id = drafts.entries
          .where((e) => e.value == chat.id)
          .firstOrNull
          ?.key;
      chat = store.find(id) ?? chat;
    }
    picked = null;
    sending.add(spot);
    problems.remove(spot);
    update();
    try {
      if (store.find(chat.id) == null) {
        chat = await create(chat, text);
        update();
      }
      await store.send(
        chat,
        text,
        thread,
        voice,
        attachmentIds: attachmentIds,
      );
      if (mounted) await refresh(chat.id, quiet: true);
      return true;
    } catch (e) {
      if (mounted) problems[spot] = context.requestError(e);
      return false;
    } finally {
      sending.remove(spot);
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
    drawn = store.changes;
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
        onDrawerChanged: (open) {
          menuOpen = open;
          unawaited(watchMenu());
          if (open) unawaited(loadSpaces());
        },
        drawer: docked
            ? null
            : Drawer(
                width: min(304, MediaQuery.sizeOf(context).width * .84),
                // Built only while it is open.
                child: Builder(builder: (_) => sidebar()),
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
                          if (loadFailed && !failed && !settings)
                            TextButton(
                              onPressed: load,
                              child: Text(context.l10n.workspaceError),
                            ),
                          Expanded(
                            child: settings
                                ? preferences()
                                : loading
                                ? LoadingRows(
                                    label: context.l10n.statusConnecting,
                                  )
                                : failed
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
              onPressed: () {
                if (!docked) return scaffold.currentState!.openDrawer();
                setState(() => sidebarOpen = true);
                unawaited(watchMenu());
              },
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
            IconButton(
              tooltip: l10n.newChat,
              icon: const Icon(Icons.edit_square),
              onPressed: loading || failed ? null : newChat,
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
