# Rejoin

After completing an implementation change, run `./build.sh --install` and verify that it succeeds before reporting completion.

## Android releases

Before building an APK, compare the Android native modules, native dependencies, Expo SDK, and native app configuration with the APK already installed. For compatible JavaScript or asset changes, keep the installed APK's `expo.version` and `android.versionCode` and publish an Android-only EAS Update to `preview`. Confirm the published runtime matches the installed APK.

If the native runtime changes or a compatible APK is unavailable, build the `preview` APK for the Solana Seeker. Verify that its only ABI is `arm64-v8a` and report its download size.
