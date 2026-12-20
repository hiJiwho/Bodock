import 'package:bodock_kernel/bodock_kernel.dart';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../utils/responsive.dart';

import '../models/launcher_item.dart';
import '../theme/aosp_theme.dart';

/// Authentic AOSP DropTargetBar (res/layout/drop_target_bar.xml).
/// Remains invisible (alpha 0) until an item drag begins, showing
/// DeleteDropTarget ("Remove" / "Cancel") and SecondaryDropTarget ("App info").
class DropTargetBar extends StatelessWidget {
  const DropTargetBar({
    super.key,
    required this.visible,
    required this.onRemoveDrop,
    this.onAppInfoDrop,
    this.isNewDrag = false,
    this.showAppInfo = true,
    this.settings = const LauncherVisualSettings(),
    this.removeTargetKey,
    this.appInfoTargetKey,
    this.forceRemoveHovered = false,
    this.forceAppInfoHovered = false,
  });

  final bool visible;
  final ValueChanged<LauncherItem> onRemoveDrop;
  final ValueChanged<LauncherItem>? onAppInfoDrop;
  final bool isNewDrag;
  final bool showAppInfo;
  final LauncherVisualSettings settings;
  final GlobalKey? removeTargetKey;
  final GlobalKey? appInfoTargetKey;
  final bool forceRemoveHovered;
  final bool forceAppInfoHovered;

  @override
  Widget build(BuildContext context) {
    final removeLabel = isNewDrag ? '취소' : '제거';
    final hasSecondary = showAppInfo && onAppInfoDrop != null;
    final s = settings.displayScale;

    return ExcludeSemantics(
      excluding: !visible,
      child: ExcludeFocus(
        excluding: !visible,
        child: IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        duration: bodockMotionDuration(context, const Duration(milliseconds: 150)),
        opacity: visible ? 1.0 : 0.0,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(
              kMinTouchTarget,
              AospThemeTokens.dropTargetBarHeight * s,
            ),
          ),
          child: Center(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 12 * s),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DragTarget<LauncherItem>(
                  onAcceptWithDetails: (details) => onRemoveDrop(details.data),
                  builder: (context, candidateData, rejectedData) {
                    final isHovered =
                        candidateData.isNotEmpty || forceRemoveHovered;
                    return _DropTargetPill(
                      key: removeTargetKey ?? const Key('drop_target_remove'),
                      icon: Icons.close_rounded,
                      label: removeLabel,
                      isHovered: isHovered,
                      settings: settings,
                    );
                  },
                ),
                if (hasSecondary) ...[
                  SizedBox(width: 28 * s),
                  DragTarget<LauncherItem>(
                    onAcceptWithDetails: (details) =>
                        onAppInfoDrop!(details.data),
                    builder: (context, candidateData, rejectedData) {
                      final isHovered =
                          candidateData.isNotEmpty || forceAppInfoHovered;
                      return _DropTargetPill(
                        key: appInfoTargetKey ??
                            const Key('drop_target_app_info'),
                        icon: Icons.info_outline_rounded,
                        label: '앱 정보',
                        isHovered: isHovered,
                        settings: settings,
                      );
                    },
                  ),
                ],
              ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
      ),
    );
  }
}

class _DropTargetPill extends StatelessWidget {
  const _DropTargetPill({
    super.key,
    required this.icon,
    required this.label,
    required this.isHovered,
    required this.settings,
  });

  final IconData icon;
  final String label;
  final bool isHovered;
  final LauncherVisualSettings settings;

  @override
  Widget build(BuildContext context) {
    final hoverBg = settings.dropTargetHoverBg;
    final hoverFg = settings.dropTargetHoverText;
    final s = settings.displayScale;

    return AnimatedContainer(
      duration: bodockMotionDuration(context, const Duration(milliseconds: 140)),
      constraints: const BoxConstraints(minHeight: kMinTouchTarget),
      padding: EdgeInsets.symmetric(horizontal: 16 * s, vertical: 10 * s),
      decoration: BoxDecoration(
        color: isHovered ? hoverBg : Colors.black.withValues(alpha: 0.42),
        borderRadius:
            BorderRadius.circular(AospThemeTokens.dropTargetCornerRadius * s),
        border: Border.all(
          color: isHovered ? hoverBg : Colors.white.withValues(alpha: 0.92),
          width: 2 * s,
        ),
        boxShadow: isHovered
            ? const [
                BoxShadow(
                  color: Colors.black38,
                  blurRadius: 10,
                  offset: Offset(0, 3),
                ),
              ]
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 20 * s,
            color: isHovered ? hoverFg : Colors.white,
          ),
          SizedBox(width: 8 * s),
          Text(
            label,
            style: TextStyle(
              color: isHovered ? hoverFg : Colors.white,
              fontSize: 16 * s,
              fontWeight: FontWeight.w500,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}
