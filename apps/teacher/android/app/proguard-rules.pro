# R8 is on for release builds (the Flutter Gradle plugin enables it and reads this file).
# sqflite_sqlcipher loads SQLCipher through JNI: the native side looks up these Java
# classes and methods by name, so they must not be renamed or stripped (otherwise the
# release DB cannot open, or opens unencrypted).
-keep class net.sqlcipher.** { *; }
-keep class net.sqlcipher.database.** { *; }
-dontwarn net.sqlcipher.**
