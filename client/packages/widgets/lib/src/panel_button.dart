import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pin2deck_core/pin2deck_core.dart';

class PanelButton extends StatefulWidget {
  const PanelButton({
    super.key,
    required this.id,
    required this.label,
    required this.icon,
    required this.background,
    required this.foreground,
    required this.textSize,
    required this.scale,
    required this.command,
    required this.result,
  });

  final String id;
  final String label;
  final Object? icon;
  final Color background;
  final Color foreground;
  final double textSize;
  final double scale;
  final bool Function(Command)? command;
  final Object? result;

  @override
  State<PanelButton> createState() => _PanelButtonState();
}

class _PanelButtonState extends State<PanelButton> {
  bool _pending = false;
  bool? _success;
  Timer? _timer;
  int? _failedStep;

  bool _isRunning(Object? result) => switch (result) {
    {'running': true} => true,
    _ => false,
  };

  @override
  void didUpdateWidget(PanelButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.result, widget.result)) {
      if (widget.result case {'running': true} when _pending) {
        _timer?.cancel();
        _timer = Timer(const Duration(seconds: 95), () => _display(false));
      } else if (widget.result case {
        'ok': final bool ok,
      } when _pending || _isRunning(oldWidget.result)) {
        final result = widget.result as JsonObject;
        _failedStep = result['step'] is int ? result['step'] as int : null;
        _display(ok);
      } else if (oldWidget.result case {
        'running': true,
      } when widget.result == null) {
        _display(false);
      }
    }
  }

  void _display(bool ok) {
    _timer?.cancel();
    setState(() {
      _pending = false;
      _success = ok;
    });
    _timer = Timer(
      const Duration(seconds: 2),
      () => setState(() => _success = null),
    );
  }

  void _run() {
    _timer?.cancel();
    final sent = widget.command?.call(
      Command(name: 'action.run', args: {'buttonId': widget.id}),
    );
    if (sent != true) {
      _display(false);
      return;
    }
    setState(() {
      _pending = true;
      _success = null;
      _failedStep = null;
    });
    _timer = Timer(const Duration(seconds: 5), () => _display(false));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final running = _isRunning(widget.result);
    final icon = switch (widget.icon) {
      'launch' => Icons.rocket_launch_outlined,
      'keyboard' => Icons.keyboard_alt_outlined,
      'file' => Icons.folder_open_outlined,
      'link' => Icons.link,
      'play' => Icons.play_arrow_rounded,
      'power' => Icons.power_settings_new,
      _ => null,
    };
    final status = _pending || running
        ? switch (widget.result) {
            {
              'running': true,
              'step': final int step,
              'total': final int total,
            } =>
              tr('Running {p0}/{p1}', [step, total]),
            _ => tr('Running'),
          }
        : switch (_success) {
            true => tr('Completed'),
            false => switch (_failedStep) {
              final int step when step > 0 => tr('Step {p0} failed', [step]),
              _ => tr('Execution failed'),
            },
            null => null,
          };
    return Material(
      color: widget.background,
      borderRadius: BorderRadius.circular(16 * widget.scale),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.command == null || _pending || running ? null : _run,
        child: Padding(
          padding: EdgeInsets.all(14 * widget.scale),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null)
                    Icon(
                      icon,
                      color: widget.foreground,
                      size: 46 * widget.scale,
                    ),
                  Text(
                    widget.label,
                    style: TextStyle(
                      color: widget.foreground,
                      fontSize: widget.textSize,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (status != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        status,
                        style: TextStyle(
                          color: widget.foreground,
                          fontSize: 21 * widget.scale,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
