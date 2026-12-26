# Swarmunity Android R8 精简保护规则（仅保留本应用原生通道类与 JS Bridge，避免过度 keep 膨胀 DEX）

-keep class com.swarmunity.swarmunity_app.** { *; }
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# Flutter 可选 Play Store Deferred Components 在直装包中未启用
-dontwarn com.google.android.play.core.**
