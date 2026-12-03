# EchoNote R8 / ProGuard keep rules
-keep class com.echonote.** { *; }
-keep class com.k2fsa.sherpa.onnx.** { *; }
-keep class io.flutter.** { *; }
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
-dontwarn com.google.errorprone.**
-dontwarn javax.annotation.**
