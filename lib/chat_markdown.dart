import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'theme.dart';

/// Renders a bot or system reply as Markdown. Works offline with no extra packages.
class ChatMarkdown extends StatefulWidget {
  const ChatMarkdown(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;

  @override
  State<ChatMarkdown> createState() => _ChatMarkdownState();
}

class _ChatMarkdownState extends State<ChatMarkdown> {
  final _taps = <TapGestureRecognizer>[];
  late List<MdBlock> _blocks = parseMarkdown(widget.text);

  @override
  void didUpdateWidget(ChatMarkdown old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _blocks = parseMarkdown(widget.text);
  }

  @override
  void dispose() {
    for (final tap in _taps) {
      tap.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    for (final tap in _taps) {
      tap.dispose();
    }
    _taps.clear();
    final style = widget.style ?? DefaultTextStyle.of(context).style;
    final palette = BlastoPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [for (final block in _blocks) _block(block, style, palette)],
    );
  }

  Widget _block(MdBlock block, TextStyle style, BlastoPalette palette) {
    switch (block) {
      case MdHeading(:final level, :final text):
        final size = switch (level) {
          1 => (style.fontSize ?? 16) * 1.35,
          2 => (style.fontSize ?? 16) * 1.2,
          3 => (style.fontSize ?? 16) * 1.08,
          _ => style.fontSize ?? 16,
        };
        return _rich(
          text,
          style.copyWith(
            fontSize: size,
            fontWeight: FontWeight.w600,
            height: 1.35,
          ),
        );
      case MdParagraph(:final text):
        return _rich(text, style);
      case MdList(:final ordered, :final start, :final items):
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            for (var i = 0; i < items.length; i++)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 28,
                    child: Text(ordered ? '${start + i}.' : '•', style: style),
                  ),
                  Expanded(child: _rich(items[i], style)),
                ],
              ),
          ],
        );
      case MdQuote(:final blocks):
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: palette.lineStrong, width: 3),
            ),
          ),
          child: DefaultTextStyle(
            style: style.copyWith(color: palette.muted),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                for (final inner in blocks)
                  _block(inner, style.copyWith(color: palette.muted), palette),
              ],
            ),
          ),
        );
      case MdTable(:final headers, :final rows):
        Widget cell(String text, {bool header = false}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: _rich(
            text,
            header ? style.copyWith(fontWeight: FontWeight.w600) : style,
          ),
        );
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            border: TableBorder.all(color: palette.line),
            children: [
              TableRow(
                decoration: BoxDecoration(color: palette.alt),
                children: [for (final header in headers) cell(header, header: true)],
              ),
              for (final row in rows)
                TableRow(children: [for (final value in row) cell(value)]),
            ],
          ),
        );
      case MdCode(:final text):
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: palette.alt,
            border: Border.all(color: palette.line),
            borderRadius: BorderRadius.circular(10),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text(
              text,
              style: style.copyWith(
                fontFamily: fontCode,
                fontFamilyFallback: const ['monospace'],
                fontSize: (style.fontSize ?? 16) * 0.875,
                height: 1.55,
              ),
            ),
          ),
        );
    }
  }

  Widget _rich(String text, TextStyle style) {
    if (!_marked(text)) return Text(text, style: style);
    return Text.rich(TextSpan(children: _inline(text, style)), style: style);
  }

  List<InlineSpan> _inline(String text, TextStyle style) {
    final spans = <InlineSpan>[];
    final codeStyle = style.copyWith(
      fontFamily: fontCode,
      fontFamilyFallback: const ['monospace'],
      fontSize: (style.fontSize ?? 16) * 0.875,
      backgroundColor: BlastoPalette.of(context).alt,
    );
    var i = 0;
    while (i < text.length) {
      if (text.startsWith('`', i)) {
        final end = text.indexOf('`', i + 1);
        if (end > i) {
          spans.add(
            TextSpan(text: text.substring(i + 1, end), style: codeStyle),
          );
          i = end + 1;
          continue;
        }
      }
      final link = _linkAt(text, i);
      if (link != null) {
        spans.add(_linkSpan(link.label, link.url, style));
        i = link.end;
        continue;
      }
      if (text.startsWith('**', i) ||
          (text.startsWith('__', i) && _canOpen(text, i))) {
        final mark = text.substring(i, i + 2);
        final end = text.indexOf(mark, i + 2);
        if (end > i && (mark == '**' || _canClose(text, end, 2))) {
          spans.add(
            TextSpan(
              children: _inline(text.substring(i + 2, end), style),
              style: style.copyWith(fontWeight: FontWeight.w600),
            ),
          );
          i = end + 2;
          continue;
        }
      }
      if (text.startsWith('~~', i)) {
        final end = text.indexOf('~~', i + 2);
        if (end > i) {
          spans.add(
            TextSpan(
              children: _inline(text.substring(i + 2, end), style),
              style: style.copyWith(decoration: TextDecoration.lineThrough),
            ),
          );
          i = end + 2;
          continue;
        }
      }
      if ((text[i] == '*' || text[i] == '_') &&
          (i + 1 >= text.length || text[i + 1] != text[i]) &&
          (text[i] == '*' || _canOpen(text, i))) {
        final mark = text[i];
        final end = text.indexOf(mark, i + 1);
        if (end > i &&
            (end + 1 >= text.length || text[end + 1] != mark) &&
            (mark == '*' || _canClose(text, end, 1))) {
          spans.add(
            TextSpan(
              children: _inline(text.substring(i + 1, end), style),
              style: style.copyWith(fontStyle: FontStyle.italic),
            ),
          );
          i = end + 1;
          continue;
        }
      }
      final next = _nextMark(text, i + 1);
      spans.add(TextSpan(text: text.substring(i, next)));
      i = next;
    }
    return spans;
  }

  InlineSpan _linkSpan(String label, String url, TextStyle style) {
    final tap = TapGestureRecognizer()
      ..onTap = () {
        final uri = Uri.tryParse(url);
        if (uri != null) {
          launchUrl(uri, mode: LaunchMode.externalApplication);
        }
      };
    _taps.add(tap);
    return TextSpan(
      text: label,
      style: style.copyWith(
        color: BlastoPalette.of(context).accentText,
        decoration: TextDecoration.underline,
      ),
      recognizer: tap,
    );
  }
}

class _LinkMatch {
  const _LinkMatch(this.label, this.url, this.end);
  final String label, url;
  final int end;
}

_LinkMatch? _linkAt(String text, int i) {
  if (text[i] == '[') {
    final close = text.indexOf(']', i + 1);
    if (close > i && close + 1 < text.length && text[close + 1] == '(') {
      final end = _destinationEnd(text, close + 1);
      if (end > close) {
        final url = _safeUrl(text.substring(close + 2, end).trim());
        if (url != null) {
          return _LinkMatch(text.substring(i + 1, close), url, end + 1);
        }
      }
    }
  }
  final bare = RegExp(r'https?://[^\s<>\[\]`"]+').matchAsPrefix(text, i);
  if (bare != null) {
    var url = bare[0]!;
    while (url.isNotEmpty && '?!.,:;*_~\'`)'.contains(url[url.length - 1])) {
      url = url.substring(0, url.length - 1);
    }
    final safe = _safeUrl(url);
    if (safe != null) return _LinkMatch(safe, safe, i + safe.length);
  }
  return null;
}

int _destinationEnd(String text, int open) {
  var depth = 0;
  for (var i = open; i < text.length; i++) {
    if (text[i] == '\\' && i + 1 < text.length) {
      i++;
      continue;
    }
    if (text[i] == '(') depth++;
    if (text[i] == ')') {
      depth--;
      if (depth == 0) return i;
    }
  }
  return -1;
}

bool _wordChar(String text, int i) =>
    i >= 0 &&
    i < text.length &&
    RegExp(r'[\p{L}\p{N}_]', unicode: true).hasMatch(text[i]);

bool _canOpen(String text, int i) => !_wordChar(text, i - 1);

bool _canClose(String text, int i, int size) => !_wordChar(text, i + size);

String? _safeUrl(String url) {
  if (RegExp(r'[\x00-\x1f\x7f\\]').hasMatch(url)) return null;
  if (!RegExp(
    r'^(https?:\/\/[^\/]|mailto:)',
    caseSensitive: false,
  ).hasMatch(url)) {
    return null;
  }
  return url.replaceAll(' ', '%20');
}

bool _marked(String text) =>
    text.contains('`') ||
    text.contains('[') ||
    text.contains('*') ||
    text.contains('_') ||
    text.contains('~') ||
    RegExp(r'https?://', caseSensitive: false).hasMatch(text);

int _nextMark(String text, int from) {
  for (var i = from; i < text.length; i++) {
    final c = text[i];
    if (c == '`' || c == '[' || c == '*' || c == '_' || c == '~') return i;
    if ((c == 'h' || c == 'H') && text.startsWith(RegExp('https?://'), i)) {
      return i;
    }
  }
  return text.length;
}

sealed class MdBlock {}

class MdHeading extends MdBlock {
  MdHeading(this.level, this.text);
  final int level;
  final String text;
}

class MdParagraph extends MdBlock {
  MdParagraph(this.text);
  final String text;
}

class MdList extends MdBlock {
  MdList(this.ordered, this.items, [this.start = 1]);
  final bool ordered;
  final List<String> items;
  final int start;
}

class MdCode extends MdBlock {
  MdCode(this.text);
  final String text;
}

class MdQuote extends MdBlock {
  MdQuote(this.blocks);
  final List<MdBlock> blocks;
}

class MdTable extends MdBlock {
  MdTable(this.headers, this.rows);
  final List<String> headers;
  final List<List<String>> rows;
}

final _heading = RegExp(r'^ {0,3}(#{1,6})(?:\s+|$)(.*)$');
final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})(.*)$');
final _ul = RegExp(r'^ {0,3}[-*+]\s+(.*)$');
final _ol = RegExp(r'^ {0,3}\d{1,9}[.)]\s+(.*)$');
final _quote = RegExp(r'^ {0,3}> ?');

/// Splits Markdown into the blocks the chat view draws.
List<MdBlock> parseMarkdown(String source) {
  final lines = source
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  final blocks = <MdBlock>[];
  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    if (line.trim().isEmpty) {
      i++;
      continue;
    }
    final fence = _fence.firstMatch(line);
    if (fence != null) {
      final mark = fence[1]!;
      final close = RegExp(
        '^ {0,3}${RegExp.escape(mark[0])}{${mark.length},}\\s*\$',
      );
      final code = <String>[];
      for (i++; i < lines.length && !close.hasMatch(lines[i]); i++) {
        code.add(lines[i]);
      }
      if (i < lines.length) i++;
      blocks.add(MdCode(code.join('\n')));
      continue;
    }
    final heading = _heading.firstMatch(line);
    if (heading != null) {
      blocks.add(
        MdHeading(
          heading[1]!.length,
          heading[2]!.trim().replaceFirst(RegExp(r'(^|\s)#+$'), '').trim(),
        ),
      );
      i++;
      continue;
    }
    if (_quote.hasMatch(line)) {
      final quoted = <String>[];
      while (i < lines.length && _quote.hasMatch(lines[i])) {
        quoted.add(lines[i].replaceFirst(_quote, ''));
        i++;
      }
      blocks.add(MdQuote(parseMarkdown(quoted.join('\n'))));
      continue;
    }
    final table = _tableAt(lines, i);
    if (table != null) {
      blocks.add(table.block);
      i = table.next;
      continue;
    }
    final unordered = _ul.firstMatch(line);
    final ordered = _ol.firstMatch(line);
    if (unordered != null || ordered != null) {
      final items = <String>[];
      final isOrdered = ordered != null;
      final start = ordered == null
          ? 1
          : int.parse(RegExp(r'\d+').firstMatch(ordered[0]!)![0]!);
      while (i < lines.length) {
        final item = isOrdered
            ? _ol.firstMatch(lines[i])
            : _ul.firstMatch(lines[i]);
        if (item == null) break;
        items.add(item[1]!);
        i++;
      }
      blocks.add(MdList(isOrdered, items, start));
      continue;
    }
    final paragraph = <String>[line.trim()];
    i++;
    while (i < lines.length &&
        lines[i].trim().isNotEmpty &&
        _heading.firstMatch(lines[i]) == null &&
        _fence.firstMatch(lines[i]) == null &&
        _ul.firstMatch(lines[i]) == null &&
        _ol.firstMatch(lines[i]) == null &&
        !_quote.hasMatch(lines[i]) &&
        _tableAt(lines, i) == null) {
      paragraph.add(lines[i].trim());
      i++;
    }
    blocks.add(MdParagraph(paragraph.join('\n')));
  }
  return blocks;
}

List<String> _cells(String line) {
  final row = line.trim();
  final parts = <String>[''];
  for (var i = 0; i < row.length; i++) {
    if (row[i] == '\\' && i + 1 < row.length && row[i + 1] == '|') {
      parts[parts.length - 1] += '|';
      i++;
    } else if (row[i] == '|') {
      parts.add('');
    } else {
      parts[parts.length - 1] += row[i];
    }
  }
  if (row.startsWith('|')) parts.removeAt(0);
  if (parts.isNotEmpty && parts.last.trim().isEmpty) parts.removeLast();
  return [for (final part in parts) part.trim()];
}

({MdTable block, int next})? _tableAt(List<String> lines, int i) {
  if (i + 1 >= lines.length || !lines[i].contains('|')) return null;
  final marks = _cells(lines[i + 1]);
  final headers = _cells(lines[i]);
  if (marks.isEmpty ||
      headers.length != marks.length ||
      !marks.every((mark) => RegExp(r'^:?-+:?$').hasMatch(mark))) {
    return null;
  }
  final rows = <List<String>>[];
  var next = i + 2;
  while (next < lines.length &&
      lines[next].contains('|') &&
      lines[next].trim().isNotEmpty) {
    final row = _cells(lines[next]);
    rows.add([
      for (var c = 0; c < headers.length; c++) c < row.length ? row[c] : '',
    ]);
    next++;
  }
  return (block: MdTable(headers, rows), next: next);
}
