import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

/// An image the teacher chose, before it is re-encoded and uploaded.
class PickedBankImage {
  const PickedBankImage(this.bytes, this.contentType);

  final Uint8List bytes;
  final String contentType;
}

/// Lets the teacher choose an image; null when they cancel. Widget tests pass
/// their own.
typedef BankImagePicker = Future<PickedBankImage?> Function();

/// The gallery, through `image_picker`.
Future<PickedBankImage?> pickBankImageFromGallery() async {
  final file = await ImagePicker().pickImage(source: ImageSource.gallery);
  if (file == null) return null;
  return PickedBankImage(
    await file.readAsBytes(),
    file.mimeType ?? 'image/jpeg',
  );
}
