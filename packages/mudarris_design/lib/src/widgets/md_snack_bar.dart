import 'package:flutter/material.dart';

/// A message with something to do about it. It stays a little longer than a
/// plain one and then leaves by itself: Flutter keeps a message that has an
/// action until somebody presses it, on top of the buttons of every next page.
///
/// [above] is the height of a bar of buttons at the foot of the page: the
/// message lies over it, not on what is to be pressed next.
SnackBar mdActionSnackBar({
  Key? key,
  required String message,
  required SnackBarAction action,
  double above = 0,
}) => SnackBar(
  key: key,
  content: Text(message),
  action: action,
  margin: above == 0 ? null : EdgeInsets.fromLTRB(15, 5, 15, 10 + above),
  persist: false,
  duration: const Duration(seconds: 8),
);
