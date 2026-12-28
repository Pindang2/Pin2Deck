# Pin2Deck

Turn a spare Android phone or tablet into a control panel for your Windows PC. Arrange widgets in the Windows editor, press **Ctrl+S**, and use the dashboard on your device to mix audio, switch OBS scenes, run macros, or check PC performance.

**User guides** · [English](guides/en/README.md) · [한국어](guides/ko/README.md) · [日本語](guides/ja/README.md) · [Bahasa Indonesia](guides/id/README.md)

![The Windows editor with the Volume panel, audio device selectors and app mixer](guides/en/images/09-audio.png)

## Quick start

1. **Start the host.** Extract the complete Windows ZIP. Keep the `editor` folder beside `pin2deck-server.exe` and run that executable. The setup wizard opens on first launch. To reopen the editor, right-click the Pin2Deck icon in the Windows notification area.
2. **Install the Android app.** Select **Install Pin2Deck on your phone**. Save the APK and open it on Android, or install it directly from the editor using ADB.
3. **Pair the device.** Connect both devices to the same network. Choose **Connect phone → Connect new device** on Windows and scan the QR code in the Android app. Click the code to enlarge it. It works once and expires after three minutes.
4. **Try the dashboard.** Open **PC info** and check that the readings update. Switch to **Buttons** and try the Calculator button. Leave the host running. You can enable automatic startup at sign-in from the tray menu.

**Using a mounted tablet?** Skip the camera. Authorize USB or wireless debugging on a trusted PC and check that `adb devices` lists the tablet as `device`. In **Connect phone → Installation guide · Connect via ADB**, choose the app and click **Connect via ADB** beside the tablet. For a new install, select **Connect after installation** first. You can turn debugging off after pairing. The dashboard still uses the local network. [Pairing instructions](guides/en/README.md#section-03)

## Choose your Android client

| | Pin2Deck | Pin2Deck Nano |
| --- | --- | --- |
| Best for | Phones and tablets that can render the dashboard locally | Older or lower-powered devices running Android 4.0 or later |
| Rendering | Flutter on Android | A Windows renderer sends PNG frames while Nano is connected |
| Display controls | Orientation, panel zoom and pan mode on Android | Orientation on Android, resolution and frame rate on Windows |
| Web views | Android System WebView | Windows WebView2 with taps and scrolling, without keyboard input |

For a mounted portrait display, start with the **Portrait profile** (800 × 1137). The **Landscape profile** uses 1280 × 632. Use **Canvas** to match the usable area of your device. All panels in a profile share the same dimensions. Switching profiles updates every connected device. [Profiles and screen sizes](guides/en/README.md#section-05)

## What you can control

| Task | Example |
| --- | --- |
| [Monitor your PC](guides/en/README.md#section-06) | Graph CPU activity, check RAM and GPU usage, and show disk capacity and network traffic. |
| [Design a panel](guides/en/README.md#section-07) | Combine text, gauges, images, shapes and web views. Align, group and lock layers. |
| [Play media](guides/en/README.md#section-08) | Choose a Windows media session, display album art and seek through a track. |
| [Mix audio](guides/en/README.md#section-09) | Switch microphones and speakers, mute individual apps and group sessions by output. |
| [Use Discord](guides/en/README.md#section-10) | Join a voice channel, adjust member volumes, use push-to-talk and trigger soundboard clips. Requires Discord RPC access. |
| [Build a macro](guides/en/README.md#section-13) | Launch a program, wait for its window and send a shortcut. Buttons can also update an image or web view. |
| [Control OBS Studio](guides/en/README.md#section-14) | Switch scenes, toggle sources, mix audio, preview the program and control recording or streaming. |
| [Reuse layouts](guides/en/README.md#section-15) | Save a single panel as a preset or export a backup of the active profile. |

## Language and accessibility

Pin2Deck follows the system language by default and falls back to English. **Settings → Language** in the Windows editor controls the editor, tray menu and stock dashboard labels. Custom labels keep their original text. The regular Android app has a separate menu language setting. Nano menus follow the device language.

The interface supports English, Korean, Japanese, Simplified Chinese, Traditional Chinese, Brazilian Portuguese, Spanish, German, French, Russian, Indonesian, Turkish, Italian, Vietnamese, Thai and Polish.

For larger controls, use [panel zoom](guides/en/README.md#section-04) on Android. For keyboard editing, see the [shortcut reference](guides/en/README.md#section-16).

## Device and data management

- Both Windows editions store layouts and settings under `%APPDATA%\pindang2\Pin2Deck`. On first launch the host moves the old `%APPDATA%\Pin2Deck` folder there. If both folders contain data, it uses the new folder and leaves the old one intact. Close the previous host and editor before switching versions. The host protects the editor authentication key and TLS private key with Windows DPAPI. Paired devices use individual keys. Remove lost or unused devices from **Connect phone**.
- Button actions run on the PC. Imported backups and presets exclude actions by default. Review paths, arguments and shell commands before approving any imported actions.
- For a permanently mounted device, consider an LCD, use built-in charging limits when available and avoid leaving a static dashboard on an OLED screen for long periods.

See the [security policy](SECURITY.md) for network configuration, pairing, shared files and private vulnerability reports.

<details>
<summary>Connection, Nano and integration details</summary>

The Rust host serves the Windows editor over loopback and Android clients over the LAN. The regular app subscribes to the active panel’s data. After a restart or IP change, clients can reconnect using remembered addresses and local discovery. If an older Android device cannot accept ADB pairing, issue a new QR code. Creating a new invitation invalidates the previous one.

**Nano.** The host starts a hidden Flutter renderer after authentication and stops it when Nano disconnects or goes into the background. Under **Connect phone**, use the gear beside a Nano device to choose 25–100% resolution and 1–20 FPS. The defaults are 75% and 8 FPS. PNG frames are limited to 1280 × 960 and 2 MiB. Visible WebView2 content refreshes at up to 10 FPS, subject to the device frame-rate limit.

**OBS Studio.** Enable the WebSocket 5.x server in OBS on the same PC. Enter the port (default 4455) and password in **Settings → Connect OBS Studio**. The host stores the password in Windows Credential Manager. Choose the OBS layout when creating a panel or add individual OBS widgets. Streaming and recording buttons default to a five-second hold. Replay saving requires an active replay buffer. Recording pause and chapter markers depend on OBS support and recording settings. [OBS protocol](https://github.com/obsproject/obs-websocket/blob/master/docs/generated/protocol.md)

**Macros.** The host runs steps in order and stops at the first error. Earlier actions remain in effect. Temporary image and web view changes apply to the device that pressed the button. Restore defaults, reconnect or save the layout to reset them.

</details>

## Development

| Directory | Contents |
| --- | --- |
| [host/crates](host/crates/) | Rust host, Windows integrations, device sessions and action execution |
| [client/apps/editor](client/apps/editor/) | Windows Flutter editor and Nano renderer |
| [client/apps/mobile](client/apps/mobile/) | Android Flutter dashboard |
| [client/apps/nano](client/apps/nano/) | Lightweight Android client |
| [client/apps/adb-pairing](client/apps/adb-pairing/) | Shared Android pairing receiver |
| [client/packages](client/packages/) | Protocol models, localizations and shared Flutter widgets |
| [protocol](protocol/) | JSON schemas and examples |
| [guides](guides/en/README.md) | Localized Markdown manuals and screenshots |

<details>
<summary>Android signing, packaging and local testing</summary>

Configure the Android SDK and JDK. Both Android projects use the Gradle 8.14 wrapper in `client/apps/mobile/android`. To test Nano without release credentials, run this command from the repository root.

```powershell
.\client\apps\mobile\android\gradlew.bat -p client/apps/nano :app:assembleDebug
```

For release builds, provide the following environment variables separately for each app. Use an absolute keystore path and keep signing credentials outside the repository.

- `PIN2DECK_ANDROID_KEYSTORE`
- `PIN2DECK_ANDROID_STORE_PASSWORD`
- `PIN2DECK_ANDROID_KEY_ALIAS`
- `PIN2DECK_ANDROID_KEY_PASSWORD`

From the repository root, build the regular app with Flutter and Nano with the Gradle wrapper. Switch the signing configuration between commands if the apps use different keys.

```powershell
Push-Location client/apps/mobile
flutter build apk --release --target-platform android-arm,android-arm64,android-x64
Pop-Location

.\client\apps\mobile\android\gradlew.bat -p client/apps/nano :app:assembleRelease
```

For the [Windows package](client/apps/editor/windows/CMakeLists.txt), set `PIN2DECK_ANDROID_APK_DIR` to the directory containing the regular `app-release.apk` and `PIN2DECK_NANO_APK` to the full path of the Nano APK.

- Regular output directory — `client/apps/mobile/build/app/outputs/flutter-apk/`
- Nano output file — `client/apps/nano/app/build/outputs/apk/release/app-release.apk`

Verify each APK with `apksigner verify --print-certs <APK>` and `Get-FileHash -Algorithm SHA256 <APK>`. Distribute the host and editor from the same build.

For local tests, put `Pin2Deck-test.apk` or `Pin2Deck-Nano-test.apk` in the editor’s `android/` directory. The installer prefers test APKs when present. Build Nano with `:app:assembleDebug` and use `PIN2DECK_NANO_TEST_APK` in a separate CMake build directory. Keep test APKs out of release bundles.

</details>

<details>
<summary>Updating translations</summary>

Update the [shared translation files](client/packages/widgets/assets/l10n/) and preserve the placeholders in each message. From the repository root, regenerate and check the host and Nano resources.

```powershell
python tools/sync_languages.py
python tools/sync_languages.py --check
```

</details>

## License

Pin2Deck is distributed under the [MIT License](LICENSE).
