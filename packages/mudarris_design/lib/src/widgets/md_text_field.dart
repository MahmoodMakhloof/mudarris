import 'package:flutter/material.dart';

import '../md_colors.dart';
import '../tokens.g.dart';

/// A labelled text input. The label sits above the field (start-aligned) so
/// long Arabic labels never collide with the input text.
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
  });

  final String label;
  final TextEditingController? controller;
  final String? hint;
  final String? error;
  final TextInputType? keyboardType;
  final bool obscure;
  final Widget? suffix;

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
          style: MdType.body.copyWith(color: c.text),
          cursorColor: c.focus,
          decoration: InputDecoration(
            hintText: hint,
            errorText: error,
            errorStyle: MdType.caption.copyWith(color: c.warn),
            isDense: true,
            contentPadding: const EdgeInsetsDirectional.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            suffixIcon: suffix,
          ),
        ),
      ],
    );
  }
}
