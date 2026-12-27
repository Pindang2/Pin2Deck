import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

class OverviewPanel extends StatefulWidget {
  const OverviewPanel({super.key, required this.active});

  final bool active;

  @override
  State<OverviewPanel> createState() => _OverviewPanelState();
}

class _OverviewPanelState extends State<OverviewPanel> {
  static const _historySize = 40;
  List<double> _history = List.generate(_historySize, _cpuAt);
  int _tick = _historySize - 1;
  Timer? _timer;

  static double _cpuAt(int tick) =>
      44 + 24 * math.sin(tick * .35) + 12 * math.sin(tick * 1.8);

  @override
  void initState() {
    super.initState();
    _updateTimer();
  }

  @override
  void didUpdateWidget(covariant OverviewPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _updateTimer();
  }

  void _updateTimer() {
    _timer?.cancel();
    if (!widget.active) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() {
        _tick++;
        _history = [..._history.skip(1), _cpuAt(_tick)];
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final ram = 4.5 + .4 * math.sin(_tick * .44);
    return ListView(
      primary: false,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'CPU  ${_history.last.round()}%',
                style: text.headlineSmall,
              ),
            ),
            Expanded(
              child: Text(
                'RAM  ${ram.toStringAsFixed(1)} / 8 GB',
                style: text.headlineSmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text('최근 40초 CPU 사용률', style: text.titleSmall),
        const SizedBox(height: 8),
        RepaintBoundary(
          child: SizedBox(
            height: 116,
            child: CustomPaint(
              painter: _UsageChart(_history, colors.primary, colors.outline),
            ),
          ),
        ),
      ],
    );
  }
}

class _UsageChart extends CustomPainter {
  const _UsageChart(this.samples, this.lineColor, this.gridColor);

  final List<double> samples;
  final Color lineColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = gridColor.withValues(alpha: .35);
    for (var index = 0; index <= 4; index++) {
      final y = size.height * index / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final trace = Path()..moveTo(0, size.height * (1 - samples.first / 100));
    final step = size.width / (samples.length - 1);
    for (var index = 1; index < samples.length; index++) {
      trace.lineTo(index * step, size.height * (1 - samples[index] / 100));
    }
    canvas.drawPath(
      trace,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _UsageChart oldDelegate) =>
      oldDelegate.samples != samples ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.gridColor != gridColor;
}

class VolumePanel extends StatefulWidget {
  const VolumePanel({super.key});

  @override
  State<VolumePanel> createState() => _VolumePanelState();
}

class _VolumePanelState extends State<VolumePanel> {
  static const _labels = ['브라우저', '음악', 'Discord', '게임', '시스템', '편집기'];
  final _volumes = [
    for (final value in <double>[68, 42, 85, 34, 24, 55]) ValueNotifier(value),
  ];

  @override
  void dispose() {
    for (final volume in _volumes) {
      volume.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      primary: false,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      itemCount: _labels.length,
      itemExtent: 52,
      itemBuilder: (context, index) => ValueListenableBuilder(
        valueListenable: _volumes[index],
        builder: (context, value, _) => Row(
          children: [
            SizedBox(width: 88, child: Text(_labels[index])),
            Expanded(
              child: Semantics(
                label: '${_labels[index]} 음량',
                child: Slider(
                  value: value,
                  max: 100,
                  onChanged: (value) => _volumes[index].value = value,
                ),
              ),
            ),
            SizedBox(
              width: 44,
              child: Text('${value.round()}%', textAlign: TextAlign.right),
            ),
          ],
        ),
      ),
    );
  }
}

class ParticipantsPanel extends StatelessWidget {
  const ParticipantsPanel({super.key});

  static const _names = [
    '하늘',
    '소라',
    '은별',
    '여울',
    '보리',
    '나무',
    '단비',
    '미소',
    '새벽',
    '해솔',
    '여름',
    '푸름',
    '온유',
    '고요',
    '아람',
    '겨울',
    '솔비',
    '별하',
    '바다',
    '하람',
    '라온',
    '마루',
    '다온',
    '하늬',
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return GridView.builder(
      primary: false,
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 244,
        mainAxisExtent: 60,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
      ),
      itemCount: _names.length,
      itemBuilder: (context, index) => ColoredBox(
        color: colors.surfaceContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Image.asset(
                'assets/performance/avatar-fixtures/$index.webp',
                width: 38,
                height: 38,
                cacheWidth: 76,
                cacheHeight: 76,
                filterQuality: FilterQuality.low,
                excludeFromSemantics: true,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_names[index]),
                    Text(
                      index % 7 == 0
                          ? '말하는 중'
                          : index % 5 == 0
                          ? '마이크 꺼짐'
                          : '대기 중',
                      style: Theme.of(context).textTheme.bodySmall,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
