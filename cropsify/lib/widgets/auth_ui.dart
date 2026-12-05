import 'package:flutter/material.dart';

import '../manager_theme.dart';
import 'marks.dart';

/// Shared pieces of the sign-in, sign-up and recovery screens, drawn in the
/// app's green theme. The auth screens run before anyone has signed in, under
/// the older app theme, so everything here sets its own colours and fonts
/// rather than inheriting them.

/// The light green the input boxes are filled with.
const authFieldFill = Color(0xFFEAF4EC);

/// An input box: light-green filled, rounded, an icon in front, and a label
/// that sits inside the box until the field is used, then floats to its top
/// edge. A password field ([password]) gets an eye button to show or hide what
/// was typed.
class AuthField extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  final IconData icon;
  final String? hint;
  final String? error;
  final bool password;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Iterable<String>? autofillHints;

  const AuthField({
    super.key,
    required this.controller,
    required this.label,
    required this.icon,
    this.hint,
    this.error,
    this.password = false,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.autofillHints,
  });

  @override
  State<AuthField> createState() => _AuthFieldState();
}

class _AuthFieldState extends State<AuthField> {
  late bool _hidden = widget.password;

  @override
  Widget build(BuildContext context) {
    final hasError = widget.error != null;
    OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
          borderRadius: MShape.r(MShape.button),
          borderSide: BorderSide(color: color, width: width),
        );
    return TextField(
      controller: widget.controller,
      obscureText: _hidden,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      autofillHints: widget.autofillHints,
      style: MText.body(weight: FontWeight.w500),
      cursorColor: MColors.forest,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        errorText: widget.error,
        errorMaxLines: 3,
        filled: true,
        fillColor: hasError ? MColors.clayWash : authFieldFill,
        // The label rests inside the box and floats to the top edge once the
        // field is focused or has text.
        floatingLabelBehavior: FloatingLabelBehavior.auto,
        labelStyle: MText.body(color: MColors.muted),
        floatingLabelStyle: MText.label(color: hasError ? MColors.clay : MColors.forest)
            .copyWith(fontWeight: FontWeight.w600),
        hintStyle: MText.body(color: MColors.muted.withOpacity(.7)),
        errorStyle: MText.pill(color: MColors.clay),
        contentPadding: const EdgeInsets.fromLTRB(4, 18, 12, 18),
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 14, right: 10),
          child: Icon(widget.icon, size: 22, color: hasError ? MColors.clay : MColors.forest),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 46, minHeight: 46),
        suffixIcon: widget.password
            ? IconButton(
                tooltip: _hidden ? 'Show password' : 'Hide password',
                onPressed: () => setState(() => _hidden = !_hidden),
                icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                    color: MColors.forest, size: 22),
              )
            : null,
        // The green outline is always there; focus only thickens it.
        border: border(MColors.forest, 1.5),
        enabledBorder: border(MColors.forest, 1.5),
        focusedBorder: border(MColors.forest, 2.2),
        errorBorder: border(MColors.clay.withOpacity(.5)),
        focusedErrorBorder: border(MColors.clay, 1.8),
      ),
    );
  }
}

/// The green panel across the top of every auth screen: the curved header
/// from the dashboard, with the logo, an optional back button, a small line
/// above the title, the title and one line under it.
class AuthHero extends StatelessWidget {
  final String title;
  final String? kicker;
  final String? subtitle;
  final VoidCallback? onBack;

  /// Shown in a round badge beside the title.
  final IconData icon;

  /// Extra content under the title (the sign-up step bar).
  final Widget? footer;

  const AuthHero({
    super.key,
    required this.title,
    this.icon = Icons.eco_rounded,
    this.kicker,
    this.subtitle,
    this.onBack,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [MColors.forest, MColors.forestDeep],
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
        boxShadow: [BoxShadow(color: Color(0x331E6B3F), blurRadius: 20, offset: Offset(0, 8))],
      ),
      // Kept short: the form, not the header, is what the screen is for.
      padding: EdgeInsets.fromLTRB(18, MediaQuery.paddingOf(context).top + 10, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            if (onBack != null) ...[
              Material(
                color: const Color(0x24FFFFFF),
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onBack,
                  child: const SizedBox(
                    width: 38,
                    height: 38,
                    child: Icon(Icons.arrow_back_rounded, color: Colors.white, size: 20),
                  ),
                ),
              ),
              const SizedBox(width: 10),
            ],
            const CropsifyMark.onDark(size: 30),
            const SizedBox(width: 8),
            Text('Cropsify',
                style: MText.body(color: Colors.white, weight: FontWeight.w700).copyWith(fontSize: 16)),
          ]),
          const SizedBox(height: 14),
          // The title with its icon: a white badge, then a small line above a
          // modest title and one line under it.
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: const Color(0x24FFFFFF),
                borderRadius: MShape.r(MShape.field),
                border: Border.all(color: const Color(0x33FFFFFF)),
              ),
              child: Icon(icon, color: Colors.white, size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (kicker != null)
                  Text(kicker!, style: MText.pill(color: const Color(0xFF9FE0B5), weight: FontWeight.w600)),
                Text(title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MText.body(color: Colors.white, weight: FontWeight.w700).copyWith(fontSize: 20)),
                if (subtitle != null)
                  Text(subtitle!, style: MText.secondary(color: MColors.heroText)),
              ]),
            ),
          ]),
          if (footer != null) ...[
            const SizedBox(height: 14),
            footer!,
          ],
        ],
      ),
    );
  }
}

/// "or" between two buttons, with a thin rule either side.
class AuthDivider extends StatelessWidget {
  final String text;
  const AuthDivider(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      const Expanded(child: Divider(color: MColors.line, height: 1)),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Text(text, style: MText.secondary()),
      ),
      const Expanded(child: Divider(color: MColors.line, height: 1)),
    ]);
  }
}
