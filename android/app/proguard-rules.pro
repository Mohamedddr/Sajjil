# Sajjil Release R8 / ProGuard Obfuscation & Preservation Rules
-optimizationpasses 3
-allowaccessmodification
-repackageclasses 'o'
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod,SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

# Flutter Embedding & Entrypoint
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class com.sajjil.sajjil.MainActivity { *; }
-dontwarn io.flutter.embedding.**

# Kotlin metadata & coroutines
-keep class kotlin.Metadata { *; }
-keepclassmembers class kotlinx.coroutines.** { volatile <fields>; }
-dontwarn kotlin.**
-dontwarn kotlinx.**

# Google Play Services & Sign-In
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.android.gms.**
-keep class com.google.firebase.** { *; }
-dontwarn com.google.firebase.**

# QR / CameraX / MLKit (mobile_scanner)
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.libraries.barhopper.** { *; }
-keep class dev.steenbakker.mobile_scanner.** { *; }
-keep class androidx.camera.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.libraries.barhopper.**

# BLE (flutter_blue_plus & flutter_ble_peripheral)
-keep class com.boskokg.flutter_blue_plus.** { *; }
-keep class dev.steenbakker.flutter_ble_peripheral.** { *; }
-dontwarn com.boskokg.flutter_blue_plus.**
-dontwarn dev.steenbakker.flutter_ble_peripheral.**

# Local Notifications & Gson Scheduled Payload Serialization (CRITICAL for scheduled reminders)
-keep class com.dexterous.** { *; }
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keepclassmembers class * {
    @com.google.gson.annotations.SerializedName <fields>;
}
-dontwarn com.google.errorprone.annotations.**

# WorkManager & AndroidX Startup / SQLite / FilePicker / Media3 Video
-keep class * extends androidx.work.Worker
-keep class * extends androidx.work.ListenableWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
-keep class dev.fluttercommunity.workmanager.** { *; }
-keep class com.tekartik.sqflite.** { *; }
-keep class com.mr.flutter.plugin.filepicker.** { *; }
-keep class androidx.media3.** { *; }
-keep class com.google.android.exoplayer2.** { *; }
-keep class dev.fluttercommunity.plus.** { *; }
-keep class androidx.core.content.FileProvider { *; }
-keep class * extends androidx.core.content.FileProvider { *; }
-dontwarn org.bouncycastle.**
-dontwarn javax.annotation.**
-dontwarn java.lang.invoke.**
