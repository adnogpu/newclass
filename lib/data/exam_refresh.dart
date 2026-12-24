import '../core/models/academic_term.dart';
import '../core/schedule/sync_window.dart';
import 'academic_service.dart';

/// Background work must never prompt for a captcha or replace the last good
/// result on failure. The service owns the per-account daily claim.
Future<void> refreshDailyExams(
  AcademicService service, {
  DateTime Function() clock = DateTime.now,
  bool reload = false,
}) async {
  try {
    if (reload) await service.refreshCache();
    final now = clock();
    if (ScheduleWindow.paused(now)) return;
    await service.queryExams(AcademicTerm.current(now));
  } on Exception {
    // The exam page shows the last successful time and allows manual retry.
  }
}
