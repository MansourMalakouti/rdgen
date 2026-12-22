// Shared look of ArinaDesk: Persian font, theme, animated widgets and, for
// "incoming only" clients (a narrow window), a temporary wider window.
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:window_manager/window_manager.dart';

String arinaAppName() {
  try {
    return bind.mainGetAppNameSync();
  } catch (_) {
    return 'ArinaDesk';
  }
}

/// Bundled by the patch script (flutter/assets/fonts, pubspec.yaml).
const String kArinaFont = 'Vazirmatn';

class ArinaColors {
  final bool dark;
  const ArinaColors(this.dark);
  factory ArinaColors.of(BuildContext context) =>
      ArinaColors(Theme.of(context).brightness == Brightness.dark);

  Color get accent => MyTheme.accent;
  Color get bg => dark ? const Color(0xFF17191F) : const Color(0xFFF5F6FA);
  Color get card => dark ? const Color(0xFF21242C) : Colors.white;
  Color get soft => dark ? const Color(0xFF2A2E38) : const Color(0xFFEDEFF5);
  Color get line => dark ? const Color(0xFF343946) : const Color(0xFFE1E4EC);
  Color get muted => dark ? const Color(0xFF9AA1B2) : const Color(0xFF6B7285);
  Color get ok => const Color(0xFF17A673);
  Color get wait => const Color(0xFFE08A00);
  Color get bad => const Color(0xFFD9434E);
}

/// Applies the Persian font, right-to-left layout and the ArinaDesk style of
/// fields and buttons to everything inside [child].
Widget arinaThemed(BuildContext context, Widget child) {
  final base = Theme.of(context);
  final c = ArinaColors.of(context);
  final radius = BorderRadius.circular(12);
  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
          borderRadius: radius,
          borderSide: BorderSide(color: color, width: width));
  const label = TextStyle(
      fontFamily: kArinaFont, fontSize: 13, fontWeight: FontWeight.bold);
  return Directionality(
    textDirection: TextDirection.rtl,
    child: Theme(
      data: base.copyWith(
        textTheme: base.textTheme.apply(fontFamily: kArinaFont),
        primaryTextTheme: base.primaryTextTheme.apply(fontFamily: kArinaFont),
        inputDecorationTheme: InputDecorationTheme(
          isDense: true,
          filled: true,
          fillColor: c.soft,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          border: border(c.line),
          enabledBorder: border(c.line),
          disabledBorder: border(c.line),
          focusedBorder: border(c.accent, 1.6),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: c.accent,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: radius),
            textStyle: label,
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: c.accent,
            shape: RoundedRectangleBorder(borderRadius: radius),
            textStyle: label,
          ),
        ),
      ),
      child: child,
    ),
  );
}

/// Fades and slides its child in once.
class ArinaAppear extends StatelessWidget {
  final Widget child;
  const ArinaAppear({Key? key, required this.child}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, v, w) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, (1 - v) * 12), child: w),
      ),
    );
  }
}

class ArinaCard extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  const ArinaCard({Key? key, required this.child, this.onTap})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = ArinaColors.of(context);
    final radius = BorderRadius.circular(16);
    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(
          borderRadius: radius, side: BorderSide(color: c.line)),
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: Padding(padding: const EdgeInsets.all(12), child: child),
      ),
    );
  }
}

/// Pulsing placeholder shown while data is loading.
class ArinaSkeleton extends StatefulWidget {
  const ArinaSkeleton({Key? key}) : super(key: key);

  @override
  State<ArinaSkeleton> createState() => _ArinaSkeletonState();
}

class _ArinaSkeletonState extends State<ArinaSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 800))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = ArinaColors.of(context);
    Widget bar(double height) => Container(
          height: height,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
              color: c.soft, borderRadius: BorderRadius.circular(14)),
        );
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 1).animate(_a),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [bar(92), bar(44), bar(44)],
      ),
    );
  }
}

/// Buttons of the left pane of the home page.
class ArinaToolButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool primary;
  const ArinaToolButton(
      {Key? key,
      required this.icon,
      required this.label,
      required this.onPressed,
      this.primary = false})
      : super(key: key);

  @override
  State<ArinaToolButton> createState() => _ArinaToolButtonState();
}

class _ArinaToolButtonState extends State<ArinaToolButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = ArinaColors.of(context);
    final fg = widget.primary ? Colors.white : c.accent;
    final radius = BorderRadius.circular(12);
    return AnimatedScale(
      scale: _hover ? 1.025 : 1,
      duration: const Duration(milliseconds: 140),
      child: Material(
        color: widget.primary
            ? c.accent
            : c.accent.withOpacity(_hover ? 0.18 : 0.09),
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: widget.onPressed,
          onHover: (v) => setState(() => _hover = v),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Row(
              textDirection: TextDirection.rtl,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(widget.icon, size: 17, color: fg),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    widget.label,
                    textDirection: TextDirection.rtl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontFamily: kArinaFont,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: fg),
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

/// True while the side panel keeps the window wide (dialogs then must not
/// resize the window themselves).
bool arinaPanelWide = false;

/// Content width that fits the current window (dialogs use a 12 px outer
/// margin and 20 px side padding, see [arinaDialogInset]/[arinaContentPadding]).
double arinaDialogWidth(BuildContext context, {double max = 460}) {
  final w = MediaQuery.of(context).size.width;
  return (w - 24 - 40).clamp(180.0, max).toDouble();
}

const EdgeInsets arinaDialogInset = EdgeInsets.all(12);
const EdgeInsets arinaTitlePadding = EdgeInsets.fromLTRB(20, 16, 12, 4);
const EdgeInsets arinaContentPadding = EdgeInsets.fromLTRB(20, 8, 20, 8);

int _dialogDepth = 0;

/// Like showDialog, but applies the theme and, on an incoming-only client
/// (whose window is only ~280 px wide), widens the window while the dialog is
/// open and restores the size afterwards.
Future<T?> arinaShowDialog<T>(BuildContext context, WidgetBuilder builder) async {
  var resized = false;
  if (_dialogDepth == 0 && !arinaPanelWide) {
    try {
      if (bind.isIncomingOnly()) {
        final home = getIncomingOnlyHomeSize();
        if (home.width < 480) {
          final h = home.height < 600 ? 600.0 : home.height;
          await windowManager.setSize(Size(520, h));
          resized = true;
        }
      }
    } catch (_) {}
  }
  _dialogDepth++;
  try {
    if (!context.mounted) return null;
    return await showDialog<T>(
      context: context,
      builder: (ctx) => arinaThemed(ctx, builder(ctx)),
    );
  } finally {
    _dialogDepth--;
    if (resized) {
      try {
        await windowManager.setSize(getIncomingOnlyHomeSize());
      } catch (_) {}
    }
  }
}
