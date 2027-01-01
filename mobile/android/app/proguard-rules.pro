# Keep LanBeam Android Activity, Foreground Service, and native MethodChannel bridge
-keep class com.lanbeam.lanbeam_mobile.** { *; }

# Keep Flutter engine & plugin wrappers
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }

# Keep CameraX & ML Kit Barcode scanner entry points referenced by reflection
-keep class androidx.camera.** { *; }
-keep class com.google.mlkit.** { *; }
-keep class dev.steenbakker.mobile_scanner.** { *; }

# Avoid R8 failing on optional compile-only annotations and Flutter Play Core deferred-components stubs
-dontwarn com.google.android.play.core.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
-dontwarn org.codehaus.mojo.animal_sniffer.**
