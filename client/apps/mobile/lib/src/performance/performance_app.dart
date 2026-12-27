import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import 'frame_report.dart';
import 'panels.dart';

const _trialDuration = Duration(seconds: 15);
typedef _PanelChange = ({int from, int to, bool firstVisit});

enum _Trial {
  swipe('패널 넘기기', '패널을 좌우로 계속 넘기세요.', 0),
  slider('슬라이더 드래그', '음량 슬라이더를 좌우로 계속 움직이세요.', 1),
  imageScroll('이미지 목록 스크롤', '참여자 목록을 위아래로 계속 스크롤하세요.', 2),
  update('수치와 그래프 갱신', '화면을 조작하지 않고 갱신을 확인하세요.', 0);

  const _Trial(this.label, this.instruction, this.page);

  final String label;
  final String instruction;
  final int page;
}

class PerformanceApp extends StatelessWidget {
  const PerformanceApp({super.key, this.preparePanels = true});

  final bool preparePanels;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Pin2Deck 성능 시험',
    debugShowCheckedModeBanner: false,
    scrollBehavior: const MaterialScrollBehavior().copyWith(overscroll: false),
    theme: ThemeData(
      brightness: Brightness.dark,
      colorSchemeSeed: const Color(0xFF76DABB),
      scaffoldBackgroundColor: const Color(0xFF111918),
      visualDensity: VisualDensity.compact,
    ),
    home: _PerformanceScreen(preparePanels: preparePanels),
  );
}

class _PerformanceScreen extends StatefulWidget {
  const _PerformanceScreen({required this.preparePanels});

  final bool preparePanels;

  @override
  State<_PerformanceScreen> createState() => _PerformanceScreenState();
}

class _PerformanceScreenState extends State<_PerformanceScreen> {
  static const _labels = ['PC 성능', '음량', '참여자'];

  final _panelSurface = GlobalKey();
  int _page = 0;
  double _swipeDistance = 0;
  String? _status;
  late bool _preparing = widget.preparePanels;
  final _visitedPanels = {0};
  Map<int, _PanelChange>? _swipeFrames;

  @override
  void initState() {
    super.initState();
    if (_preparing) {
      SchedulerBinding.instance.addPostFrameCallback((_) => _preparePanels());
    }
  }

  Future<void> _preparePanels() async {
    final timer = Stopwatch()..start();
    try {
      for (final page in [1, 2]) {
        if (!mounted) return;
        setState(() => _page = page);
        await SchedulerBinding.instance.endOfFrame;
        if (!mounted) return;
        final boundary =
            _panelSurface.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
        // 이미지에는 실제 패널을 그리고, 캡처는 바로 해제한다.
        final image = await boundary.toImage(
          pixelRatio: View.of(context).devicePixelRatio,
        );
        image.dispose();
      }
      debugPrint('Pin2DeckPerfReady ${timer.elapsedMilliseconds}ms');
    } on Exception catch (error) {
      debugPrint('Pin2DeckPerfReady ${error.runtimeType}');
    } finally {
      if (mounted) {
        setState(() {
          _page = 0;
          _preparing = false;
        });
      }
    }
  }

  Future<void> _measure(_Trial trial) async {
    final refreshRate = View.of(context).display.refreshRate;
    if (!refreshRate.isFinite || refreshRate <= 0) {
      await _showResult(trial, '기기의 화면 주사율을 확인할 수 없습니다.');
      return;
    }
    setState(() {
      _page = trial.page;
      _visitedPanels.add(_page);
      _status = '측정 준비 중…';
    });
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;

    final scheduler = SchedulerBinding.instance;
    final timings = <FrameTiming>[];
    final TimingsCallback collect = timings.addAll;
    scheduler.addTimingsCallback(collect);
    String summary;
    try {
      setState(() => _status = trial.instruction);
      await scheduler.endOfFrame.timeout(const Duration(seconds: 3));
      final start = scheduler.platformDispatcher.frameData.frameNumber;
      if (trial == _Trial.swipe) _swipeFrames = {};
      await Future<void>.delayed(_trialDuration);
      if (!mounted) return;

      setState(() => _status = '결과 집계 중…');
      await scheduler.endOfFrame.timeout(const Duration(seconds: 3));
      final end = scheduler.platformDispatcher.frameData.frameNumber;
      // 출시 모드에서는 프레임 정보가 약 1초 간격으로 묶여 도착한다.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (!mounted) return;

      final frames = timings
          .where(
            (timing) => timing.frameNumber > start && timing.frameNumber < end,
          )
          .toList();
      if (frames.isEmpty) {
        summary = '기록된 프레임이 없습니다. 다시 측정하세요.';
      } else {
        final report = FrameReport(frames, refreshRate);
        final log = jsonEncode({
          'trial': trial.name,
          'mode': kReleaseMode
              ? 'release'
              : kProfileMode
              ? 'profile'
              : 'debug',
          'seconds': _trialDuration.inSeconds,
          ...report.toJson(),
        });
        debugPrint('Pin2DeckPerf $log');
        _logPanelFrames(frames);
        summary = _summary(report);
      }
    } on TimeoutException {
      summary = '화면 갱신을 기다리다 측정을 중단했습니다.';
    } finally {
      scheduler.removeTimingsCallback(collect);
      _swipeFrames = null;
      if (mounted) setState(() => _status = null);
    }
    if (mounted) await _showResult(trial, summary);
  }

  Future<void> _showResult(_Trial trial, String summary) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(trial.label),
      content: Text(summary),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('닫기'),
        ),
      ],
    ),
  );

  String _summary(FrameReport report) {
    String ms(Duration duration) =>
        (duration.inMicroseconds / 1000).toStringAsFixed(2);
    String row(String label, DurationStats stats) =>
        '$label  ${ms(stats.p95)} / ${ms(stats.max)} ms';

    return [
      '${report.refreshRate.toStringAsFixed(1)} Hz · ${report.frameCount}프레임',
      '프레임 예산 초과 ${report.overBudget}프레임',
      '',
      '95백분위수 / 최대',
      row('빌드', report.build),
      row('래스터', report.raster),
      row('전체 지연', report.total),
    ].join('\n');
  }

  void _finishSwipe(DragEndDetails _) {
    if (_swipeDistance.abs() < 48) return;
    final direction = _swipeDistance < 0 ? 1 : -1;
    final nextPage = (_page + direction).clamp(0, _labels.length - 1);
    _showPage(nextPage);
  }

  void _showPage(int nextPage) {
    if (nextPage == _page) return;
    final from = _page;
    final firstVisit = _visitedPanels.add(nextPage);
    setState(() => _page = nextPage);

    final frames = _swipeFrames;
    if (frames != null) {
      final scheduler = SchedulerBinding.instance;
      scheduler.addPostFrameCallback((_) {
        frames[scheduler.platformDispatcher.frameData.frameNumber] = (
          from: from,
          to: nextPage,
          firstVisit: firstVisit,
        );
      });
    }
  }

  void _logPanelFrames(List<FrameTiming> timings) {
    final frames = _swipeFrames;
    if (frames == null) return;
    for (final frame in timings) {
      final change = frames[frame.frameNumber];
      if (change == null) continue;
      final log = jsonEncode({
        'from': change.from,
        'to': change.to,
        'firstVisit': change.firstVisit,
        'buildUs': frame.buildDuration.inMicroseconds,
        'rasterUs': frame.rasterDuration.inMicroseconds,
        'totalUs': frame.totalSpan.inMicroseconds,
      });
      debugPrint('Pin2DeckPanelFrame $log');
    }
  }

  Widget _buildDashboard(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  for (var index = 0; index < _labels.length; index++)
                    TextButton(
                      onPressed: _status == null
                          ? () => _showPage(index)
                          : null,
                      child: Text(
                        _labels[index],
                        style: TextStyle(
                          fontWeight: index == _page
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                  const Spacer(),
                  if (_status case final String status)
                    Flexible(
                      flex: 3,
                      child: Text(status, overflow: TextOverflow.ellipsis),
                    )
                  else
                    PopupMenuButton<_Trial>(
                      tooltip: '프레임 시간 측정',
                      onSelected: _measure,
                      itemBuilder: (context) => [
                        for (final trial in _Trial.values)
                          PopupMenuItem(value: trial, child: Text(trial.label)),
                      ],
                      child: const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text('측정'),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onHorizontalDragStart: (_) => _swipeDistance = 0,
                onHorizontalDragUpdate: (details) =>
                    _swipeDistance += details.delta.dx,
                onHorizontalDragEnd: _finishSwipe,
                // 패널을 처음 열 때 다시 배치하지 않도록 화면 크기로 유지한다.
                child: RepaintBoundary(
                  key: _panelSurface,
                  child: IndexedStack(
                    index: _page,
                    sizing: StackFit.expand,
                    children: [
                      OverviewPanel(active: _page == 0),
                      const VolumePanel(),
                      const ParticipantsPanel(),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dashboard = _buildDashboard(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: _preparing,
          child: IgnorePointer(ignoring: _preparing, child: dashboard),
        ),
        if (_preparing)
          ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: const Center(
              child: Text(
                '패널 준비 중…',
                textDirection: TextDirection.ltr,
                style: TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
          ),
      ],
    );
  }
}
