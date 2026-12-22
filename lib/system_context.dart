import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'domain.dart';
import 'ops_panel.dart';

const _path = 'context/system';
const _categories = [
  'background',
  'interest',
  'preference',
  'convention',
  'project_learning',
  'goal',
];
const _peers = {
  'core_url': 'Blasto Core',
  'vibe_url': 'Blasto Vibe',
  'bots_url': 'Blasto Bots',
};

class SystemContextClient {
  SystemContextClient(this.api);
  final Api? api;
  final _demo = <Json>[
    {
      'id': 'preview',
      'content': 'Prefer concise project updates.',
      'category': 'preference',
      'source_service': 'Blasto Bots',
    },
  ];
  int _latest = 0;
  Json settings = {'auto_learn': false, 'peers': <String, dynamic>{}};

  Future<List<SystemContextEntry>> load(
    String category,
    String query,
    bool forgotten,
  ) async {
    final request = ++_latest;
    final params = Uri(
      queryParameters: {
        if (category.isNotEmpty) 'category': category,
        if (query.isNotEmpty) 'q': query,
        'include_forgotten': '$forgotten',
      },
    );
    final result = await api?.call('$_path$params');
    final rows = result?['entries'] ?? result?['system'] ?? result?['items'];
    final entries = <SystemContextEntry>[
      for (final row in api == null ? _demo : rows)
        SystemContextEntry.read(row),
    ];
    if (result != null && request == _latest) {
      final Json config = result['settings'] ?? result;
      settings = {
        'auto_learn': config['auto_learn'] ?? settings['auto_learn'],
        'peers': config['peers'] ?? settings['peers'],
      };
    }
    return entries
        .where(
          (e) =>
              (forgotten || e.active) &&
              (api != null ||
                  ((category.isEmpty || e.category == category) &&
                      e.content.toLowerCase().contains(query.toLowerCase()))),
        )
        .toList()
      ..sort(
        (a, b) => a.pinned == b.pinned
            ? (b.updatedAt ?? '').compareTo(a.updatedAt ?? '')
            : a.pinned
            ? -1
            : 1,
      );
  }

  Future<void> save(Json entry, [String? id]) async {
    if (api == null) {
      if (id == null) {
        _demo.insert(0, {
          'id': DateTime.now().microsecondsSinceEpoch.toString(),
          ...entry,
        });
      } else {
        _demo.firstWhere((e) => e['id'] == id).addAll(entry);
      }
    } else if (id == null) {
      await api!.call('$_path/learn', data: {'entry': entry, 'explicit': true});
    } else {
      await api!.call(
        '$_path/${Uri.encodeComponent(id)}',
        method: 'PATCH',
        data: entry,
      );
    }
  }

  Future<void> forget(String id) async {
    if (api == null) return save({'active': false}, id);
    await api!.call('$_path/${Uri.encodeComponent(id)}', method: 'DELETE');
  }

  Future<void> configure(Json changes) async {
    ++_latest;
    final next = {...settings, ...changes};
    await api?.call('$_path/settings', update: true, data: next);
    settings = next;
  }

  Future<void> sync() async {
    await api?.call('$_path/sync', data: {});
  }
}

DropdownButton<String> _category(
  String value,
  ValueChanged<String?> change, {
  bool filter = false,
}) => DropdownButton(
  value: value,
  isExpanded: true,
  items: [
    if (filter)
      const DropdownMenuItem(value: '', child: Text('All categories')),
    for (final c in _categories)
      DropdownMenuItem(value: c, child: Text(c.replaceAll('_', ' '))),
  ],
  onChanged: change,
);

class SystemContextPanel extends StatefulWidget {
  const SystemContextPanel(this.client, {super.key});
  final SystemContextClient client;
  @override
  State<SystemContextPanel> createState() => _SystemContextPanelState();
}

class _SystemContextPanelState extends State<SystemContextPanel> {
  SystemContextClient get client => widget.client;
  List<SystemContextEntry> entries = [];
  String category = '', query = '';
  bool forgotten = false, busy = false, ready = false;
  String? error;
  Timer? debounce;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    debounce?.cancel();
    super.dispose();
  }

  Future<void> load([Future<void> Function()? action, String? notice]) async {
    debounce?.cancel();
    final request = ++generation;
    setState(() {
      busy = action != null;
      error = null;
    });
    try {
      await action?.call();
      if (!mounted) return;
      if (notice != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(notice)));
      }
      final data = await client.load(category, query, forgotten);
      if (mounted && request == generation) {
        setState(() {
          entries = data;
          ready = true;
        });
      }
    } catch (e) {
      if (mounted && request == generation) {
        setState(
          () => error = e is ApiException
              ? e.message
              : 'Could not update context. Try again.',
        );
      }
    } finally {
      if (mounted && request == generation) setState(() => busy = false);
    }
  }

  Future<void> edit([SystemContextEntry? entry]) async {
    var content = entry?.content ?? '',
        selected = entry?.category ?? 'preference';
    final result = await showDialog<Json>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, change) => AlertDialog(
          title: Text(entry == null ? 'Add context' : 'Edit context'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _category(selected, (v) => change(() => selected = v!)),
              TextFormField(
                initialValue: content,
                autofocus: true,
                maxLines: null,
                decoration: const InputDecoration(labelText: 'Content'),
                onChanged: (v) => change(() => content = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: content.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, {
                      'category': selected,
                      'content': content.trim(),
                    }),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted) {
      await load(() => client.save(result, entry?.id));
    }
  }

  Future<void> peers() async {
    final form = GlobalKey<FormState>();
    final urls = Json.from(client.settings['peers'] ?? {});
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Peer URLs'),
        scrollable: true,
        content: Form(
          key: form,
          child: Column(
            children: [
              for (final peer in _peers.entries)
                TextFormField(
                  initialValue: urls[peer.key],
                  decoration: InputDecoration(
                    labelText: peer.value,
                    hintText: 'https://',
                  ),
                  keyboardType: TextInputType.url,
                  validator: (raw) {
                    final v = raw!.trim();
                    try {
                      urls[peer.key] = v.isEmpty ? '' : normalize(v);
                      return null;
                    } on FormatException catch (e) {
                      return e.message;
                    }
                  },
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, true);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await load(() => client.configure({'peers': urls}));
    }
  }

  @override
  Widget build(BuildContext context) =>
      OpsPanel('System-Wide Learned Context', busy ? null : () => load(), [
        if (client.api == null)
          const Text('Local preview · Changes last for this session.'),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (!ready && error == null || busy) const LinearProgressIndicator(),
        if (ready)
          AbsorbPointer(
            key: const ValueKey('context controls'),
            absorbing: busy,
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Auto-learn'),
                  value: client.settings['auto_learn'] == true,
                  onChanged: (v) =>
                      load(() => client.configure({'auto_learn': v})),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: peers,
                      child: const Text('Peer URLs'),
                    ),
                    OutlinedButton(
                      onPressed: () => load(
                        client.sync,
                        client.api == null
                            ? 'Preview only · No data sent'
                            : 'Sync requested',
                      ),
                      child: const Text('Sync now'),
                    ),
                    FilledButton(
                      onPressed: () => edit(),
                      child: const Text('Add context'),
                    ),
                  ],
                ),
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'Search context',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (v) {
                    query = v.trim();
                    debounce?.cancel();
                    debounce = Timer(
                      const Duration(milliseconds: 300),
                      () => load(),
                    );
                  },
                ),
                _category(category, (v) {
                  category = v!;
                  load();
                }, filter: true),
                CheckboxListTile(
                  value: forgotten,
                  title: const Text('Include forgotten'),
                  onChanged: (v) {
                    forgotten = v!;
                    load();
                  },
                ),
                if (entries.isEmpty) const Text('No matching entries'),
                for (final e in entries)
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          title: Text(e.content),
                          subtitle: Text(
                            [
                              e.category.replaceAll('_', ' '),
                              ?e.sourceService,
                              if (!e.active) 'Forgotten',
                            ].join(' · '),
                          ),
                        ),
                        Wrap(
                          children: [
                            if (e.active) ...[
                              IconButton(
                                tooltip: e.pinned ? 'Unpin' : 'Pin',
                                icon: Icon(
                                  e.pinned
                                      ? Icons.push_pin
                                      : Icons.push_pin_outlined,
                                ),
                                onPressed: () => load(
                                  () =>
                                      client.save({'pinned': !e.pinned}, e.id),
                                ),
                              ),
                              TextButton(
                                onPressed: () => edit(e),
                                child: const Text('Edit'),
                              ),
                              TextButton(
                                onPressed: () =>
                                    load(() => client.forget(e.id)),
                                child: const Text('Forget'),
                              ),
                            ] else
                              TextButton(
                                onPressed: () => load(
                                  () => client.save({'active': true}, e.id),
                                ),
                                child: const Text('Restore'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ]);
}
