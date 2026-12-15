import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

enum Sky {
  clear('晴'),
  mostlyClear('晴间多云'),
  cloudy('多云'),
  overcast('阴'),
  fog('雾'),
  drizzle('毛毛雨'),
  rain('雨'),
  heavyRain('大雨'),
  freezingRain('冻雨'),
  snow('雪'),
  showers('阵雨'),
  storm('雷雨'),
  unknown('天气未知');

  const Sky(this.label);
  final String label;

  static Sky fromCode(Object? code) => switch (code) {
    0 => clear,
    1 => mostlyClear,
    2 => cloudy,
    3 => overcast,
    45 || 48 => fog,
    51 || 53 || 55 => drizzle,
    56 || 57 || 66 || 67 => freezingRain,
    61 || 63 => rain,
    65 || 82 => heavyRain,
    71 || 73 || 75 || 77 || 85 || 86 => snow,
    80 || 81 => showers,
    95 || 96 || 99 => storm,
    _ => unknown,
  };
}

typedef ForecastHour = ({
  DateTime time,
  double temperature,
  int? rain,
  Sky sky,
});
typedef ForecastDay = ({
  DateTime date,
  double low,
  double high,
  int? rain,
  Sky sky,
});

class CampusForecast {
  const CampusForecast._({
    required this.fetchedAt,
    required this.observedAt,
    required this.temperature,
    required this.feelsLike,
    required this.humidity,
    required this.wind,
    required this.daylight,
    required this.sky,
    required this.hours,
    required this.days,
  });

  final DateTime fetchedAt;
  final DateTime observedAt;
  final double temperature;
  final double? feelsLike;
  final int? humidity;
  final double? wind;
  final bool daylight;
  final Sky sky;
  final List<ForecastHour> hours;
  final List<ForecastDay> days;

  // All calendar values use the same local wall clock as TodayAgenda. The
  // forecast explicitly requests Shanghai time, including midnight boundaries.
  bool freshAt(DateTime now) {
    final age = now.difference(fetchedAt);
    final observationAge = now.difference(observedAt);
    return !age.isNegative &&
        age < const Duration(hours: 1) &&
        !observationAge.isNegative &&
        observationAge < const Duration(minutes: 75) &&
        days.first.date == DateTime(now.year, now.month, now.day);
  }

  bool usableAt(DateTime now) =>
      !now.isBefore(fetchedAt) &&
      !now.isBefore(observedAt) &&
      now.difference(observedAt) < const Duration(days: 1);

  static double? _number(Object? value, int min, int max) =>
      value is num && value.isFinite && value >= min && value <= max
      ? value.toDouble()
      : null;

  static double? _temperature(Object? value) => _number(value, -90, 65);
  static int? _percent(Object? value) => _number(value, 0, 100)?.round();

  factory CampusForecast.parse(Map<String, dynamic> json, DateTime fetchedAt) {
    final current = json['current'] as Map;
    final observed = DateTime.parse(current['time'] as String);
    final temperature = _temperature(current['temperature_2m']);
    if (temperature == null ||
        json['utc_offset_seconds'] != 28800 ||
        observed.isUtc) {
      throw const FormatException('Invalid campus weather');
    }
    final day = DateTime(observed.year, observed.month, observed.day);
    final daily = json['daily'] as Map;
    final hourly = json['hourly'] as Map;
    Object? item(Map section, String key, int i) {
      final values = section[key];
      return values is List && i < values.length ? values[i] : null;
    }

    final days = <ForecastDay>[];
    for (var i = 0; i < 2; i++) {
      final date = DateTime.tryParse('${item(daily, 'time', i)}');
      final low = _temperature(item(daily, 'temperature_2m_min', i));
      final high = _temperature(item(daily, 'temperature_2m_max', i));
      if (date == null ||
          date != day.add(Duration(days: i)) ||
          low == null ||
          high == null ||
          low > high) {
        throw const FormatException('Invalid daily forecast');
      }
      days.add((
        date: date,
        low: low,
        high: high,
        rain: _percent(item(daily, 'precipitation_probability_max', i)),
        sky: Sky.fromCode(item(daily, 'weather_code', i)),
      ));
    }
    final hours = <ForecastHour>[];
    for (var i = 0; i < 48; i++) {
      final time = DateTime.tryParse('${item(hourly, 'time', i)}');
      final value = _temperature(item(hourly, 'temperature_2m', i));
      if (time == null ||
          time != day.add(Duration(hours: i)) ||
          value == null) {
        continue;
      }
      hours.add((
        time: time,
        temperature: value,
        rain: _percent(item(hourly, 'precipitation_probability', i)),
        sky: Sky.fromCode(item(hourly, 'weather_code', i)),
      ));
    }
    if (hours.isEmpty) throw const FormatException('Missing hourly forecast');
    return CampusForecast._(
      fetchedAt: fetchedAt,
      observedAt: observed,
      temperature: temperature,
      feelsLike: _temperature(current['apparent_temperature']),
      humidity: _percent(current['relative_humidity_2m']),
      wind: _number(current['wind_speed_10m'], 0, 500),
      daylight: current['is_day'] != 0,
      sky: Sky.fromCode(current['weather_code']),
      days: List.unmodifiable(days),
      hours: List.unmodifiable(hours),
    );
  }
}

/// Driven by the visible agenda's minute clock. No background work or polling.
class WeatherService extends ChangeNotifier {
  WeatherService({required this.createClient});
  final http.Client? Function() createClient;

  // 南京理工大学泰州科技学院，泰州市梅兰东路 8 号 (https://www.nustti.edu.cn/).
  // Approximate campus centre, © OpenStreetMap contributors, ODbL
  // https://www.openstreetmap.org/way/1036189998
  static final endpoint = Uri.https('api.open-meteo.com', '/v1/forecast', {
    'latitude': '32.466',
    'longitude': '119.935',
    'timezone': 'Asia/Shanghai',
    'forecast_days': '2',
    'current': 'temperature_2m,apparent_temperature,weather_code,relative_humidity_2m,wind_speed_10m,is_day',
    'hourly': 'temperature_2m,precipitation_probability,weather_code',
    'daily': 'temperature_2m_min,temperature_2m_max,weather_code,precipitation_probability_max',
  });
  static const cacheKey = 'campus_weather_v1';
  CampusForecast? _forecast;
  SharedPreferences? _prefs;
  DateTime? _failedAt;
  bool _restored = false;
  http.Client? _client;
  int _generation = 0;
  bool _busy = false;
  bool get busy => _busy;
  bool get failed => _failedAt != null;
  CampusForecast? forecastAt(DateTime now) =>
      _forecast?.usableAt(now) == true ? _forecast : null;

  Future<void> _restore() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      final raw = _prefs?.getString(cacheKey);
      if (raw == null) return;
      final cached = jsonDecode(raw);
      _forecast ??= CampusForecast.parse(
        cached['data'],
        DateTime.parse(cached['fetchedAt']),
      );
    } catch (_) {
      // Missing plugin, unreadable cache or storage failure: use memory only.
    }
  }

  Future<void> _save(DateTime now, Map<String, dynamic> data) async {
    try {
      await _prefs?.setString(
        cacheKey,
        jsonEncode({'fetchedAt': now.toIso8601String(), 'data': data}),
      );
    } catch (_) {
      // The live forecast remains usable when the device cannot persist it.
    }
  }

  bool _due(DateTime now) {
    if (_forecast?.freshAt(now) == true) return false;
    final sinceFailure = _failedAt == null ? null : now.difference(_failedAt!);
    return sinceFailure == null ||
        sinceFailure.isNegative ||
        sinceFailure >= const Duration(minutes: 15);
  }

  Future<void> update(DateTime now, {bool force = false}) async {
    if (_busy || (!force && !_due(now))) return;
    final generation = ++_generation;
    _busy = true;
    notifyListeners();
    try {
      if (!_restored) {
        await _restore();
        if (generation != _generation) return;
        _restored = true;
        if (!force && !_due(now)) return;
        if (_forecast != null) notifyListeners();
      }
      final client = _client = createClient();
      if (client == null) return;
      final response = await client
          .get(endpoint)
          .timeout(const Duration(seconds: 8));
      if (generation != _generation) return;
      if (response.statusCode != 200) {
        throw const FormatException('Weather unavailable');
      }
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      final result = CampusForecast.parse(data, now);
      if (!result.freshAt(now)) throw const FormatException('Outdated weather');
      _forecast = result;
      _failedAt = null;
      unawaited(_save(now, data));
    } catch (_) {
      if (generation == _generation) _failedAt = now;
    } finally {
      if (generation == _generation) {
        _client?.close();
        _client = null;
        _busy = false;
        notifyListeners();
      }
    }
  }

  void stop() {
    _generation++;
    _client?.close();
    _client = null;
    _busy = false;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
