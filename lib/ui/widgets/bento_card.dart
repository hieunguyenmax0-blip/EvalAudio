import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/material.dart';

/// Core Bento Grid container with Tactile Dark Hardware styling.
class BentoCard extends StatelessWidget {
  const BentoCard({
    super.key,
    required this.child,
    this.label,
    this.trailing,
    this.padding = const EdgeInsets.all(18),
    this.isActive = false,
  });

  final Widget child;
  final String? label;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      decoration: BoxDecoration(
        color: EvalColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isActive ? EvalColors.accent.withAlpha(115) : EvalColors.border,
          width: 1,
        ),
      ),
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (label != null || trailing != null) ...[
            Row(
              children: [
                if (label != null)
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isActive
                                ? EvalColors.accent
                                : EvalColors.textMuted,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            label!.toUpperCase(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: EvalTheme.monoStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: EvalColors.textSecondary,
                              letterSpacing: 1.6,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  const Spacer(),
                if (label != null && trailing != null) const SizedBox(width: 8),
                ?trailing,
              ],
            ),
            const SizedBox(height: 14),
          ],
          child,
        ],
      ),
    );
  }
}
