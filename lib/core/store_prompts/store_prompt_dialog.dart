// The look of the Play Store pop-ups (store_prompts.dart): a rounded card with
// an optional picture on top, a title, a line of text, one filled button and
// one or two quiet text buttons. Every app passes its own colours and font;
// without them the card takes the app's theme.

import 'package:flutter/material.dart';

/// Which button the person chose (null: dismissed).
enum StorePromptChoice { primary, secondary, tertiary }

/// Colours, font and picture of the pop-ups.
@immutable
class StorePromptStyle {
  const StorePromptStyle({
    this.background,
    this.title,
    this.text,
    this.accent,
    this.onAccent,
    this.fontFamily,
    this.titleFontFamily,
    this.image,
    this.radius = 24,
  });

  final Color? background, title, text, accent, onAccent;
  final String? fontFamily, titleFontFamily;

  /// An asset shown above the title (the app's mascot or icon).
  final String? image;
  final double radius;
}

/// Shows one pop-up and returns the button chosen.
Future<StorePromptChoice?> showStorePrompt(
  BuildContext context, {
  required StorePromptStyle style,
  required String title,
  required String body,
  required String primary,
  required String secondary,
  String? tertiary,
}) {
  return showDialog<StorePromptChoice>(
    context: context,
    barrierDismissible: true,
    builder: (context) => StorePromptCard(
      style: style,
      title: title,
      body: body,
      primary: primary,
      secondary: secondary,
      tertiary: tertiary,
    ),
  );
}

class StorePromptCard extends StatelessWidget {
  const StorePromptCard({
    super.key,
    required this.style,
    required this.title,
    required this.body,
    required this.primary,
    required this.secondary,
    this.tertiary,
  });

  final StorePromptStyle style;
  final String title, body, primary, secondary;
  final String? tertiary;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = style.background ?? scheme.surface;
    final accent = style.accent ?? scheme.primary;
    final onAccent = style.onAccent ?? scheme.onPrimary;
    final titleColor = style.title ?? scheme.onSurface;
    final textColor = style.text ?? scheme.onSurface.withValues(alpha: 0.75);
    final image = style.image;
    void pop(StorePromptChoice c) => Navigator.of(context).pop(c);

    Widget quiet(String label, StorePromptChoice c) => TextButton(
      onPressed: () => pop(c),
      style: TextButton.styleFrom(
        foregroundColor: textColor,
        minimumSize: const Size(48, 48),
        textStyle: TextStyle(
          fontFamily: style.fontFamily,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
      child: Text(label),
    );

    return Dialog(
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(style.radius),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (image != null) ...[
                ExcludeSemantics(
                  child: Image.asset(image, height: 96, fit: BoxFit.contain),
                ),
                const SizedBox(height: 16),
              ],
              Semantics(
                header: true,
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: style.titleFontFamily ?? style.fontFamily,
                    fontSize: 22,
                    height: 1.2,
                    fontWeight: FontWeight.w700,
                    color: titleColor,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                body,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: style.fontFamily,
                  fontSize: 15,
                  height: 1.45,
                  color: textColor,
                ),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => pop(StorePromptChoice.primary),
                  style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: onAccent,
                    minimumSize: const Size.fromHeight(52),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    textStyle: TextStyle(
                      fontFamily: style.fontFamily,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: Text(primary),
                ),
              ),
              const SizedBox(height: 6),
              // The quiet choices wrap onto two lines on a narrow screen or
              // with large text.
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  quiet(secondary, StorePromptChoice.secondary),
                  if (tertiary != null)
                    quiet(tertiary!, StorePromptChoice.tertiary),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
