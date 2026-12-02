import 'package:flutter/widgets.dart';
import 'package:mudarris_api/mudarris_api.dart';

/// What a [NormalizingController] holds; picks the suggested keyboard.
enum NormalizingKind { digits, phone, money }

/// A [TextEditingController] for numeric fields that accepts Arabic-Indic
/// (U+0660..U+0669) and Persian (U+06F0..U+06F9) digits and stores ASCII.
///
/// Every change runs `normalizeDigits` from `mudarris_api`, which also maps
/// the Arabic decimal separator `٫` to `.` and the Arabic comma `،` and
/// thousands separator U+066C to `,` (what [NormalizingController.money]
/// needs).
/// Each mapping is one UTF-16 unit to one, so the caret (selection) and the
/// IME composing range keep their offsets unchanged.
///
/// Pass it to `MdTextField(controller:)`, with `keyboardType: c.keyboardType`
/// and `textDirection: TextDirection.ltr`.
class NormalizingController extends TextEditingController {
  NormalizingController._(this.kind, String? text)
    : super(text: text == null ? null : normalizeDigits(text));

  /// Codes, counts, marks: digits only.
  NormalizingController.digits({String? text})
    : this._(NormalizingKind.digits, text);

  /// Phone numbers; spaces, `+`, dashes and parentheses are kept as typed
  /// (canonicalise with `canonicalPhone` before sending).
  NormalizingController.phone({String? text})
    : this._(NormalizingKind.phone, text);

  /// Amounts; parse with `Money.tryParseInput` before sending.
  NormalizingController.money({String? text})
    : this._(NormalizingKind.money, text);

  final NormalizingKind kind;

  /// The keyboard to show for [kind].
  TextInputType get keyboardType => switch (kind) {
    NormalizingKind.digits => TextInputType.number,
    NormalizingKind.phone => TextInputType.phone,
    NormalizingKind.money => const TextInputType.numberWithOptions(
      decimal: true,
    ),
  };

  @override
  set value(TextEditingValue newValue) {
    final text = normalizeDigits(newValue.text);
    if (text == newValue.text) {
      super.value = newValue;
      return;
    }
    // normalizeDigits maps rune for rune within the BMP, so the length and
    // every offset are unchanged; clamp anyway to stay safe.
    final len = text.length;
    int clamp(int o) => o < 0 ? o : (o > len ? len : o);
    final sel = newValue.selection;
    final comp = newValue.composing;
    super.value = newValue.copyWith(
      text: text,
      selection: sel.copyWith(
        baseOffset: clamp(sel.baseOffset),
        extentOffset: clamp(sel.extentOffset),
      ),
      composing: comp.isValid
          ? TextRange(start: clamp(comp.start), end: clamp(comp.end))
          : comp,
    );
  }
}
