import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:http/http.dart' show ClientException;

import 'domain.dart';
import 'ops_panel.dart';

String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  var size = bytes.toDouble();
  var unit = 0;
  while (size >= 1024 && unit < units.length - 1) {
    size /= 1024;
    unit++;
  }
  return '${size.toStringAsFixed(size == size.round() ? 0 : 1)} ${units[unit]}';
}

String formatUptime(int seconds) {
  final time = Duration(seconds: seconds);
  if (time.inDays > 0) return '${time.inDays}d ${time.inHours % 24}h';
  if (time.inHours > 0) return '${time.inHours}h ${time.inMinutes % 60}m';
  if (time.inMinutes > 0) return '${time.inMinutes}m ${seconds % 60}s';
  return '${seconds}s';
}

class WorkerToolchain {
  WorkerToolchain.fromJson(Json json)
    : name = json['name'] ?? '',
      version = json['version']?.toString() ?? '';
  final String name, version;
}

class WorkerSystemInfo {
  WorkerSystemInfo.fromJson(Json json)
    : id = json['id']?.toString() ?? '',
      name = json['name'] ?? json['id']?.toString() ?? 'Worker',
      status = json['status'] ?? 'offline',
      diskAvailableBytes = json['diskAvailableBytes'],
      diskTotalBytes = json['diskTotalBytes'],
      ramAvailableBytes = json['ramAvailableBytes'],
      ramTotalBytes = json['ramTotalBytes'],
      cpuCores = json['cpuCores'],
      cpuLoad1m = json['cpuLoad1m'],
      cpuUsagePercent = json['cpuUsagePercent'],
      uptimeSeconds = json['uptimeSeconds'],
      os = json['os'] ?? '—',
      arch = json['arch'] ?? '—',
      toolchains = (json['toolchains'] as List? ?? [])
          .whereType<Json>()
          .map(WorkerToolchain.fromJson)
          .toList();

  final String id, name, status, os, arch;
  final int? diskAvailableBytes,
      diskTotalBytes,
      ramAvailableBytes,
      ramTotalBytes;
  final int? cpuCores, uptimeSeconds;
  final num? cpuLoad1m, cpuUsagePercent;
  final List<WorkerToolchain> toolchains;
}

class WorkerInfoClient {
  WorkerInfoClient(this.api);
  final Api? api;
  bool preview = false;

  Future<List<WorkerSystemInfo>> workers() async {
    final server = api;
    preview = false;
    if (server != null) {
      try {
        Json result;
        try {
          result = await server.call('workers');
        } on ApiException catch (e) {
          if (e.statusCode != 404) rethrow;
          result = await server.call('state');
        }
        return (result['workers'] as List)
            .whereType<Json>()
            .map(WorkerSystemInfo.fromJson)
            .toList();
      } on Object catch (e) {
        if (e is! ClientException && e is! TimeoutException) rethrow;
      }
    }
    preview = true;
    return [
      WorkerSystemInfo.fromJson({
        'id': 'demo',
        'name': 'Preview worker',
        'status': 'online',
        'os': 'Linux',
        'arch': 'x86_64',
        'uptimeSeconds': 192300,
        'cpuCores': 8,
        'cpuUsagePercent': 21,
        'cpuLoad1m': 1.24,
        'diskAvailableBytes': 96 << 30,
        'diskTotalBytes': 256 << 30,
        'ramAvailableBytes': 10 << 30,
        'ramTotalBytes': 16 << 30,
        'toolchains': [
          {'name': 'node', 'version': '22.14'},
          {'name': 'python', 'version': '3.12'},
          {'name': 'git', 'version': '2.48'},
          {'name': 'flutter', 'version': '3.47'},
        ],
      }),
    ];
  }
}

class WorkerInfoPanel extends StatefulWidget {
  const WorkerInfoPanel(this.client, {super.key});
  final WorkerInfoClient client;
  @override
  State<WorkerInfoPanel> createState() => _WorkerInfoPanelState();
}

class _WorkerInfoPanelState extends State<WorkerInfoPanel> {
  late Future<List<WorkerSystemInfo>> data = widget.client.workers();

  Widget capacity(String label, int? available, int? total) {
    if (available == null || total == null || total <= 0) {
      return Text('$label · —');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$label · ${formatBytes(available)} / ${formatBytes(total)} available',
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(value: (available / total).clamp(0, 1)),
      ],
    );
  }

  Widget card(WorkerSystemInfo w) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final statusColor = switch (w.status) {
      'online' => colors.tertiary,
      'busy' => colors.secondary,
      _ => colors.onSurfaceVariant,
    };
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(w.name, style: theme.textTheme.titleMedium),
                ),
                StatusPill(w.status, statusColor),
              ],
            ),
            Text(
              '${w.os} / ${w.arch} · Uptime ${w.uptimeSeconds == null ? "—" : formatUptime(w.uptimeSeconds!)}',
            ),
            capacity('Disk', w.diskAvailableBytes, w.diskTotalBytes),
            capacity('RAM', w.ramAvailableBytes, w.ramTotalBytes),
            Text(
              'CPU ${w.cpuUsagePercent ?? "—"}% · ${w.cpuCores ?? "—"} cores · Load (1m) ${w.cpuLoad1m ?? "—"}',
            ),
            if (w.toolchains.isNotEmpty)
              Wrap(
                spacing: 6,
                children: [
                  for (final tool in w.toolchains)
                    Chip(label: Text('${tool.name} ${tool.version}'.trim())),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<WorkerSystemInfo>>(
    future: data,
    builder: (context, snapshot) {
      final loading = snapshot.connectionState != ConnectionState.done;
      return OpsPanel(
        'Worker System Info',
        loading
            ? null
            : () => setState(() {
                data = widget.client.workers();
              }),
        [
          if (loading)
            const LinearProgressIndicator()
          else if (snapshot.hasError)
            const Text('Could not load workers. Refresh to retry.')
          else ...[
            if (widget.client.preview)
              const Text('Preview · Sample worker data'),
            if (snapshot.requireData.isEmpty) const Text('No workers found'),
            for (final worker in snapshot.requireData) card(worker),
          ],
        ],
      );
    },
  );
}
