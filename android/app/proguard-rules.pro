# Flutter Wrapper ProGuard & R8 Optimization Rules
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.**  { *; }
-keep class io.flutter.util.**  { *; }
-keep class io.flutter.view.**  { *; }
-keep class io.flutter.**  { *; }
-keep class io.flutter.plugins.**  { *; }

# SQLite3 & Drift C-bindings
-keep class org.sqlite.** { *; }
-keep class com.simonbinder.sqlite3.** { *; }
-dontwarn org.sqlite.**

# Flutter Secure Storage & AndroidX Crypto
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class androidx.security.crypto.** { *; }

# Supabase / GoTrue Models
-keepattributes *Annotation*,EnclosingMethod,Signature,InnerClasses
-dontwarn okio.**

# Native Kith Widgets & Notification Helpers
-keep class com.nirniq.kith.** { *; }
-keepclassmembers class com.nirniq.kith.** { *; }

# Google Play Core / In-App Update Rules
-keep class com.google.android.play.core.** { *; }
-keep class de.ffuf.in_app_update.** { *; }
-dontwarn com.google.android.play.core.**

# ML Kit, Mobile Scanner & Google Vision
-keep class com.google.mlkit.vision.barcode.** { *; }
-keep class com.google.mlkit.vision.text.** { *; }
-keep class com.google.mlkit.vision.face.** { *; }
-keep class com.google.mlkit.vision.common.** { *; }
-keep class dev.steenbakker.mobile_scanner.** { *; }
-keep class com.google.android.gms.vision.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.gms.vision.**

# Firebase Messaging & Core
-keep class com.google.firebase.messaging.** { *; }
-keep class com.google.firebase.iid.** { *; }
-dontwarn com.google.firebase.**
