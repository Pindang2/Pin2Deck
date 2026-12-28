import 'package:pin2deck_core/pin2deck_core.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'editor_rpc.dart';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

typedef AdbDevice = ({String serial, String name});
typedef _BundledApk = ({
  String appId,
  String label,
  File file,
  String downloadName,
});

Future<void> showAndroidInstallDialog(
  BuildContext context,
  EditorRpc rpc, {
  VoidCallback? onInvite,
}) => showDialog<void>(
  context: context,
  builder: (_) => AndroidInstallDialog(rpc: rpc, onInvite: onInvite),
);

enum _AndroidPackage {
  standard(
    'Pin2Deck',
    'app-release.apk',
    'Pin2Deck-universal.apk',
    'Pin2Deck-test.apk',
  ),
  nano(
    'Pin2Deck Nano (Android 4.0 or later)',
    'Pin2Deck-Nano.apk',
    'Pin2Deck-Nano.apk',
    'Pin2Deck-Nano-test.apk',
  );

  const _AndroidPackage(
    this._label,
    this.bundledName,
    this.downloadName,
    this.testName,
  );

  final String _label;
  String get label => tr(_label);
  final String bundledName;
  final String downloadName;
  final String testName;

  String get appId =>
      this == standard ? 'com.pin2deck.pin2deck_mobile' : 'com.pin2deck.nano';

  _BundledApk? findIn(Uri directory) {
    final testApk = File.fromUri(directory.resolve(testName));
    if (testApk.existsSync()) {
      return (
        appId: '$appId.debug',
        label: tr('{p0} · Test build', [label]),
        file: testApk,
        downloadName: testName,
      );
    }
    final releaseApk = File.fromUri(directory.resolve(bundledName));
    if (!releaseApk.existsSync()) return null;
    return (
      appId: appId,
      label: label,
      file: releaseApk,
      downloadName: downloadName,
    );
  }
}

class AndroidInstallDialog extends StatefulWidget {
  const AndroidInstallDialog({super.key, required this.rpc, this.onInvite});
  final EditorRpc rpc;
  final VoidCallback? onInvite;

  @override
  State<AndroidInstallDialog> createState() => _AndroidInstallDialogState();
}

class _AndroidInstallDialogState extends State<AndroidInstallDialog> {
  final _androidDirectory = File(
    Platform.resolvedExecutable,
  ).parent.uri.resolve('android/');
  late final _packages = [
    for (final app in _AndroidPackage.values) ?app.findIn(_androidDirectory),
  ];
  late _BundledApk _package = _packages.first;
  bool get _hasApk => _packages.isNotEmpty;
  late final AndroidAdb? _adb = _hasApk ? AndroidAdb.find() : null;
  List<AdbDevice> _devices = const [];
  bool _searching = false;
  bool _busy = false;
  bool _autoConnect = false;
  String? _searchMessage;
  String? _result;

  @override
  void initState() {
    super.initState();
    unawaited(_searchDevices());
  }

  Future<void> _searchDevices() async {
    final adb = _adb;
    if (adb == null || _searching || _busy) return;
    setState(() {
      _searching = true;
      _searchMessage = null;
      _devices = const [];
    });
    try {
      final status = await adb.devices();
      if (!mounted) return;
      _devices = status.devices;
      _searchMessage = status.unauthorized
          ? tr('Allow USB debugging on your phone and scan again.')
          : _devices.isEmpty
          ? tr('No devices connected via ADB.')
          : null;
    } on Exception {
      _searchMessage = tr('Could not scan for ADB devices.');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _export() async {
    if (_busy) return;
    final package = _package;
    setState(() {
      _busy = true;
      _result = null;
    });
    try {
      final location = await getSaveLocation(
        suggestedName: package.downloadName,
        acceptedTypeGroups: [
          XTypeGroup(label: tr('Android installer'), extensions: ['apk']),
        ],
      );
      if (!mounted || location == null) return;
      await package.file.copy(location.path);
      _result = tr('APK saved. Transfer it to your phone and install it.');
    } on Exception {
      _result = tr('Could not save the APK.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect(AdbDevice device) async {
    setState(() {
      _busy = true;
      _result = tr('Connecting to Windows host');
    });
    try {
      final success = await _adb!.pair(device.serial, _package.appId, () async {
        widget.onInvite?.call();
        final reply = await widget.rpc.request('editor.devices.adb');
        return reply['payload'] as String?;
      });
      _result = success
          ? tr('Connected · {p0}', [device.name])
          : tr(
              'Could not connect to the host. Check that both devices are on the same network.',
            );
    } on Exception {
      _result = tr(
        'ADB pairing unavailable. Update the app or scan the QR code.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _install(AdbDevice device) async {
    final adb = _adb;
    if (adb == null || _busy || _searching) return;
    final package = _package;
    setState(() {
      _busy = true;
      _result = tr('Installing on {p0}…', [device.name]);
    });
    try {
      final error = await adb.install(device, package.file);
      if (mounted && error == null && _autoConnect) {
        await _connect(device);
        return;
      }
      _result =
          error ??
          tr('Installed on {p0}. Open the app on your phone.', [device.name]);
    } on TimeoutException {
      _result = tr(
        'Installation timed out. Check the installation status on your phone.',
      );
    } on Exception {
      _result = tr('ADB installation failed. Check the device connection.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: !_busy,
    child: AlertDialog(
      title: Text(tr('Install Pin2Deck on your phone')),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _hasApk
                  ? tr(
                      'Choose an app. Save the APK and transfer it to your phone or install it directly via ADB.',
                    )
                  : tr(
                      'This Windows build does not include an APK. Open a separately downloaded Pin2Deck APK on your phone to install it.',
                    ),
            ),
            if (_hasApk) ...[
              const SizedBox(height: 8),
              DropdownButton<_BundledApk>(
                value: _package,
                items: [
                  for (final package in _packages)
                    DropdownMenuItem(
                      value: package,
                      child: Text(package.label),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (package) {
                        if (package != null) {
                          setState(() {
                            _package = package;
                            _result = null;
                          });
                        }
                      },
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _export,
                icon: const Icon(Icons.download_outlined),
                label: Text(tr('Save APK')),
              ),
            ],
            if (_hasApk) ...[
              const Divider(height: 24),
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    tr('Install via ADB'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  if (_adb != null)
                    TextButton(
                      onPressed: _busy || _searching ? null : _searchDevices,
                      child: Text(tr('Scan again')),
                    ),
                ],
              ),
              Text(
                _adb == null
                    ? tr(
                        'ADB was not found. Install Android SDK Platform-Tools and reopen this window.',
                      )
                    : tr(
                        'Enable USB debugging on your phone, allow the connection and select a device.',
                      ),
              ),
              if (_devices.isNotEmpty)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(tr('Connect after installation')),
                  value: _autoConnect,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _autoConnect = v == true),
                ),
              if (_searching) const LinearProgressIndicator(),
              if (_searchMessage case final message?) Text(message),
              for (final device in _devices)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(device.name),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(device.serial),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            icon: const Icon(Icons.link),
                            onPressed: _busy ? null : () => _connect(device),
                            label: Text(tr('Connect via ADB')),
                          ),
                          FilledButton(
                            onPressed: _busy ? null : () => _install(device),
                            child: Text(tr('Install')),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
            if (_result case final result?) ...[
              const SizedBox(height: 12),
              Semantics(liveRegion: true, child: Text(result)),
            ],
            const SizedBox(height: 12),
            Text(
              tr(
                'ADB replaces QR scanning. Both devices must be on the same network.',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
      ],
    ),
  );
}

class AndroidAdb {
  const AndroidAdb(this.path, {this.arguments = const []});
  final List<String> arguments;

  final String path;

  static AndroidAdb? find() {
    final env = Platform.environment;
    final directories = [
      if (env['ANDROID_HOME'] case final dir?) '$dir/platform-tools',
      if (env['ANDROID_SDK_ROOT'] case final dir?) '$dir/platform-tools',
      if (env['LOCALAPPDATA'] case final dir?)
        '$dir/Android/Sdk/platform-tools',
      ...?env['PATH']?.split(';'),
    ];
    for (final directory in directories) {
      final path = directory.trim().replaceAll('"', '');
      if (path.isEmpty) continue;
      final file = File('$path/adb.exe');
      if (file.isAbsolute && file.existsSync()) return AndroidAdb(file.path);
    }
    return null;
  }

  Future<({List<AdbDevice> devices, bool unauthorized})> devices() async {
    final result = await _run(['devices', '-l'], const Duration(seconds: 8));
    if (result.exitCode != 0) throw const FormatException('adb devices failed');
    final devices = <AdbDevice>[];
    var unauthorized = false;
    for (final line in const LineSplitter().convert(result.output)) {
      final columns = line.trim().split(RegExp(r'\s+'));
      if (columns.length < 2) continue;
      if (columns[1] == 'unauthorized') unauthorized = true;
      if (columns[1] != 'device') continue;
      final serial = columns.first;
      final model = columns
          .skip(2)
          .where((column) => column.startsWith('model:'))
          .firstOrNull
          ?.substring('model:'.length);
      devices.add((serial: serial, name: model ?? tr('Android device')));
    }
    return (devices: devices, unauthorized: unauthorized);
  }

  Future<String?> install(AdbDevice device, File apk) async {
    final result = await _run([
      '-s',
      device.serial,
      'install',
      '-r',
      apk.absolute.path,
    ], const Duration(minutes: 2));
    if (result.exitCode == 0) return null;
    final output = result.output;
    if (output.contains('INSTALL_FAILED_NO_MATCHING_ABIS')) {
      return tr('Unsupported Android architecture.');
    }
    if (output.contains('INSTALL_FAILED_VERSION_DOWNGRADE')) {
      return tr('A newer build is already installed.');
    }
    if (output.contains('INSTALL_FAILED_UPDATE_INCOMPATIBLE')) {
      return tr(
        'Cannot update because the APK signature differs from the installed version of Pin2Deck.',
      );
    }
    return tr(
      'ADB installation failed. Check the connection and installation permissions.',
    );
  }

  Future<bool> pair(
    String serial,
    String package,
    Future<String?> Function() invite,
  ) async {
    final base = package.replaceFirst(RegExp(r'\.debug$'), '');
    final activity = switch (base) {
      'com.pin2deck.nano' => 'NanoActivity',
      'com.pin2deck.pin2deck_mobile' => 'MainActivity',
      _ => throw const FormatException('Unknown app'),
    };
    if (package != base && package != '$base.debug') {
      throw const FormatException();
    }
    final uri = 'content://$package.adb';
    Future<String> shell(List<String> args, {String? input}) async {
      final result = await _run(
        ['-s', serial, 'shell', '-T', ...args],
        const Duration(seconds: 12),
        input: input,
      );
      if (result.exitCode != 0 ||
          result.output.contains('Error:') ||
          result.output.contains('Error while accessing provider')) {
        throw const FormatException('ADB request failed');
      }
      return result.output;
    }

    Future<String> status() =>
        shell(['content', 'call', '--uri', uri, '--method', 'status']);
    await shell([
      'am',
      'start',
      '-W',
      '--activity-single-top',
      '-n',
      '$package/$base.$activity',
    ]);
    final timer = Stopwatch()..start();
    while (!(await status()).contains('receiver=pin2deck_ready')) {
      if (timer.elapsed.inSeconds >= 10) {
        throw TimeoutException('App unavailable');
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    final payload = await invite();
    if (payload == null ||
        payload.isEmpty ||
        utf8.encode(payload).length > 16384) {
      throw const FormatException('Invalid invitation');
    }
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    await shell(['content', 'write', '--uri', '$uri/pair/$id'], input: payload);
    timer.reset();
    do {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final reply = await status();
      if (reply.contains('state=${id}_connected')) return true;
      if (reply.contains('state=${id}_failed')) return false;
    } while (timer.elapsed.inSeconds < 20);
    return false;
  }

  Future<({int exitCode, String output})> _run(
    List<String> arguments,
    Duration timeout, {
    String? input,
  }) async {
    // A newly spawned ADB daemon inherits this directory and can outlive the
    // editor. Keep it outside the tree Velopack needs to rename.
    final process = await Process.start(
      path,
      [...this.arguments, ...arguments],
      workingDirectory: Platform.environment['SystemRoot'] ??
          Directory.systemTemp.path,
    );
    if (input != null) process.stdin.add(utf8.encode(input));
    await process.stdin.close();
    const decoder = Utf8Decoder(allowMalformed: true);
    final (exitCode, stdout, stderr) =
        await (
          process.exitCode,
          process.stdout.transform(decoder).join(),
          process.stderr.transform(decoder).join(),
        ).wait.timeout(
          timeout,
          onTimeout: () {
            process.kill();
            throw TimeoutException('adb did not finish', timeout);
          },
        );
    return (exitCode: exitCode, output: '$stdout\n$stderr');
  }
}
