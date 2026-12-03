/// True while the LAN exam kiosk is on screen. Task 17 sets it; push reads it
/// to keep local notifications out of an exam (P4-15b).
abstract final class ExamOpen {
  static bool isOpen = false;
}
