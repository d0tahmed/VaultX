# Called from the page inside the lock's WebView.
-keepclassmembers class io.github.d0tahmed.vaultx.** {
    @android.webkit.JavascriptInterface <methods>;
}

# A stack trace in the system log should not describe the vault.
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
    public static int i(...);
}
