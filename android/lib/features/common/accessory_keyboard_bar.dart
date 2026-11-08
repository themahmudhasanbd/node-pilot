import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';

/// Floating / Docked keyboard accessory bar that sits directly on top of the
/// Android soft keyboard or at the bottom of the screen.
/// Designed for both Termux-style Persistent Terminal and VNC Cloud Desktop.
class AccessoryKeyboardBar extends StatefulWidget {
  const AccessoryKeyboardBar({
    super.key,
    required this.onSendText,
    required this.onSendSpecial,
    required this.onSendCtrl,
    required this.onSendFunctionKey,
    required this.onPaste,
    this.ctrlActive = false,
    this.altActive = false,
    this.shiftActive = false,
    this.onToggleCtrl,
    this.onToggleAlt,
    this.onToggleShift,
    this.onToggleKeyboard,
    this.showFnRow = false,
    this.onToggleFnRow,
    this.selectModeActive = false,
    this.onToggleSelectMode,
  });

  final ValueChanged<String> onSendText;
  final ValueChanged<String> onSendSpecial;
  final ValueChanged<String> onSendCtrl;
  final ValueChanged<int> onSendFunctionKey;
  final VoidCallback onPaste;

  final bool ctrlActive;
  final bool altActive;
  final bool shiftActive;
  final VoidCallback? onToggleCtrl;
  final VoidCallback? onToggleAlt;
  final VoidCallback? onToggleShift;
  final VoidCallback? onToggleKeyboard;

  final bool showFnRow;
  final VoidCallback? onToggleFnRow;
  final bool selectModeActive;
  final VoidCallback? onToggleSelectMode;

  @override
  State<AccessoryKeyboardBar> createState() => _AccessoryKeyboardBarState();
}

class _AccessoryKeyboardBarState extends State<AccessoryKeyboardBar> {
  bool _localShowFn = false;

  bool get _effectiveShowFn => widget.onToggleFnRow != null ? widget.showFnRow : _localShowFn;

  void _toggleFn() {
    if (widget.onToggleFnRow != null) {
      widget.onToggleFnRow!();
    } else {
      setState(() => _localShowFn = !_localShowFn);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0A0F1D).withValues(alpha: 0.96),
        border: const Border(
          top: BorderSide(color: Color(0xFF1E293B), width: 1),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 8,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── Secondary F1-F12 Row (Collapsible) ──
            if (_effectiveShowFn)
              Container(
                height: 38,
                decoration: const BoxDecoration(
                  color: Color(0xFF0F172A),
                  border: Border(
                    bottom: BorderSide(color: Color(0xFF1E293B), width: 0.5),
                  ),
                ),
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  children: List.generate(12, (index) {
                    final fNum = index + 1;
                    return _KeyBtn(
                      label: 'F$fNum',
                      width: 44,
                      onTap: () => widget.onSendFunctionKey(fNum),
                      highlight: fNum == 1 || fNum == 5 || fNum == 10,
                    );
                  }),
                ),
              ),

            // ── Primary Accessory Row ──
            SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                children: [
                  // Toggle Fn keys row
                  _KeyToggleBtn(
                    label: 'Fn',
                    active: _effectiveShowFn,
                    onTap: _toggleFn,
                    icon: LucideIcons.layers,
                  ),

                  const _VDivider(),

                  // Modifiers
                  _KeyToggleBtn(
                    label: 'CTRL',
                    active: widget.ctrlActive,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      widget.onToggleCtrl?.call();
                    },
                  ),
                  _KeyToggleBtn(
                    label: 'ALT',
                    active: widget.altActive,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      widget.onToggleAlt?.call();
                    },
                  ),
                  _KeyToggleBtn(
                    label: 'SHIFT',
                    active: widget.shiftActive,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      widget.onToggleShift?.call();
                    },
                  ),

                  const _VDivider(),

                  // Essential Navigation & Control
                  _KeyBtn(label: 'ESC', onTap: () => widget.onSendSpecial('\x1b')),
                  _KeyBtn(label: 'TAB', onTap: () => widget.onSendSpecial('\t')),
                  _KeyBtn(
                    label: 'ENTER',
                    highlight: true,
                    onTap: () => widget.onSendSpecial('\r'),
                  ),
                  _KeyBtn(
                    label: 'BKSP',
                    onTap: () => widget.onSendSpecial('\x7f'),
                  ),
                  _KeyBtn(label: 'SPC', onTap: () => widget.onSendText(' ')),
                  _KeyIconBtn(
                    icon: LucideIcons.arrowUp,
                    onTap: () => widget.onSendSpecial('\x1b[A'),
                  ),
                  _KeyIconBtn(
                    icon: LucideIcons.arrowDown,
                    onTap: () => widget.onSendSpecial('\x1b[B'),
                  ),
                  _KeyIconBtn(
                    icon: LucideIcons.arrowLeft,
                    onTap: () => widget.onSendSpecial('\x1b[D'),
                  ),
                  _KeyIconBtn(
                    icon: LucideIcons.arrowRight,
                    onTap: () => widget.onSendSpecial('\x1b[C'),
                  ),

                  const _VDivider(),

                  // Developer symbols
                  _KeyBtn(label: '/', onTap: () => widget.onSendText('/')),
                  _KeyBtn(label: '-', onTap: () => widget.onSendText('-')),
                  _KeyBtn(label: '~', onTap: () => widget.onSendText('~')),
                  _KeyBtn(label: '|', onTap: () => widget.onSendText('|')),
                  _KeyBtn(label: '\\', onTap: () => widget.onSendText('\\')),
                  _KeyBtn(label: '`', onTap: () => widget.onSendText('`')),
                  _KeyBtn(label: '\$', onTap: () => widget.onSendText('\$')),
                  _KeyBtn(label: '&', onTap: () => widget.onSendText('&')),
                  _KeyBtn(label: ';', onTap: () => widget.onSendText(';')),
                  _KeyBtn(label: ':', onTap: () => widget.onSendText(':')),
                  _KeyBtn(label: '"', onTap: () => widget.onSendText('"')),
                  _KeyBtn(label: '\'', onTap: () => widget.onSendText('\'')),
                  _KeyBtn(label: '_', onTap: () => widget.onSendText('_')),
                  _KeyBtn(label: '=', onTap: () => widget.onSendText('=')),
                  _KeyBtn(label: '+', onTap: () => widget.onSendText('+')),

                  const _VDivider(),

                  // Quick Terminal Signals
                  _KeyBtn(label: 'Ctrl+C', onTap: () => widget.onSendCtrl('c')),
                  _KeyBtn(label: 'Ctrl+D', onTap: () => widget.onSendCtrl('d')),
                  _KeyBtn(label: 'Ctrl+Z', onTap: () => widget.onSendCtrl('z')),
                  _KeyBtn(label: 'Ctrl+L', onTap: () => widget.onSendCtrl('l')),

                  const _VDivider(),

                  // Actions
                  _KeyBtn(label: 'HOME', onTap: () => widget.onSendSpecial('\x1b[H')),
                  _KeyBtn(label: 'END', onTap: () => widget.onSendSpecial('\x1b[F')),
                  _KeyBtn(label: 'PGUP', onTap: () => widget.onSendSpecial('\x1b[5~')),
                  _KeyBtn(label: 'PGDN', onTap: () => widget.onSendSpecial('\x1b[6~')),
                  _KeyBtn(label: 'DEL', onTap: () => widget.onSendSpecial('\x1b[3~')),

                  const _VDivider(),

                  // Text Selection Mode Toggle
                  if (widget.onToggleSelectMode != null) ...[
                    _KeyToggleBtn(
                      label: 'SEL',
                      active: widget.selectModeActive,
                      icon: LucideIcons.mousePointerClick,
                      onTap: widget.onToggleSelectMode!,
                    ),
                    const _VDivider(),
                  ],

                  // Paste & Keyboard
                  _KeyIconBtn(
                    icon: LucideIcons.clipboard,
                    tooltip: 'Paste',
                    onTap: widget.onPaste,
                  ),
                  if (widget.onToggleKeyboard != null)
                    _KeyIconBtn(
                      icon: LucideIcons.keyboard,
                      tooltip: 'Toggle Soft Keyboard',
                      onTap: widget.onToggleKeyboard!,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KeyBtn extends StatelessWidget {
  const _KeyBtn({
    required this.label,
    required this.onTap,
    this.width,
    this.highlight = false,
  });

  final String label;
  final VoidCallback onTap;
  final double? width;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: highlight ? const Color(0xFF1E293B) : const Color(0xFF131D31),
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Container(
            width: width,
            height: 32,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: highlight
                    ? AppColors.primary.withValues(alpha: 0.3)
                    : const Color(0xFF1E293B),
                width: 0.8,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                color: highlight ? AppColors.primary : AppColors.textPrimary,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyToggleBtn extends StatelessWidget {
  const _KeyToggleBtn({
    required this.label,
    required this.active,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: active ? AppColors.primary : const Color(0xFF131D31),
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Container(
            height: 32,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: active ? AppColors.primary : const Color(0xFF1E293B),
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 13,
                    color: active ? Colors.white : AppColors.textPrimary,
                  ),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: TextStyle(
                    color: active ? Colors.white : AppColors.textPrimary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyIconBtn extends StatelessWidget {
  const _KeyIconBtn({
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: const Color(0xFF131D31),
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Container(
            width: 36,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFF1E293B), width: 0.8),
            ),
            child: Icon(icon, size: 14, color: AppColors.textPrimary),
          ),
        ),
      ),
    );
  }
}

class _VDivider extends StatelessWidget {
  const _VDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 20,
      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      color: const Color(0xFF1E293B),
    );
  }
}
