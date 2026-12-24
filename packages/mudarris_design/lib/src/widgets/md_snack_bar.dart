import 'package:flutter/material.dart';

/// A message with something to do about it. It stays a little longer than a
/// plain one and then leaves by itself: Flutter keeps a message that has an
/// action until somebody presses it, on top of the buttons of every next page.
SnackBar mdActionSnackBar({
  Key? key,
  required String message,
  required SnackBarAction action,
}) => SnackBar(
  key: key,
  content: Text(message),
  action: action,
  persist: false,
  duration: const Duration(seconds: 8),
);
