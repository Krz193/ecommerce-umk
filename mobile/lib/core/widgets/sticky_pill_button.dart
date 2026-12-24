import 'package:flutter/material.dart';
import 'package:mobile/core/theme/app_colors.dart';

/// Full-width pill CTA anchored at the bottom of a form or action screen.
///
/// Place it as the last child of a `Column` above the scrollable body so it
/// tracks the software keyboard frame-by-frame. Automatically compacts its
/// height, font size, and shows [compactIcon] when the keyboard is open.
class StickyPillButton extends StatefulWidget {
  final String label;
  final VoidCallback? onPressed;
  final String? helperText;
  final bool isLoading;
  final IconData? compactIcon;
  final Color? backgroundColor;
  final Color foregroundColor;

  const StickyPillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.helperText,
    this.isLoading = false,
    this.compactIcon,
    this.backgroundColor,
    this.foregroundColor = Colors.white,
  });

  @override
  State<StickyPillButton> createState() => _StickyPillButtonState();
}

class _StickyPillButtonState extends State<StickyPillButton>
    with WidgetsBindingObserver {
  bool _platformKeyboardOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _platformKeyboardOpen = View.of(context).viewInsets.bottom > 0;
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final nextOpen = View.of(context).viewInsets.bottom > 0;
    if (nextOpen != _platformKeyboardOpen) {
      setState(() => _platformKeyboardOpen = nextOpen);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isKeyboardOpen =
        _platformKeyboardOpen || MediaQuery.viewInsetsOf(context).bottom > 0;
    final bottomSafe = isKeyboardOpen
        ? 8.0
        : (MediaQuery.paddingOf(context).bottom > 0
              ? MediaQuery.paddingOf(context).bottom + 8.0
              : 16.0);
    final isEnabled = widget.onPressed != null && !widget.isLoading;
    final effectiveBg = isEnabled
        ? (widget.backgroundColor ?? AppColors.ctaDark)
        : const Color(0xFFE5E7EB);
    final effectiveFg = isEnabled
        ? widget.foregroundColor
        : AppColors.textMuted;

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColors.background.withValues(alpha: 0.0),
            AppColors.background.withValues(alpha: 0.94),
            AppColors.background,
          ],
          stops: const [0.0, 0.28, 1.0],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          isKeyboardOpen ? 8 : 12,
          16,
          bottomSafe,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: (widget.helperText != null &&
                      widget.helperText!.isNotEmpty &&
                      !isKeyboardOpen)
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        widget.helperText!,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              height: isKeyboardOpen ? 42 : 50,
              decoration: BoxDecoration(
                color: effectiveBg,
                borderRadius: BorderRadius.circular(999),
                boxShadow: isEnabled
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.14),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ]
                    : const [],
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(999),
                child: InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: isEnabled ? widget.onPressed : null,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: widget.isLoading
                          ? SizedBox(
                              width: isKeyboardOpen ? 16 : 20,
                              height: isKeyboardOpen ? 16 : 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: effectiveFg,
                              ),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: AnimatedDefaultTextStyle(
                                    duration: const Duration(milliseconds: 180),
                                    curve: Curves.easeOutCubic,
                                    style: TextStyle(
                                      fontSize: isKeyboardOpen ? 12.5 : 14,
                                      fontWeight: FontWeight.w700,
                                      color: effectiveFg,
                                    ),
                                    child: Text(
                                      widget.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 180),
                                  transitionBuilder: (child, anim) =>
                                      FadeTransition(
                                        opacity: anim,
                                        child: SizeTransition(
                                          axis: Axis.horizontal,
                                          sizeFactor: anim,
                                          child: child,
                                        ),
                                      ),
                                  child: (isKeyboardOpen &&
                                          widget.compactIcon != null)
                                      ? Padding(
                                          key: const ValueKey('compact_icon'),
                                          padding: const EdgeInsets.only(
                                            left: 6,
                                          ),
                                          child: Align(
                                            alignment: Alignment.center,
                                            widthFactor: 1,
                                            child: Icon(
                                              widget.compactIcon,
                                              size: 16,
                                              color: effectiveFg,
                                            ),
                                          ),
                                        )
                                      : const SizedBox.shrink(
                                          key: ValueKey('no_icon'),
                                        ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
