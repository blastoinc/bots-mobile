// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'domain.dart';
import 'localization.dart';
import 'ops_panel.dart';
import 'theme.dart';

const aiKeyProviders = {
  'openai': 'OpenAI',
  'anthropic': 'Anthropic',
  'xai': 'xAI',
  'gemini': 'Google Gemini',
  'openrouter': 'OpenRouter',
  'azure_openai': 'Azure OpenAI',
};

/// Sets or clears AI provider keys. Blasto Core stores them and only ever
/// returns whether one exists and its last characters.
class AiKeysPage extends StatefulWidget {
  const AiKeysPage(this.api, {super.key, this.managesGlobalKeys = false});
  final Api api;
  final bool managesGlobalKeys;

  @override
  State<AiKeysPage> createState() => _AiKeysPageState();
}

class _AiKeysPageState extends State<AiKeysPage> {
  bool global = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.aiKeys)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (widget.managesGlobalKeys)
                InputDecorator(
                  decoration: InputDecoration(labelText: l10n.aiKeyScope),
                  child: DropdownButton<bool>(
                    isExpanded: true,
                    value: global,
                    underline: const SizedBox.shrink(),
                    items: [
                      DropdownMenuItem(
                        value: false,
                        child: Text(l10n.aiPersonalKeys),
                      ),
                      DropdownMenuItem(
                        value: true,
                        child: Text(l10n.aiGlobalKeys),
                      ),
                    ],
                    onChanged: (value) => setState(() => global = value!),
                  ),
                ),
              Text(global ? l10n.aiGlobalHelp : l10n.aiPersonalHelp),
              for (final MapEntry(key: id, value: name)
                  in aiKeyProviders.entries)
                _ProviderKey(
                  widget.api,
                  id,
                  name,
                  global: global,
                  key: ValueKey((global, id)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProviderKey extends StatefulWidget {
  const _ProviderKey(
    this.api,
    this.id,
    this.name, {
    required this.global,
    super.key,
  });
  final Api api;
  final String id, name;
  final bool global;

  @override
  State<_ProviderKey> createState() => _ProviderKeyState();
}

class _ProviderKeyState extends State<_ProviderKey> {
  final input = TextEditingController();
  Json? status;
  bool busy = true, failed = false;
  String? note;

  @override
  void initState() {
    super.initState();
    request('GET');
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> request(String method, [Json? data]) async {
    try {
      final next = await widget.api.call(
        'ai/keys/${widget.global ? 'global' : 'user'}/${widget.id}',
        data: data,
        method: method,
      );
      if (!mounted) return;
      status = next;
      failed = false;
      note = switch (method) {
        'PUT' => context.l10n.aiKeySaved,
        'DELETE' => context.l10n.aiKeyCleared,
        _ => null,
      };
    } catch (e) {
      if (!mounted) return;
      final code = e is ApiException ? e.statusCode : null;
      if (method == 'GET' || code != 400) failed = true;
      note = switch (code) {
        403 => context.l10n.aiKeyDenied,
        400 => context.l10n.aiKeyInvalid,
        _ => context.l10n.aiKeysUnavailable,
      };
    }
    setState(() => busy = false);
  }

  Future<bool> confirm(String question, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(question),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> save() async {
    final l10n = context.l10n, value = input.text.trim();
    if (value.isEmpty) return;
    if (widget.global &&
        !await confirm(l10n.aiConfirmSet(widget.name), l10n.aiSetGlobal)) {
      return;
    }
    if (!mounted) return;
    // The key leaves the screen as soon as it is sent.
    input.clear();
    setState(() {
      busy = true;
      note = null;
    });
    await request('PUT', {'api_key': value});
  }

  Future<void> clear() async {
    final l10n = context.l10n;
    final yes = widget.global
        ? await confirm(l10n.aiConfirmGlobal(widget.name), l10n.aiClearGlobal)
        : await confirm(l10n.aiConfirmUser(widget.name), l10n.aiClearUser);
    if (!yes || !mounted) return;
    setState(() {
      busy = true;
      note = null;
    });
    await request('DELETE');
  }

  String get label {
    final l10n = context.l10n, status = this.status;
    if (failed) return l10n.aiUnavailable;
    if (status == null) return l10n.aiChecking;
    final source = switch (status['source']) {
      'user' => l10n.aiPersonalOverride,
      'global' => l10n.aiGlobalDefault,
      _ => l10n.aiNotConfigured,
    };
    final hint = status['hint'];
    return status['configured'] == true &&
            hint is String &&
            RegExp(r'^\*{4}[\w.+/=-]{4}$').hasMatch(hint)
        ? l10n.detailPair(source, hint)
        : source;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final saved =
        status?[widget.global ? 'global_configured' : 'user_override'] == true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              widget.name,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            StatusPill(label),
          ],
        ),
        if (status != null) ...[
          TextField(
            controller: input,
            enabled: !busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              labelText: l10n.detailPair(widget.name, l10n.aiNewKey),
            ),
            onSubmitted: (_) => save(),
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: busy ? null : save,
                child: Text(l10n.save),
              ),
              if (saved)
                TextButton(
                  onPressed: busy ? null : clear,
                  child: Text(
                    widget.global ? l10n.aiClearGlobal : l10n.aiClearUser,
                  ),
                ),
            ],
          ),
        ],
        if (note case final note?)
          Semantics(
            liveRegion: true,
            child: Text(
              note,
              style: TextStyle(
                color: BlastoPalette.of(context).muted,
                fontSize: 13,
              ),
            ),
          ),
      ],
    );
  }
}
