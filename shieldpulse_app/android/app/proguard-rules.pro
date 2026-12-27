# ShieldPulse Release R8 / ProGuard Rules

# Keep Flutter embedding and plugin entry points
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep ShieldPulse native Android Kotlin services, receivers, and hardware bridges
-keep class com.shieldpulse.shieldpulse_app.** { *; }

# Keep AndroidX / Notification / Crypto / SQLite / ML Kit reflective classes
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
-keep class androidx.core.app.NotificationCompat** { *; }
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.** { *; }

# Suppress harmless missing-class warnings from optional transitive libraries
-dontwarn com.google.android.play.core.**
-dontwarn javax.annotation.**
-dontwarn org.bouncycastle.**
-dontwarn com.google.errorprone.annotations.**
