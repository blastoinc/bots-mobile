// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'localization.dart';
import 'theme.dart';

class OpsPanel extends StatelessWidget {
  const OpsPanel(this.title, this.refresh, this.children, {super.key});
  final String title;
  final VoidCallback? refresh;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: const CloseButton(),
      title: Text(title, style: Theme.of(context).textTheme.titleMedium),
      actions: [
        IconButton(
          tooltip: context.l10n.refresh,
          onPressed: refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: ListView(padding: const EdgeInsets.all(16), children: children),
    ),
  );
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {this.status = BlastoStatus.neutral, super.key});
  final String label;
  final BlastoStatus status;

  @override
  Widget build(BuildContext context) {
    final colors = statusColors(status, BlastoPalette.of(context));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colors.bg,
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(radiusPill),
      ),
      child: Text(label, style: TextStyle(color: colors.text)),
    );
  }
}
