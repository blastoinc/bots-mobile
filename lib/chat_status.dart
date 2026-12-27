// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'domain.dart';
import 'l10n/app_localizations.dart';
import 'theme.dart';

/// Says only what the app knows about a reply: a long wait, a handoff to
/// another bot or files on the message.
String replyProgress(AppLocalizations l10n, Message? tail, Duration waited) {
  if (waited > const Duration(seconds: 20)) return l10n.statusStillWorking;
  if (tail?.to case final name?) return l10n.statusAskingBot(name);
  if (tail != null && tail.sender == 'You' && tail.attachments.isNotEmpty) {
    return l10n.statusReadingFiles;
  }
  return l10n.statusThinking;
}

/// One short plain-language status, such as "Thinking...".
class ChatStatus extends StatefulWidget {
  const ChatStatus(this.label, {super.key});
  final String label;

  @override
  State<ChatStatus> createState() => _ChatStatusState();
}

class _ChatStatusState extends State<ChatStatus>
    with SingleTickerProviderStateMixin {
  late final pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
    lowerBound: .3,
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      pulse
        ..stop()
        ..value = 1;
    } else if (!pulse.isAnimating) {
      pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = BlastoPalette.of(context);
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: StadiumBorder(side: BorderSide(color: palette.line)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 14, 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FadeTransition(
                opacity: pulse,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.accent,
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox.square(dimension: 7),
                ),
              ),
              const SizedBox(width: 9),
              Flexible(
                child: Text(
                  widget.label,
                  style: TextStyle(color: palette.muted, fontSize: 14),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
