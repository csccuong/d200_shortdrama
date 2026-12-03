# Preserve RoomDatabase generated *_Impl classes and their no-arg constructors under R8 Full Mode
-keep class * extends androidx.room.RoomDatabase {
    <init>();
    *;
}
-keep class androidx.work.impl.WorkDatabase_Impl { *; }

# Preserve App Startup Initializer constructors
-keep class * extends androidx.startup.Initializer {
    <init>(...);
}

# Pangle SDK & Google AdMob Pangle Mediation Adapter
-keep class com.bytedance.sdk.** { *; }
-keep class com.bytedance.adsdk.** { *; }
-keep class com.pgl.ssdk.** { *; }
-keep class com.pgl.sys.ces.* { *; }
-keep class com.google.ads.mediation.pangle.** { *; }
-dontwarn com.bytedance.sdk.**

# Firebase & Crashlytics (prevent R8 from stripping ComponentRegistrar / Crashlytics)
-keep class com.google.firebase.** { *; }
-keep class * implements com.google.firebase.components.ComponentRegistrar
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod,SourceFile,LineNumberTable
