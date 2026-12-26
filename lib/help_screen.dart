// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'chat_markdown.dart';
import 'chat_status.dart';
import 'domain.dart';
import 'help_docs.dart';
import 'localization.dart';

class HelpScreen extends StatelessWidget {
  const HelpScreen(this.api, {super.key});
  final Api? api;

  @override
  Widget build(BuildContext context) => _HelpTabs(
    api,
    key: ValueKey((api, context.l10n.localeName)),
  );
}

class _HelpTabs extends StatefulWidget {
  const _HelpTabs(this.api, {super.key});
  final Api? api;

  @override
  State<_HelpTabs> createState() => _HelpTabsState();
}

class _HelpTabsState extends State<_HelpTabs> {
  late final client = HelpClient(widget.api, context.l10n);
  late final catalog = client.docs();
  final search = TextEditingController();
  final input = TextEditingController();
  final history = <HelpMessage>[];
  String query = '';
  String? category;
  bool waiting = false;

  @override
  void dispose() {
    search.dispose();
    input.dispose();
    super.dispose();
  }

  void read(HelpArticle article) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => HelpArticleScreen(article)),
    );
  }

  void append(HelpMessage message) {
    history.add(message);
    if (history.length > 24) history.removeAt(0);
  }

  Future<void> send() async {
    if (waiting || input.text.trim().isEmpty) return;
    setState(() {
      append(HelpMessage(input.text, user: true));
      input.clear();
      waiting = true;
    });
    final reply = await client.ask(history);
    if (!mounted) return;
    setState(() {
      append(reply);
      waiting = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(strings.helpTitle),
          bottom: TabBar(tabs: [
            Tab(text: strings.helpDocs),
            Tab(text: strings.helpAssistant),
          ]),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: TabBarView(children: [docs(), assistant()]),
            ),
          ),
        ),
      ),
    );
  }

  Widget docs() => FutureBuilder<List<HelpArticle>>(
    future: catalog,
    initialData: client.frozen,
    builder: (context, snapshot) {
      final articles = snapshot.requireData;
      final categories = articles.map((a) => a.category).toSet();
      final selected = categories.contains(category) ? category : null;
      final results = articles.where((a) =>
          (selected == null || a.category == selected) &&
          a.index.contains(query));
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: search,
            decoration: InputDecoration(
              labelText: context.l10n.helpSearch,
              prefixIcon: const Icon(Icons.search),
            ),
            onChanged: (value) => setState(() => query = fold(value.trim())),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final name in <String?>[null, ...categories])
                ChoiceChip(
                  label: Text(name ?? context.l10n.helpAll),
                  selected: selected == name,
                  onSelected: (on) => setState(() => category = on ? name : null),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (results.isEmpty) Text(context.l10n.helpEmpty),
          for (final a in results)
            Card(
              color: Theme.of(context).colorScheme.surface,
              child: ListTile(
                title: Text(a.title),
                subtitle: Text(a.summary),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => read(a),
              ),
            ),
        ],
      );
    },
  );

  Widget assistant() {
    final strings = context.l10n;
    return Column(
      children: [
        Expanded(
          child: history.isEmpty
              ? ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    Icon(Icons.forum_outlined, size: 40,
                        color: Theme.of(context).colorScheme.primary),
                    const SizedBox(height: 16),
                    Text(widget.api == null ? strings.helpLocal : strings.helpIntro,
                        textAlign: TextAlign.center),
                  ],
                )
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.all(12),
                  itemCount: history.length,
                  itemBuilder: (_, i) => bubble(history[history.length - i - 1]),
                ),
        ),
        if (waiting)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: ChatStatus(strings.statusThinking),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: input,
            maxLength: 4000,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => send(),
            decoration: InputDecoration(
              labelText: strings.helpAsk,
              suffixIcon: IconButton(
                tooltip: strings.send,
                onPressed: waiting ? null : send,
                icon: const Icon(Icons.send),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget bubble(HelpMessage message) {
    final theme = Theme.of(context);
    final strings = context.l10n;
    final byline = [
      if (message.user)
        strings.you
      else if (message.aiConfigured)
        strings.helpAssistant
      else
        strings.helpSources,
      ?message.provider,
      ?message.model,
    ].join(' · ');
    return Card(
      color: message.user
          ? theme.colorScheme.primary.withValues(alpha: .09)
          : theme.colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(byline, style: theme.textTheme.labelLarge),
            const SizedBox(height: 6),
            message.user
                ? Text(message.content)
                : ChatMarkdown(message.content),
            if (message.citations.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                children: [
                  for (final citation in message.citations)
                    ActionChip(
                      avatar: const Icon(Icons.menu_book_outlined, size: 18),
                      label: Text(citation.title, overflow: TextOverflow.ellipsis),
                      tooltip: citation.title,
                      onPressed: () => read(client.frozen.firstWhere(
                        (a) => a.id == citation.id,
                      )),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class HelpArticleScreen extends StatelessWidget {
  const HelpArticleScreen(this.article, {super.key});
  final HelpArticle article;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(article.category)),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(article.title, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 16),
              SelectableText(article.body, style: Theme.of(context).textTheme.bodyLarge),
            ],
          ),
        ),
      ),
    ),
  );
}
