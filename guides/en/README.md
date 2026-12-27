[Pin2Deck](../../README.md) / **English** · [한국어](../ko/README.md) · [日本語](../ja/README.md) · [Bahasa Indonesia](../id/README.md)

# Pin2Deck User Guide

**Pin2Deck 1.0.0**  ·  Windows + Android

Connect your Windows PC and Android device to the same network. Follow sections 1–4 to see live PC stats, or jump to 12–13 to build your first macro. Screenshots show the default layout with sample data.

## Contents

[Choosing a device for an always-on dashboard](#device-guide)

01. [Start Pin2Deck on Windows](#section-01)
02. [Choose and install the Android app](#section-02)
03. [Pair by QR code or ADB](#section-03)
04. [Adjust orientation and zoom](#section-04)
05. [Switch entire dashboards with profiles](#section-05)
06. [Explore the editor and PC info](#section-06)
07. [Add and style widgets](#section-07)
08. [Control media playback](#section-08)
09. [Route audio and mix apps](#section-09)
10. [Connect Discord](#section-10)
11. [Use voice controls and Discord triggers](#section-11)
12. [Build a custom button](#section-12)
13. [Chain actions into a macro](#section-13)
14. [Connect and control OBS Studio](#section-14)
15. [Manage themes, presets and backups](#section-15)
16. [Shortcuts and recovery](#section-16)

<a id="device-guide"></a>

## Choosing a device for an always-on dashboard

These recommendations are optional. Use them to choose a device you plan to leave on display for long periods.

- **Screen** — Choose an LCD if possible. Buttons and panels stay in the same place for hours, so avoid OLED, AMOLED and other displays susceptible to [burn-in](https://support.apple.com/en-us/109039).
- **Best power option** — For a permanent installation, choose a device designed to run on external power without a battery, such as Toss Front.
- **Devices with a battery** — Prefer a built-in [charge limit](https://www.samsung.com/ca/support/mobile-devices/set-a-maximum-charge-level-on-your-samsung-galaxy/) of **85% or less**. Select 80% or 85% in the device settings. If there is no built-in limit and the device is already rooted, consider using [AccA](https://github.com/MatteCarra/AccA) to configure [ACC](https://github.com/VR-25/acc). Support varies by device and kernel. Verify that charging actually stops at the selected level.

> **Safety** — Follow the manufacturer’s power and charging instructions. If the device gets unusually hot or the battery swells, stop using and charging it immediately and contact the manufacturer.

<a id="section-01"></a>

## 01 · Start Pin2Deck on Windows

Extract the entire Windows ZIP to one folder. Keep the editor folder alongside **pin2deck-server.exe** and run that executable. On the first run, the setup screen opens automatically.

![Start Pin2Deck on Windows](images/01-start.png)

Choose a language and appearance in the upper right, then click **Get started**. To reopen the editor or enable startup at sign-in, right-click the Pin2Deck icon in the Windows notification area. Leave the host running while using your dashboard.

<a id="section-02"></a>

## 02 · Choose and install the Android app

Select **Install Pin2Deck on your phone**. The regular app draws the dashboard on your device. Choose **Nano** for older hardware running Android 4.0 or later. Windows renders the dashboard and sends frames to Nano.

![Choose and install the Android app](images/02-install.png)

Choose **Save APK**, transfer the file to Android and open it, or use ADB below. If the app is already installed, choose **Pair phone**. You can skip setup and return through the phone icon later.

<a id="section-03"></a>

## 03 · Pair by QR code or ADB

**QR code** — On Windows choose **Connect phone → Connect new device**. On Android, tap the link icon and choose to connect a new device. In Nano, choose the host QR scanner. Allow camera access and point it at the PC. Click the QR code to enlarge it. Each code works once and expires after three minutes.

![Pair by QR code or ADB](images/03-pair.png)

**ADB** — Authorize USB or wireless debugging on a trusted PC. Open **Installation guide · Connect via ADB**, select the app and check the device name. Click **Connect via ADB**. For a fresh installation, select **Connect after installation** and click **Install**. You can turn debugging off after pairing.

**Check** — Look for Connected under the device name and changing CPU values on Android. If the list is empty, check ADB authorization and scan again. If an older device cannot accept the transfer, generate a fresh QR code. Unpair only devices you no longer use.

<a id="section-04"></a>

## 04 · Adjust orientation and zoom

In the regular app, tap the gear. Set **Screen orientation** to portrait, landscape or the device setting. **Panel zoom** ranges from 75% to 200% in 5% steps. At 100% the panel fits the screen. After zooming in, turn on pan mode and drag. Turn it off to use the controls.

![Adjust orientation and zoom](images/04-phone.png)

The app menu has its own language setting. Stock panel labels follow the Windows editor language. Your own text stays as entered. In Nano, choose orientation on the connection screen. Click the gear beside Nano in the Windows device list to lower resolution or FPS if playback stutters.

<a id="section-05"></a>

## 05 · Switch entire dashboards with profiles

Click the profile name at the top left. Start with **Landscape profile** (1280 × 632) or **Portrait profile** (800 × 1137) for an upright display. Switching profiles updates all connected devices.

![Switch entire dashboards with profiles](images/05-profiles.png)

Use **New profile** to copy your current setup before experimenting or start from a stock layout. Use ⋮ to rename a profile or delete an inactive one. Profiles store panels and actions together. Pairing and device orientation remain unchanged.

<a id="section-06"></a>

## 06 · Explore the editor and PC info

Tabs select panels. Layers are on the left, the canvas is in the middle and the inspector is on the right. Click empty space to see panel properties. Use **Canvas** to read the phone’s usable area or enter dimensions. All panels in a profile share one size.

![Explore the editor and PC info](images/06-desk.png)

On **PC info**, select the CPU label and inspect its data binding and units. Use a bar or ring for utilization, a graph for trends and the disk list for storage. A dash means a reading is missing. Check the host connection and whether the PC reports that metric.

<a id="section-07"></a>

## 07 · Add and style widgets

Open **Add widget**, search by name or expand a category, then click +. You can also right-click empty canvas space. Drag a widget to move it or drag its corner to resize it. Enable grid and object snapping to line up controls.

![Add and style widgets](images/07-widgets.png)

**Text and shapes** — Type a label or bind text to data. For a background card, set the shape’s color and corner radius, send it to the back and lock it.

**Images** — Pick a file, drag one from Explorer or paste a PNG or SVG. Drop onto an existing image to replace it. Set a tint or corner radius, or use an image URL with a refresh interval.

**Web view** — Enter a URL, zoom level and background preference. Enable live preview and click Preview in the widget properties. An opaque page can still cover a transparent background. Nano supports taps and scrolling without keyboard entry.

<a id="section-08"></a>

## 08 · Control media playback

Play a track or video on Windows. On **Media**, choose the app in the session list. Verify the title and artist, then use previous, play/pause and next. Drag the progress bar to seek.

![Control media playback](images/08-media.png)

Select the controls and progress bar separately to style them. Bind an image widget to album art. Missing metadata or disabled controls can mean the player does not expose them to Windows.

<a id="section-09"></a>

## 09 · Route audio and mix apps

On **Volume**, choose speakers for output and a microphone for input. Each selector can use a dropdown or radio list. Play audio in an app, move its fader and click its speaker icon to mute it.

![Route audio and mix apps](images/09-audio.png)

In **Settings → Edit audio devices**, shorten display names, reorder devices and hide unused outputs. In the app mixer properties, group sessions by output or show each output on its own tab to distinguish multiple routes for the same app.

<a id="section-10"></a>

## 10 · Connect Discord

Sign in to Discord for Windows. Open **Settings → Discord settings**. Enter the Client ID and Client Secret of a Discord developer application with RPC access. If you registered a redirect URI, enter the same URI.

![Connect Discord](images/10-rpc.png)

Click **Save and authorize** and review the request in Discord. Voice control requires `rpc`, `rpc.voice.read` and `rpc.voice.write`. If authorization fails, check the scopes and redirect URI. Keep the Client Secret private.

<a id="section-11"></a>

## 11 · Use voice controls and Discord triggers

Join a voice channel and check its name and member list. Toggle your microphone or headset, adjust input and output levels, or leave the channel. Hold PTT while speaking. Test soundboard buttons in a private test channel first because others can hear them.

![Use voice controls and Discord triggers](images/11-discord.png)

Choose avatars, names, status, faders and percentages in the member widget. The vertical list uses upright faders without names. For a **Discord trigger**, choose an action and select a voice channel to join, a channel to display or a server sound to play.

<a id="section-12"></a>

## 12 · Build a custom button

Open **Buttons → Add widget → Basic → Custom button**. Set a label and icon, then open the action editor. Add a program, a keystroke sequence, a file or a URL.

![Build a custom button](images/12-buttons.png)

For a first test, choose Run program and enter `calc.exe`. Save the actions and layout, then tap the button on Android. Calculator should open on the PC. Keystrokes go to the focused window, so check the target before sending them.

<a id="section-13"></a>

## 13 · Chain actions into a macro

Each press runs the steps from top to bottom. Use **Add action** to launch a program, wait 500 ms and send a shortcut. Increase the delay if the window opens slowly. A macro supports 32 steps, up to 30 seconds per delay and 60 seconds of delays in total.

![Chain actions into a macro](images/13-macro.png)

To control another widget, create an image or web view first. Select it as the target to change a URL, replace an image or restore defaults. You can also select an OBS scene. Click **Save actions**, then press Ctrl+S.

<a id="section-14"></a>

## 14 · Connect and control OBS Studio

On the same PC, open **Tools → WebSocket Server Settings** in OBS and enable the server. In Pin2Deck, open **Settings → Connect OBS Studio**. Match the port and password. The default field is 4455 on 127.0.0.1.

![Connect and control OBS Studio](images/14-obs.png)

After connection, expand OBS under Add widget. Set up scene switching, source visibility, the mixer, program preview and output status. Verify them with a test scene. Keep streaming and recording buttons apart to avoid an unintended broadcast.

<a id="section-15"></a>

## 15 · Manage themes, presets and backups

Under **Settings**, choose separate editor and client themes. Start with a palette or seed color, then adjust individual panel backgrounds and widget colors.

![Manage themes, presets and backups](images/15-settings.png)

**One panel** — Click empty space and save a preset. Open Presets to rename, delete, export or import one. You can also choose a preset when creating a panel with Ctrl+N.

**Entire profile** — Save, then export a backup before making major changes. Review an imported layout and press Ctrl+S to apply it. Inspect PowerShell or CMD commands before approval. If you copy the review prompt, remove private information before sharing it. Approve only actions you understand.

<a id="section-16"></a>

## 16 · Shortcuts and recovery

**Select and arrange** — Shift-click to select multiple items. Ctrl-click inside a group. Group with Ctrl+G and ungroup with Ctrl+Shift+G. Arrows move 1 px, Shift+arrows move 10 px. Ctrl+L locks or unlocks. `Ctrl+[` and `Ctrl+]` change layer order.

![Shortcuts and recovery](images/16-keys.png)

**Copy and navigate** — Use Ctrl+C or Ctrl+X, switch panels and press Ctrl+V. Ctrl+D duplicates. Zoom with Ctrl+wheel. Drag with the middle button or Space held down. Alt+/ fits the canvas.

**Recover** — Undo with Ctrl+Z and redo with Ctrl+Y or Ctrl+Shift+Z. Revert to the last save only to discard all pending layout changes. If the phone is out of sync, check Ctrl+S, the active profile and the device connection in that order.
