import 'package:flutter/material.dart';

import '../theme/bodock_accessibility_theme.dart';
import '../theme/bodock_design_system.dart';

/// Unified desktop-style custom titlebar shared across Bo-dock windows,
/// sub-windows, integrated modules, and Web popups.
///
/// Renders ONLY window-level controls: Maximize/Restore and Close (never a
/// Minimize button). Keeps a distinct drag region on the left/center and a
/// control button cluster on the right.
class BodockCustomTitleBar extends StatelessWidget {
  const BodockCustomTitleBar({
    super.key,
    required this.title,
    this.subtitle,
    this.badge,
    this.leading,
    this.actions = const <Widget>[],
    this.isMaximized = false,
    this.onToggleMaximize,
    this.onClose,
    this.showMaximize = true,
    this.showClose = true,
    this.height = 40,
    this.onDragStart,
    this.onDoubleTapTitle,
  });

  final String title;
  final String? subtitle;
  final Widget? badge;
  final Widget? leading;
  final List<Widget> actions;
  final bool isMaximized;
  final VoidCallback? onToggleMaximize;
  final VoidCallback? onClose;
  final bool showMaximize;
  final bool showClose;
  final double height;
  final VoidCallback? onDragStart;
  final VoidCallback? onDoubleTapTitle;

  static const Color closeHoverColor = Color(0xFFE81123);

  @override
  Widget build(BuildContext context) {
    final effectiveDoubleTap =
        onDoubleTapTitle ?? (showMaximize ? onToggleMaximize : null);
    final subtitleText = subtitle?.trim() ?? '';
    final hasSubtitle = subtitleText.isNotEmpty;
    final dragStart = onDragStart;
    final leadingWidget = leading;
    final badgeWidget = badge;

    return Material(
      color: BodockSurfaceTokens.surface,
      child: Container(
        key: const Key('bodock_titlebar'),
        height: height,
        decoration: const BoxDecoration(
          color: BodockSurfaceTokens.surface,
          border: Border(
            bottom: BorderSide(color: BodockSurfaceTokens.outline),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Drag / title region (left + center)
            Expanded(
              child: GestureDetector(
                key: const Key('bodock_titlebar_drag_region'),
                behavior: HitTestBehavior.opaque,
                onPanStart: dragStart != null ? (_) => dragStart() : null,
                onDoubleTap: effectiveDoubleTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (leadingWidget != null) ...[
                        leadingWidget,
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: BodockSurfaceTokens.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                height: 1.2,
                              ),
                            ),
                            if (hasSubtitle)
                              Text(
                                subtitleText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: BodockSurfaceTokens.textSecondary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w400,
                                  height: 1.15,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (badgeWidget != null) ...[
                        const SizedBox(width: 8),
                        badgeWidget,
                      ],
                    ],
                  ),
                ),
              ),
            ),
            // Actions & window controls region (right)
            if (actions.isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: actions,
              ),
            if (showMaximize)
              _BodockTitleBarButton(
                buttonKey: const Key('bodock_titlebar_maximize'),
                tooltip: isMaximized ? '복원' : '최대화',
                icon: isMaximized
                    ? Icons.filter_none_rounded
                    : Icons.crop_square_rounded,
                hoverBackgroundColor: BodockSurfaceTokens.accentSoft,
                hoverIconColor: BodockSurfaceTokens.textPrimary,
                height: height,
                onPressed: onToggleMaximize,
              ),
            if (showClose)
              _BodockTitleBarButton(
                buttonKey: const Key('bodock_titlebar_close'),
                tooltip: '닫기 (Esc)',
                icon: Icons.close_rounded,
                hoverBackgroundColor: closeHoverColor,
                hoverIconColor: Colors.white,
                height: height,
                onPressed: onClose,
              ),
          ],
        ),
      ),
    );
  }
}

class _BodockTitleBarButton extends StatefulWidget {
  const _BodockTitleBarButton({
    required this.buttonKey,
    required this.tooltip,
    required this.icon,
    required this.hoverBackgroundColor,
    required this.hoverIconColor,
    required this.height,
    required this.onPressed,
  });

  final Key buttonKey;
  final String tooltip;
  final IconData icon;
  final Color hoverBackgroundColor;
  final Color hoverIconColor;
  final double height;
  final VoidCallback? onPressed;

  @override
  State<_BodockTitleBarButton> createState() => _BodockTitleBarButtonState();
}

class _BodockTitleBarButtonState extends State<_BodockTitleBarButton> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final active = _hovered || _focused;
    final bgColor =
        active ? widget.hoverBackgroundColor : Colors.transparent;
    final iconColor =
        active ? widget.hoverIconColor : BodockSurfaceTokens.textPrimary;

    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        label: widget.tooltip,
        button: true,
        enabled: widget.onPressed != null,
        child: FocusableActionDetector(
          enabled: widget.onPressed != null,
          onShowFocusHighlight: (v) => setState(() => _focused = v),
          mouseCursor: widget.onPressed != null
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onPressed?.call();
                return null;
              },
            ),
          },
          child: MouseRegion(
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              key: widget.buttonKey,
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed,
              child: AnimatedContainer(
                duration: bodockMotionDuration(
                  context,
                  const Duration(milliseconds: 100),
                ),
                width: 52,
                height: widget.height,
                decoration: BoxDecoration(
                  color: bgColor,
                  border: _focused
                      ? Border.all(color: BodockColors.cyan, width: 2.0)
                      : null,
                ),
                alignment: Alignment.center,
                child: Icon(
                  widget.icon,
                  size: 16,
                  color: iconColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
