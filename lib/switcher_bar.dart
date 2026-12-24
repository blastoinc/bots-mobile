// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'app_switcher.dart';
import 'localization.dart';
import 'theme.dart';

class _BrandIcon extends StatelessWidget {
  const _BrandIcon(this.id);
  final String id;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(5.25),
      border: Theme.of(context).brightness == Brightness.dark
          ? Border.all(color: BlastoPalette.night.muted.withValues(alpha: 0.70))
          : null,
    ),
    child: Image.asset(
      'assets/repo-icons/$id-512.png',
      width: 24,
      height: 24,
      excludeFromSemantics: true,
    ),
  );
}

class SwitcherBar extends StatelessWidget implements PreferredSizeWidget {
  const SwitcherBar(this.controller, {super.key});
  final SwitcherController controller;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    final palette = BlastoPalette.of(context);
    return AppBar(
      automaticallyImplyLeading: false,
      centerTitle: false,
      titleSpacing: 4,
      toolbarHeight: 56,
      scrolledUnderElevation: 0,
      backgroundColor: palette.surface,
      foregroundColor: palette.ink,
      shape: Border(bottom: BorderSide(color: palette.line)),
      title: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final enabled = controller.apps.length > 1;
          final mark = Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              const _BrandIcon('bots'),
              Flexible(
                child: Text(
                  context.l10n.appTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.ink,
                    fontFamily: 'Inter',
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (enabled)
                Icon(Icons.expand_more, size: 16, color: palette.muted),
            ],
          );
          const inset = EdgeInsets.only(left: 8, right: 12);
          if (!enabled) {
            return Padding(padding: inset, child: mark);
          }
          return Semantics(
            label: context.l10n.switcher_aria_label,
            button: true,
            child: TextButton(
              style: _style(context, inset, 48, const StadiumBorder()),
              onPressed: () => _show(context),
              child: mark,
            ),
          );
        },
      ),
    );
  }

  ButtonStyle _style(
    BuildContext context,
    EdgeInsets padding,
    double height,
    OutlinedBorder shape,
  ) {
    final colors = Theme.of(context).colorScheme;
    return TextButton.styleFrom(
      minimumSize: Size(touchTarget, height),
      visualDensity: VisualDensity.standard,
      padding: padding,
      shape: shape,
      foregroundColor: colors.onSurface,
    ).copyWith(
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed)) {
          return colors.onSurface.withValues(alpha: .1);
        }
        return null;
      }),
      side: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? BorderSide(width: 2, color: colors.primary)
            : BorderSide.none,
      ),
    );
  }

  Future<void> _show(BuildContext context) async {
    if (controller.apps.length <= 1) {
      return;
    }
    final palette = BlastoPalette.of(context);
    final target = await showModalBottomSheet<SwitcherApp>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: false,
      barrierLabel: context.l10n.switcher_close,
      barrierColor: palette.ink.withValues(alpha: palette.dark ? 0.56 : 0.40),
      backgroundColor: palette.raised,
      constraints: const BoxConstraints(maxWidth: 480),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(radiusSheet)),
      ),
      sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : const AnimationStyle(duration: Duration(milliseconds: 240)),
      builder: (context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          if (controller.apps.length <= 1) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted &&
                  ModalRoute.of(context)?.isCurrent == true) {
                Navigator.pop(context);
              }
            });
            return const SizedBox.shrink();
          }
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              8,
              12,
              8,
              16 + MediaQuery.viewPaddingOf(context).bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 32,
                    height: 4,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      color: palette.muted,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Semantics(
                    header: true,
                    child: Text(
                      context.l10n.switcher_sheet_title,
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                for (final app in controller.apps) _row(context, app),
              ],
            ),
          );
        },
      ),
    );
    if (target == null || !context.mounted) {
      return;
    }
    final opened = await controller.open(target);
    if (!opened && context.mounted && controller.apps.length > 1) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.switcher_error)));
    }
  }

  Widget _row(BuildContext context, SwitcherApp app) {
    final current = app.id == 'bots';
    final palette = BlastoPalette.of(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusInput),
    );
    return Semantics(
      selected: current,
      hint: current ? context.l10n.switcher_current_badge : null,
      child: Material(
        color: current ? palette.accentSoft : Colors.transparent,
        shape: shape,
        child: TextButton(
          style: _style(
            context,
            const EdgeInsets.symmetric(horizontal: 16),
            56,
            shape,
          ),
          onPressed: () => Navigator.pop(context, current ? null : app),
          child: Row(
            spacing: 12,
            children: [
              _BrandIcon(app.id),
              Expanded(
                child: Text(
                  app.name,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 16,
                    fontWeight: current ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (current) Icon(Icons.check, size: 20, color: palette.accent),
            ],
          ),
        ),
      ),
    );
  }
}
