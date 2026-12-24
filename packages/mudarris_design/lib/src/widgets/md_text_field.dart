import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../md_colors.dart';
import '../tokens.g.dart';
import 'md_read_text.dart';

/// A labelled text input. The label sits above the field (start-aligned) so
/// long Arabic labels never collide with the input text.
///
/// The input parameters after [suffix] are optional and forwarded unchanged
/// to the [TextField] (ruling P3-23). Pass `textDirection: TextDirection.ltr`
/// for phones, codes, emails and amounts inside RTL screens.
class MdTextField extends StatelessWidget {
  const MdTextField({
    super.key,
    required this.label,
    this.controller,
    this.hint,
    this.error,
    this.keyboardType,
    this.obscure = false,
    this.suffix,
    this.maxLines = 1,
    this.maxLength,
    this.textDirection,
    this.inputFormatters,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction,
    this.enabled,
    this.readOnly = false,
    this.autofocus = false,
    this.focusNode,
    this.prefix,
  });

  final String label;
  final TextEditingController? controller;
  final String? hint;
  final String? error;
  final TextInputType? keyboardType;
  final bool obscure;
  final Widget? suffix;
  final int? maxLines;
  final int? maxLength;
  final TextDirection? textDirection;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? textInputAction;
  final bool? enabled;
  final bool readOnly;
  final bool autofocus;
  final FocusNode? focusNode;

  /// Leading widget inside the field (the start side, right in RTL).
  final Widget? prefix;

  @override
  Widget build(BuildContext context) {
    final outer = MdColors.of(context);
    final c = outer.paper;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(bottom: 6),
          child: Text(
            label,
            style: MdType.bodyS.copyWith(
              color: outer.text,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        // The box says its name too. Before Android 9 it cannot (the engine has nowhere to put it), so the line above
        // stays readable for everybody.
        Semantics(
          label: label,
          child: TextField(
            controller: controller,
            keyboardType: keyboardType,
            obscureText: obscure,
            maxLines: maxLines,
            maxLength: maxLength,
            textDirection: textDirection,
            // A phone number is written from the left, but it stands where every other field's text stands: under its label.
            textAlign: alignOnPage(context, textDirection),
            inputFormatters: inputFormatters,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            textInputAction: textInputAction,
            enabled: enabled,
            readOnly: readOnly,
            autofocus: autofocus,
            focusNode: focusNode,
            style: MdType.bodyL.copyWith(color: c.text),
            cursorColor: c.focus,
            decoration: InputDecoration(
              hintText: hint,
              hintTextDirection: textDirection,
              errorText: error,
              // maxLength enforces the limit; the "3/6" counter is noise.
              counterText: maxLength == null ? null : '',
              errorStyle: MdType.caption.copyWith(color: c.warn),
              isDense: true,
              contentPadding: const EdgeInsetsDirectional.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              // On a band the icons would take its colour and vanish on the paper of the field.
              prefixIcon: prefix,
              prefixIconColor: c.textMuted,
              suffixIcon: suffix,
              suffixIconColor: c.textMuted,
            ),
          ),
        ),
      ],
    );
  }
}

/// A search box: what to type is written inside it, and a cross clears it once something is typed. The same white box on a
/// band and on the page.
class MdSearchField extends StatefulWidget {
  const MdSearchField({
    super.key,
    required this.hint,
    required this.onChanged,
    this.onSubmitted,
    this.controller,
    this.autofocus = false,
  });

  final String hint;
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextEditingController? controller;
  final bool autofocus;

  @override
  State<MdSearchField> createState() => _MdSearchFieldState();
}

class _MdSearchFieldState extends State<MdSearchField> {
  TextEditingController? _own;

  TextEditingController get _text =>
      widget.controller ?? (_own ??= TextEditingController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  void _clear() {
    _text.clear();
    widget.onChanged('');
  }

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context).paper;
    return ListenableBuilder(
      listenable: _text,
      builder: (context, _) => TextField(
        controller: _text,
        autofocus: widget.autofocus,
        onChanged: widget.onChanged,
        onSubmitted: widget.onSubmitted,
        textInputAction: TextInputAction.search,
        style: MdType.bodyL.copyWith(color: c.text),
        cursorColor: c.focus,
        decoration: InputDecoration(
          hintText: widget.hint,
          isDense: true,
          contentPadding: const EdgeInsetsDirectional.symmetric(
            horizontal: 16,
            vertical: 14,
          ),
          prefixIcon: const Icon(Icons.search_rounded),
          prefixIconColor: c.textMuted,
          suffixIcon: _text.text.isEmpty
              ? null
              : IconButton(
                  key: const Key('clearSearch'),
                  tooltip: MaterialLocalizations.of(context).clearButtonTooltip,
                  onPressed: _clear,
                  icon: Icon(Icons.close_rounded, color: c.textMuted),
                ),
        ),
      ),
    );
  }
}

/// A field that opens a picker instead of the keyboard. It looks like an [MdTextField]: the label above, what was picked
/// (or the [hint]) inside, and [icon] at the end.
class MdPickField extends StatelessWidget {
  const MdPickField({
    super.key,
    required this.label,
    required this.onTap,
    this.value,
    this.hint,
    this.error,
    this.icon = Icons.expand_more_rounded,
  });

  final String label;
  final VoidCallback? onTap;
  final String? value;
  final String? hint;
  final String? error;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final outer = MdColors.of(context);
    final c = outer.paper;
    final radius = BorderRadius.circular(MdRadius.lg);
    return Semantics(
      button: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: 6),
            child: Text(
              label,
              style: MdType.bodyS.copyWith(
                color: outer.text,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Material(
            color: c.surface,
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(
                color: error == null ? c.outline : c.warn,
                width: 1.5,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 54),
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      // A date cut in the middle says nothing: it gets smaller before it loses a letter.
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            value ?? hint ?? '',
                            maxLines: 1,
                            style: value == null
                                ? MdType.bodyL.copyWith(color: c.textMuted)
                                : MdType.titleM.copyWith(color: c.text),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(icon, size: 22, color: c.textMuted),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 16, 0),
              child: Text(
                error!,
                style: MdType.caption.copyWith(color: c.warn),
              ),
            ),
        ],
      ),
    );
  }
}
