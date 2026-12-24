import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/academic_term.dart';
import '../../core/models/course.dart';
import '../../core/models/exam_data.dart';
import '../../core/models/schedule_data.dart';
import '../../core/schedule/sync_window.dart';
import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../data/academic_service.dart';
import '../../data/captcha_ocr.dart';
import '../../data/schedule_api.dart';
import '../schedule/captcha_sheet.dart';

part 'academic_results.dart';

class AcademicPage extends StatelessWidget {
  const AcademicPage({super.key, this.exams = true});

  final bool exams;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<SettingsStore>();
    final service = context.read<AcademicService>();
    return DefaultTabController(
      initialIndex: exams ? 0 : 1,
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('教务查询'),
          bottom: const TabBar(
            tabs: [
              Tab(text: '考试安排'),
              Tab(text: '学期课表'),
            ],
          ),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1080),
              child: TabBarView(
                children: [
                  for (final isExam in [true, false])
                    _QueryTab(
                      key: ValueKey((store, store.revision, service, isExam)),
                      exams: isExam,
                      store: store,
                      revision: store.revision,
                      service: service,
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

class _QueryTab extends StatefulWidget {
  const _QueryTab({
    required super.key,
    required this.exams,
    required this.store,
    required this.revision,
    required this.service,
  });

  final bool exams;
  final SettingsStore store;
  final int revision;
  final AcademicService service;

  @override
  State<_QueryTab> createState() => _QueryTabState();
}

class _QueryTabState extends State<_QueryTab>
    with AutomaticKeepAliveClientMixin {
  String _current = AcademicTerm.current(DateTime.now());
  late String _semester = _current;
  int? _week;
  ExamData? _exams;
  ScheduleData? _schedule;
  String? _notice;
  bool _busy = false;
  int _request = 0;

  @override
  bool get wantKeepAlive => true;

  bool get _ownsSession => mounted && widget.store.revision == widget.revision;

  @override
  void initState() {
    super.initState();
    widget.service.addListener(_readCache);
    if (widget.exams) {
      _exams = widget.service.cachedExams(_semester);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_ownsSession && _semester == _current) _query(silent: true);
      });
    }
  }

  @override
  void dispose() {
    widget.service.removeListener(_readCache);
    super.dispose();
  }

  void _readCache() {
    if (!_ownsSession) return;
    final current = AcademicTerm.current(DateTime.now());
    if (_current != current) {
      final follow = _semester == _current;
      setState(() => _current = current);
      if (follow) _select(current);
    }
    if (!widget.exams && _schedule == null) return;
    final data = widget.service.cachedExams(_semester);
    // Keep live admission numbers and notes when reloading the same snapshot.
    if (data != null &&
        data.semester == _semester &&
        (_exams == null || data.queriedAt.isAfter(_exams!.queriedAt))) {
      setState(() {
        _exams = data;
        if (widget.exams) _notice = null;
      });
    }
  }

  void _select(String semester, {int? week}) {
    if (semester == _semester && week == _week) return;
    setState(() {
      // Invalidate callbacks even when switching away and back mid-request.
      _request++;
      _busy = false;
      _notice = null;
      _semester = semester;
      _week = week;
      _exams = widget.exams ? widget.service.cachedExams(semester) : null;
      _schedule = null;
    });
  }

  Future<void> _query({bool silent = false}) async {
    if (!_ownsSession || _busy) return;
    final request = ++_request;
    final semester = _semester;
    final previous = _exams?.queriedAt;
    bool active() => _ownsSession && request == _request;
    var cancelled = false;
    Future<int?> ask(CaptchaChallenge challenge, String? notice) async {
      if (!active() || cancelled) return null;
      // Use the existing on-device reader only for a user-initiated login.
      // A rejected answer goes directly to manual entry on the next image.
      if (notice == null && CaptchaOcr.isSupported) {
        final recognized = await CaptchaOcr.solve(challenge.imageBytes);
        if (!active()) return null;
        if (recognized != null) return recognized;
      }
      if (!mounted) return null;
      final answer = await showCaptchaSheet(
        context,
        challenge,
        notice: notice == null ? null : '请重新输入验证码',
      );
      cancelled = answer == null;
      return active() ? answer : null;
    }

    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      if (widget.exams) {
        final data = await widget.service.queryExams(
          semester,
          captcha: silent ? null : ask,
        );
        if (!active() || cancelled) return;
        if (data == null || data.semester != semester) {
          _notice = silent ? '自动查询未完成，可手动刷新' : '查询未完成，请稍后重试';
        } else {
          _exams = data;
        }
      } else {
        final data = await widget.service.querySchedule(
          semester,
          week: _week,
          captcha: ask,
        );
        if (!active() || cancelled) return;
        if (data.semester != semester) {
          _notice = '返回的学期不符，请重新查询';
        } else {
          _schedule = data;
          _exams ??= widget.service.cachedExams(semester);
        }
      }
    } catch (error) {
      if (active()) _notice = _failureMessage(error);
    } finally {
      if (active()) {
        setState(() {
          _busy = false;
          if (silent && _exams?.queriedAt != previous) _notice = null;
          if (cancelled) _notice = '已取消查询';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final panel = _panel(context);
    final results = widget.exams
        ? _examResults(_exams, _busy)
        : _scheduleResults(_schedule, _week, _busy, _exams, widget.store);
    return LayoutBuilder(
      builder: (context, constraints) {
        const padding = EdgeInsets.fromLTRB(16, 12, 16, 28);
        if (constraints.maxWidth < 800) {
          return ListView(
            padding: padding,
            children: [panel, const SizedBox(height: 18), ...results],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 368,
              child: SingleChildScrollView(padding: padding, child: panel),
            ),
            Expanded(
              child: ListView(padding: padding, children: results),
            ),
          ],
        );
      },
    );
  }

  Widget _panel(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final year = int.parse(_semester.substring(0, 4));
    final term = _semester.endsWith('1') ? 1 : 2;
    final hasData = _exams != null || _schedule != null;
    InputDecoration filter(String label) => InputDecoration(
      labelText: label,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
    );
    return Card(
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: DropdownButtonFormField<int>(
                    key: ValueKey('year-$year'),
                    initialValue: year,
                    decoration: filter('学年'),
                    isExpanded: true,
                    items: [
                      for (var y = year + 2; y >= year - 10; y--)
                        if (y >= 1000 && y < 9999)
                          DropdownMenuItem(
                            value: y,
                            child: Text('$y-${y + 1}'),
                          ),
                    ],
                    onChanged: (y) {
                      if (y != null) _select('$y-${y + 1}-$term');
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<int>(
                    key: ValueKey('term-$term'),
                    initialValue: term,
                    isExpanded: true,
                    decoration: filter('学期'),
                    items: const [
                      DropdownMenuItem(value: 1, child: Text('上学期')),
                      DropdownMenuItem(value: 2, child: Text('下学期')),
                    ],
                    onChanged: (t) {
                      if (t != null) _select('$year-${year + 1}-$t');
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [
                for (final (delta, label) in [
                  (-1, '上学期'),
                  (0, '本学期'),
                  (1, '下学期'),
                ])
                  ChoiceChip(
                    showCheckmark: false,
                    selected: _semester == AcademicTerm.shift(_current, delta),
                    label: Text(label),
                    onSelected: (_) =>
                        _select(AcademicTerm.shift(_current, delta)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (widget.exams) ...[
              Text('上次成功查询 · 北京时间', style: theme.textTheme.labelLarge),
              Text(
                _exams == null ? '暂无缓存' : _stamp(_exams!.queriedAt),
                style: theme.textTheme.titleLarge?.copyWith(
                  color: colors.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              const Text('每天自动查询本学期。考试安排可能变动，请以教务系统最新通知为准。'),
            ] else ...[
              DropdownButtonFormField<int>(
                key: ValueKey('week-$_week'),
                initialValue: _week ?? 0,
                decoration: const InputDecoration(labelText: '周次'),
                isExpanded: true,
                menuMaxHeight: 360,
                items: [
                  const DropdownMenuItem(value: 0, child: Text('全部周')),
                  for (var w = 1; w <= 53; w++)
                    DropdownMenuItem(value: w, child: Text('第 $w 周')),
                ],
                onChanged: (w) => _select(_semester, week: w == 0 ? null : w),
              ),
              const SizedBox(height: 12),
              const Text('只读预览，不会覆盖当前课表。时间均为北京时间。'),
            ],
            const SizedBox(height: 12),
            PrimaryButton(
              loading: _busy,
              icon: hasData ? Icons.refresh : Icons.search,
              label: _busy
                  ? '正在查询'
                  : hasData
                  ? '手动刷新'
                  : widget.exams
                  ? '查询考试'
                  : '查询课表',
              onPressed: _query,
            ),
            if (_notice != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  hasData ? '$_notice，仍显示上次查询结果' : _notice!,
                  style: TextStyle(color: colors.error),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// Only present known, local messages. Portal errors may include account data.
String _failureMessage(Object error) {
  const failed = '查询失败，请稍后重试';
  if (error is! ScheduleException) return failed;
  final message = error.message;
  if (error is SchedulePausedException || message.contains('暂停教务')) {
    return ScheduleWindow.message;
  }
  if (message.contains('取消')) return '已取消查询';
  if (message.contains('维护')) return '教务系统维护中，请稍后重试';
  if (message.contains('验证码')) return '需要验证码，请手动查询';
  if (error is ScheduleSessionExpiredException ||
      message.contains('过期') ||
      message.contains('失效')) {
    return '登录已过期，请手动查询';
  }
  if (error is LoginException || message.contains('密码')) return '请在设置中核对教务登录信息';
  if (error is ScheduleBusyException || message.contains('正在')) {
    return '教务系统忙，请稍后重试';
  }
  if (error is ScheduleNetworkException) return '网络连接失败，请稍后重试';
  return failed;
}
