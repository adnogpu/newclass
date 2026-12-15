import 'dart:convert';

import 'package:campus_bridge/campus_bridge.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/electricity_balance.dart';
import '../models/electricity_history.dart';
import '../models/room_ref.dart';
import '../reminders.dart';
import '../schedule/schedule_changes.dart';
import '../schedule/schedule_edits.dart';
import '../schedule/sync_window.dart';
import '../widgets/widget_data.dart';
import '../models/schedule_data.dart';

abstract class CredentialStore {
  Future<String?> readAccount();
  Future<String?> readPassword();
  Future<void> saveAccount(String value);
  Future<void> savePassword(String value);
  Future<String?> readScheduleCookies();
  Future<void> saveScheduleCookies(String value);
  Future<void> clearScheduleCookies();
  Future<void> clear();
}

class SecureCredentialStore implements CredentialStore {
  SecureCredentialStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _accountKey = 'academic_account';
  static const _passwordKey = 'academic_password';
  static const _cookiesKey = 'jwgl_cookies';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> readAccount() => _storage.read(key: _accountKey);

  @override
  Future<String?> readPassword() => _storage.read(key: _passwordKey);

  @override
  Future<void> saveAccount(String value) =>
      _storage.write(key: _accountKey, value: value);

  @override
  Future<void> savePassword(String value) =>
      _storage.write(key: _passwordKey, value: value);

  @override
  Future<String?> readScheduleCookies() => _storage.read(key: _cookiesKey);

  @override
  Future<void> saveScheduleCookies(String value) =>
      _storage.write(key: _cookiesKey, value: value);

  @override
  Future<void> clearScheduleCookies() => _storage.delete(key: _cookiesKey);

  @override
  Future<void> clear() async {
    await _storage.delete(key: _accountKey);
    await _storage.delete(key: _passwordKey);
    await _storage.delete(key: _cookiesKey);
  }
}

class SettingsStore extends ChangeNotifier {
  SettingsStore(this._prefs, this._credentials, {this.widgets});

  final WidgetPublisher? widgets;
  static const _historyKey = 'cache.power_history';
  static const _powerRequest = 'cache.power_request';
  static const _identityRevision = 'settings.identity_revision';
  int _revision = 0;
  int get revision => _revision;
  ElectricityHistory electricityHistory = const ElectricityHistory();
  ScheduleEdits edits = const ScheduleEdits();
  ScheduleData? originalSchedule;
  List<ScheduleChangeBatch> changeHistory = const [];

  static const roomNoKey = 'settings.room_no';
  static const roomRefKey = 'cache.room_ref';
  static const balanceKey = 'cache.balance';
  static const scheduleKey = 'cache.schedule';
  static const semesterStartKey = 'settings.semester_start';
  static const semesterStartForKey = 'settings.semester_start_for';
  static const scheduleAutoSyncAttemptKey = 'cache.schedule_auto_sync_attempt';
  static const scheduleAutoSyncInterval = Duration(hours: 24);

  final SharedPreferences _prefs;
  final CredentialStore _credentials;

  String account = '';
  String password = '';
  String roomNo = '';
  RoomRef? resolvedRoom;
  ElectricityBalance? balance;
  ScheduleData? schedule;
  DateTime? semesterStart;

  bool get isConfigured =>
      account.trim().isNotEmpty && password.isNotEmpty && isValidRoomNo(roomNo);

  bool get hasValidRoom => isValidRoomNo(roomNo);

  bool get hasSchedule => schedule != null;

  bool get hasBalance => balance != null;

  int get maxWeek => schedule?.maxWeek ?? 20;

  DateTime get editingSemesterStart =>
      semesterStart ?? SemesterCalendar.defaultStart(_localTerm);

  int currentWeek(DateTime now) {
    final start = semesterStart;
    if (schedule == null || start == null) return 1;
    final week = SemesterCalendar.weekForDate(now, start);
    if (week < 1) return 1;
    if (week > maxWeek) return maxWeek;
    return week;
  }

  Future<T> _write<T>(Future<T> Function() action) => withCacheLock(() async {
    await _prefs.reload();
    return action();
  });

  String get _accountHash => sha256.convert(utf8.encode(account)).toString();
  ScheduleData? _readOriginal() => readSchedule(_prefs, owner: _accountHash);

  String get _termHash {
    final semester = originalSchedule?.semester ?? _localTerm;
    return sha256.convert(utf8.encode('$account/$semester')).toString();
  }

  String get _editsKey => 'schedule.edits.$_termHash';
  String get _changesKey => 'schedule.changes.$_termHash';

  void _loadChanges() {
    changeHistory = const [];
    if (originalSchedule == null || account.isEmpty) return;
    final items = _prefs.get(_changesKey);
    if (items is! List) return;
    final history = <ScheduleChangeBatch>[];
    for (final raw in items.take(ScheduleChangeBatch.historyLimit)) {
      try {
        final batch = ScheduleChangeBatch.fromJson(
          jsonDecode(raw as String) as Map<String, dynamic>,
        );
        if (batch.changes.isNotEmpty) history.add(batch);
      } catch (_) {
        // One damaged batch should not obscure the timetable or older changes.
      }
    }
    changeHistory = history;
  }

  String get _localTerm {
    final now = DateTime.now();
    final year = now.month >= 8 ? now.year : now.year - 1;
    return '$year-${year + 1}-${now.month >= 8 || now.month == 1 ? 1 : 2}';
  }

  ScheduleData _emptyTerm() => ScheduleData(
    semester: _localTerm,
    timeModeId: '',
    weekdays: ScheduleData.weekdayNames,
    slots: ScheduleSlot.fallback,
    courses: const [],
    notes: const [],
    fetchedAt: DateTime.fromMillisecondsSinceEpoch(0),
  );

  void _mergeSchedule() {
    edits = const ScheduleEdits();
    final raw = _prefs.getString(_editsKey);
    if (raw != null) {
      try {
        edits = ScheduleEdits.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {
        // A damaged local override must not hide the school timetable.
      }
    }
    final base = originalSchedule ?? (edits.isEmpty ? null : _emptyTerm());
    schedule = base == null ? null : edits.apply(base);
    semesterStart = readSemesterStart(_prefs);
    final term = _prefs.getString(semesterStartForKey);
    if (base != null &&
        (semesterStart == null || (term != base.semester && term != ''))) {
      semesterStart = SemesterCalendar.defaultStart(base.semester);
    }
  }

  void _loadElectricity() {
    resolvedRoom = readCachedRoom(_prefs);
    balance = readCachedBalance(_prefs);
    electricityHistory = const ElectricityHistory();
    final raw = _prefs.getString(_historyKey);
    if (raw != null) {
      try {
        final history = ElectricityHistory.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
        if (history.roomKey == ElectricityHistory.keyFor(resolvedRoom)) {
          electricityHistory = history;
        }
      } catch (_) {
        // Start a fresh series from the last valid balance.
      }
    }
    final cached = balance;
    if (cached != null &&
        ElectricityHistory.keyFor(cached.room) ==
            ElectricityHistory.keyFor(resolvedRoom)) {
      electricityHistory = electricityHistory.record(cached);
    }
  }

  Future<void> _publishSchedule() async {
    await widgets?.publishSchedule(
      schedule: schedule,
      semesterStart: semesterStart,
    );
  }

  Future<void> saveEdits(ScheduleEdits value) {
    final key = _editsKey;
    return _write(() async {
      originalSchedule = _readOriginal();
      if (key != _editsKey || !_current) throw StateError('账号或学期已变化');
      if (value.isEmpty) {
        await _prefs.remove(key);
      } else {
        await _prefs.setString(key, jsonEncode(value.toJson()));
      }
      _mergeSchedule();
      await _persistTerm();
      await _publishSchedule();
      notifyListeners();
    });
  }

  bool get _current => (_prefs.getInt(_identityRevision) ?? 0) == _revision;
  Future<void> _invalidateSession() async {
    _revision++;
    await _prefs.setInt(_identityRevision, _revision);
    await _credentials.clearScheduleCookies();
    await _prefs.remove(scheduleAutoSyncAttemptKey);
  }

  Future<void> load() => _write(() async {
    try {
      account = (await _credentials.readAccount())?.trim() ?? '';
      password = await _credentials.readPassword() ?? '';
    } catch (_) {
      account = '';
      password = '';
    }
    _revision = _prefs.getInt(_identityRevision) ?? 0;
    roomNo = readRoomNo(_prefs);
    _loadElectricity();
    originalSchedule = _readOriginal();
    _loadChanges();
    _mergeSchedule();
    if (schedule != null && readSemesterStart(_prefs) != semesterStart) {
      await _persistTerm();
    }
  });

  Future<void> reloadCaches({bool publish = false}) => _write(() async {
    if (!_current || roomNo != readRoomNo(_prefs)) return;
    final latest = _readOriginal();
    if (latest?.fetchedAt != originalSchedule?.fetchedAt ||
        latest?.semester != originalSchedule?.semester) {
      originalSchedule = latest;
      _mergeSchedule();
    }
    _loadChanges();
    _loadElectricity();
    if (publish) {
      await _publishSchedule();
      await widgets?.publishElectricity(balance);
    }
    notifyListeners();
  });

  Future<void> _persistTerm() async {
    if (semesterStart == null) return;
    await _prefs.setString(semesterStartKey, semesterStart!.toIso8601String());
    await _prefs.setString(semesterStartForKey, schedule?.semester ?? '');
  }

  Future<bool> setResolvedRoom(
    RoomRef room, {
    RoomRef? expected,
    bool selected = true,
  }) => _write(() async {
    if (room.roomNo != readRoomNo(_prefs)) return false;
    final old = ElectricityHistory.keyFor(readCachedRoom(_prefs));
    if (!selected &&
        old != ElectricityHistory.keyFor(expected) &&
        old != ElectricityHistory.keyFor(room)) {
      return false;
    }
    if (old != null && old != ElectricityHistory.keyFor(room)) {
      await _clearRoomCache();
    }
    resolvedRoom = room;
    await writeCachedRoom(_prefs, room);
    notifyListeners();
    return true;
  });

  Future<bool> setBalance(
    ElectricityBalance value, {
    DateTime? requestedAt,
    WidgetPublisher? publisher,
  }) => _write(() async {
    final room = value.room;
    final started = (requestedAt ?? value.fetchedAt).microsecondsSinceEpoch;
    final reading = double.tryParse(value.degree.trim());
    if (reading == null ||
        !reading.isFinite ||
        room == null ||
        room.roomNo != readRoomNo(_prefs) ||
        ElectricityHistory.keyFor(room) !=
            ElectricityHistory.keyFor(readCachedRoom(_prefs)) ||
        started < (_prefs.getInt(_powerRequest) ?? 0)) {
      return false;
    }
    _loadElectricity();
    if (balance != null && !value.fetchedAt.isAfter(balance!.fetchedAt)) {
      return false;
    }
    final history = electricityHistory.record(value);
    await writeCachedBalance(_prefs, value);
    balance = value;
    electricityHistory = history;
    await _prefs.setInt(_powerRequest, started);
    await _prefs.setString(_historyKey, jsonEncode(history.toJson()));
    final target = publisher ?? widgets;
    await target?.setError(schedule: false, failed: false);
    await target?.publishElectricity(value);
    if (target?.enabled == true) await Reminders.onPower(value, history);
    notifyListeners();
    return true;
  });

  Future<void> saveSchedule(
    ScheduleData value, {
    int? expectedRevision,
    String? cookies,
    WidgetPublisher? publisher,
  }) => _write(() async {
    if (!_current ||
        (expectedRevision != null && expectedRevision != _revision)) {
      throw StateError('教务账号已更改');
    }
    final latest = _readOriginal();
    if (latest != null && latest.fetchedAt.isAfter(value.fetchedAt)) return;
    final changes = scheduleChanges(account.isEmpty ? null : latest, value);
    if (cookies != null) await _credentials.saveScheduleCookies(cookies);
    await writeSchedule(_prefs, value, owner: _accountHash);
    originalSchedule = value;
    _loadChanges();
    if (changes.isNotEmpty) {
      changeHistory = [
        ScheduleChangeBatch(value.fetchedAt, changes),
        ...changeHistory.take(ScheduleChangeBatch.historyLimit - 1),
      ];
      await _prefs.setStringList(
        _changesKey,
        changeHistory.map((batch) => jsonEncode(batch.toJson())).toList(),
      );
    }
    _mergeSchedule();
    await _persistTerm();
    final target = publisher ?? widgets;
    if (changes.isNotEmpty && target?.enabled == true) {
      await Reminders.changes(changes.length);
    }
    await target?.setError(schedule: true, failed: false);
    await target?.publishSchedule(
      schedule: schedule,
      semesterStart: semesterStart,
    );
    notifyListeners();
  });

  Future<void> setSemesterStart(DateTime date) => _write(() async {
    originalSchedule = _readOriginal();
    _mergeSchedule();
    semesterStart = SemesterCalendar.mondayOf(date);
    await _persistTerm();
    await _publishSchedule();
    notifyListeners();
  });

  Future<void> saveSetup({
    required String account,
    required String password,
    required String roomNo,
  }) => _write(() async {
    final trimmedAccount = account.trim();
    final trimmedRoom = roomNo.trim();
    if (this.account != trimmedAccount || this.password != password) {
      await _invalidateSession();
      if (this.account != trimmedAccount &&
          (this.account.isNotEmpty ||
              schedule != null ||
              _prefs.containsKey(scheduleKey))) {
        await _clearScheduleCache();
      }
    }
    await _credentials.saveAccount(trimmedAccount);
    await _credentials.savePassword(password);
    this.account = trimmedAccount;
    this.password = password;
    if (this.roomNo != trimmedRoom) {
      await _clearRoomCache();
      this.roomNo = trimmedRoom;
    }
    await _prefs.setString(roomNoKey, this.roomNo);
    notifyListeners();
  });

  Future<void> updateAccount(String value) => _write(() async {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed == account) return;
    await _credentials.saveAccount(trimmed);
    account = trimmed;
    await _invalidateSession();
    await _clearScheduleCache();
    notifyListeners();
  });

  Future<void> updatePassword(String value) => _write(() async {
    if (value.isEmpty || value == password) return;
    await _credentials.savePassword(value);
    password = value;
    await _invalidateSession();
    notifyListeners();
  });

  Future<void> updateRoomNo(String value) => _write(() async {
    final trimmed = value.trim();
    if (!isValidRoomNo(trimmed) || trimmed == roomNo) return;
    await _clearRoomCache();
    roomNo = trimmed;
    await _prefs.setString(roomNoKey, roomNo);
    notifyListeners();
  });

  DateTime? get scheduleAutoSyncAttempt =>
      DateTime.tryParse(_prefs.getString(scheduleAutoSyncAttemptKey) ?? '');

  Future<void> markScheduleAutoSyncAttempt(DateTime value) =>
      _prefs.setString(scheduleAutoSyncAttemptKey, value.toIso8601String());

  Future<void> releasePausedAttempt(DateTime started, int revision) =>
      _write(() async {
        if (_current &&
            revision == _revision &&
            scheduleAutoSyncAttempt?.isAtSameMomentAs(started) == true) {
          await _prefs.remove(scheduleAutoSyncAttemptKey);
        }
      });

  static bool scheduleAutoSyncDue({
    required DateTime now,
    required DateTime? fetchedAt,
    required DateTime? lastAttempt,
  }) {
    if (ScheduleWindow.paused(now)) return false;
    if (fetchedAt != null &&
        now.difference(fetchedAt) < scheduleAutoSyncInterval) {
      return false;
    }
    // A 1.4 installation may have recorded a failed maintenance-time login.
    if (lastAttempt != null &&
        !ScheduleWindow.paused(lastAttempt) &&
        now.difference(lastAttempt) < scheduleAutoSyncInterval) {
      return false;
    }
    return true;
  }

  Future<String?> readScheduleCookies() => _credentials.readScheduleCookies();

  Future<void> saveScheduleCookies(String value) =>
      _credentials.saveScheduleCookies(value);

  Future<void> _clearRoomCache() async {
    resolvedRoom = null;
    balance = null;
    electricityHistory = const ElectricityHistory();
    await _prefs.remove(_historyKey);
    await _prefs.remove(_powerRequest);
    if (widgets?.enabled == true) await Reminders.clearPower();
    await widgets?.setError(schedule: false, failed: false);
    await widgets?.publishElectricity(null);
    await _prefs.remove(roomRefKey);
    await _prefs.remove(balanceKey);
  }

  Future<void> _clearScheduleCache() async {
    originalSchedule = null;
    changeHistory = const [];
    edits = const ScheduleEdits();
    schedule = null;
    semesterStart = null;
    await _prefs.remove(semesterStartKey);
    await _prefs.remove(semesterStartForKey);
    if (widgets?.enabled == true) await Reminders.reset();
    await widgets?.setError(schedule: true, failed: false);
    await _publishSchedule();
    await _prefs.remove(scheduleKey);
    await _prefs.remove(scheduleAutoSyncAttemptKey);
  }

  static bool isValidRoomNo(String value) =>
      RegExp(r'^\d{3,6}$').hasMatch(value.trim());

  static RoomRef? readCachedRoom(SharedPreferences prefs) {
    final raw = prefs.getString(roomRefKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map) {
        return RoomRef.fromJson(Map<String, dynamic>.from(json));
      }
    } catch (_) {}
    return null;
  }

  static Future<void> writeCachedRoom(
    SharedPreferences prefs,
    RoomRef? room,
  ) async {
    if (room == null) {
      await prefs.remove(roomRefKey);
    } else {
      await prefs.setString(roomRefKey, jsonEncode(room.toJson()));
    }
  }

  static ElectricityBalance? readCachedBalance(SharedPreferences prefs) {
    final raw = prefs.getString(balanceKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map) {
        return ElectricityBalance.fromJson(Map<String, dynamic>.from(json));
      }
    } catch (_) {}
    return null;
  }

  static Future<void> writeCachedBalance(
    SharedPreferences prefs,
    ElectricityBalance? value,
  ) async {
    if (value == null) {
      await prefs.remove(balanceKey);
    } else {
      await prefs.setString(balanceKey, jsonEncode(value.toJson()));
    }
  }

  static ScheduleData? readSchedule(SharedPreferences prefs, {String? owner}) {
    final raw = prefs.getString(scheduleKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw);
      if (json is Map) {
        // Existing 1.4 caches have no owner. New snapshots bind the owner
        // and data in one write, also covering an interrupted account switch.
        if (owner != null && json['owner'] != null && json['owner'] != owner) {
          return null;
        }
        return ScheduleData.fromJson(Map<String, dynamic>.from(json));
      }
    } catch (_) {}
    return null;
  }

  static Future<void> writeSchedule(
    SharedPreferences prefs,
    ScheduleData value, {
    String? owner,
  }) async {
    await prefs.setString(
      scheduleKey,
      jsonEncode({...value.toJson(), 'owner': ?owner}),
    );
  }

  static String readRoomNo(SharedPreferences prefs) =>
      prefs.getString(roomNoKey) ?? '';

  static DateTime? readSemesterStart(SharedPreferences prefs) =>
      DateTime.tryParse(prefs.getString(semesterStartKey) ?? '');
}
