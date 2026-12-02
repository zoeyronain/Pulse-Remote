# iAdb and Shizuku start the file service by class name in their own process.
-keep class dev.pulseremote.pulse_remote.LovenseFileService { <init>(...); *; }
# From iAdb-api's consumer rules.
-keepnames class com.iadb.api.Container
-keepclassmembers class com.iadb.api.Container {
   public static final android.os.Parcelable$Creator CREATOR;
}
-keep class com.iadb.IadbProvider
