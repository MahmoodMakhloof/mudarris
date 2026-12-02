import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../md_colors.dart';
import '../tokens.g.dart';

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

  /// Leading widget inside the field (the start side, right in RTL).
  final Widget? prefix;

  @override
  Widget build(BuildContext context) {
    final c = MdColors.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(bottom: 6),
          child: Text(
            label,
            style: MdType.bodyS.copyWith(
              color: c.text,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          obscureText: obscure,
          maxLines: maxLines,
          maxLength: maxLength,
          textDirection: textDirection,
          inputFormatters: inputFormatters,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          textInputAction: textInputAction,
          enabled: enabled,
          readOnly: readOnly,
          autofocus: autofocus,
          style: MdType.body.copyWith(color: c.text),
          cursorColor: c.focus,
          decoration: InputDecoration(
            hintText: hint,
            errorText: error,
            // maxLength enforces the limit; the "3/6" counter is noise.
            counterText: maxLength == null ? null : '',
            errorStyle: MdType.caption.copyWith(color: c.warn),
            isDense: true,
            contentPadding: const EdgeInsetsDirectional.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            prefixIcon: prefix,
            suffixIcon: suffix,
          ),
        ),
      ],
    );
  }
}
