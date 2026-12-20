// SPDX-License-Identifier: AGPL-3.0-only

import 'package:sheba_contracts/sheba_contracts.dart';

/// Provenance classification for a banner or scheduled reward date
/// (`03-MODULES.md` § P3.03 item 1).
enum ScheduleDateSource {
  confirmedOfficial('confirmed_official', '官方已确认'),
  estimatedFromJp('estimated_from_jp', '日服未来视预测'),
  recurringStandard('recurring_standard', '常规周期日程'),
  manualUserPlan('manual_user_plan', '用户手填日程');

  const ScheduleDateSource(this.code, this.label);

  final String code;
  final String label;

  static ScheduleDateSource fromCode(String code) {
    for (final ScheduleDateSource s in values) {
      if (s.code == code) {
        return s;
      }
    }
    return ScheduleDateSource.manualUserPlan;
  }
}

/// Server-time calendar date components (independent of host PC timezone).
final class ServerDate {
  const ServerDate({
    required this.year,
    required this.month,
    required this.day,
  });

  final int year;
  final int month;
  final int day;

  /// Canonical `YYYY-MM-DD` key used inside stable recurring `sourceKey`s.
  String get isoDate =>
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ServerDate &&
          other.year == year &&
          other.month == month &&
          other.day == day;

  @override
  int get hashCode => Object.hash(year, month, day);

  @override
  String toString() => isoDate;
}

/// Pure, timezone-invariant FGO server calendar (`CN = UTC+8`, `JP = UTC+9`).
///
/// Every stored instant is strictly UTC (`isUtc == true`); all daily login
/// rollovers (`04:00` server time), weekly master-mission resets (Monday
/// `00:00` server time), and monthly Da Vinci shop resets (1st `00:00` server
/// time) are computed strictly by integer offset arithmetic from UTC so the
/// host computer's local timezone NEVER changes any rollover or budget result.
abstract final class RegionCalendar {
  /// Server UTC offset in whole hours (`CN = +8`, `JP = +9`).
  static int utcOffsetHours(Region region) => switch (region) {
        Region.cn => 8,
        Region.jp => 9,
      };

  static Duration serverOffset(Region region) =>
      Duration(hours: utcOffsetHours(region));

  static String timezoneLabel(Region region) => switch (region) {
        Region.cn => 'UTC+8',
        Region.jp => 'UTC+9',
      };

  /// Daily login reset hour in server local time (`04:00` for both CN & JP).
  static const int dailyLoginResetHour = 4;

  static DateTime _requireUtc(DateTime instant, String name) {
    if (!instant.isUtc) {
      throw FormatException('$name must be UTC, got $instant');
    }
    return instant;
  }

  /// Shifts a UTC instant into synthetic server-clock components expressed on
  /// a UTC [DateTime] carrier (never invoking host `toLocal()`!).
  static DateTime _toServerClock(Region region, DateTime utcInstant) {
    _requireUtc(utcInstant, 'utcInstant');
    return utcInstant.add(serverOffset(region));
  }

  /// Converts server-clock `(year, month, day, hour, minute, second)` to its
  /// exact UTC [DateTime] instant without touching host local timezone.
  static DateTime serverWallTimeToUtc(
    Region region, {
    required int year,
    required int month,
    required int day,
    int hour = 0,
    int minute = 0,
    int second = 0,
  }) =>
      DateTime.utc(year, month, day, hour, minute, second)
          .subtract(serverOffset(region));

  /// Calendar date in server time (00:00..23:59 server wall clock).
  static ServerDate serverCalendarDate(Region region, DateTime utcInstant) {
    final DateTime shifted = _toServerClock(region, utcInstant);
    return ServerDate(
      year: shifted.year,
      month: shifted.month,
      day: shifted.day,
    );
  }

  /// Game login day in server time (rolls over strictly at server `04:00`).
  ///
  /// Example: `CN 2026-07-02 03:59` belongs to game login day `2026-07-01`,
  /// while `CN 2026-07-02 04:00` (`2026-07-01T20:00:00Z`) belongs to `2026-07-02`.
  static ServerDate gameLoginDay(Region region, DateTime utcInstant) {
    final DateTime shifted =
        _toServerClock(region, utcInstant).subtract(const Duration(hours: dailyLoginResetHour));
    return ServerDate(
      year: shifted.year,
      month: shifted.month,
      day: shifted.day,
    );
  }

  /// Exact UTC instant of server `YYYY-MM-DD 04:00:00` for [date].
  static DateTime dailyLoginRolloverUtc(Region region, ServerDate date) =>
      serverWallTimeToUtc(
        region,
        year: date.year,
        month: date.month,
        day: date.day,
        hour: dailyLoginResetHour,
      );

  /// First server `04:00` daily login rollover strictly AFTER [afterUtc].
  static DateTime nextDailyLoginRolloverAfter(
    Region region,
    DateTime afterUtc,
  ) {
    final DateTime shifted = _toServerClock(region, afterUtc);
    DateTime candidate = serverWallTimeToUtc(
      region,
      year: shifted.year,
      month: shifted.month,
      day: shifted.day,
      hour: dailyLoginResetHour,
    );
    if (!candidate.isAfter(afterUtc)) {
      candidate = candidate.add(const Duration(days: 1));
    }
    return candidate;
  }

  /// Enumerates all daily `04:00` server login rollovers in `(afterUtc, throughUtc]`.
  static List<({ServerDate gameDay, DateTime rolloverUtc})>
      enumerateDailyLoginRollovers(
    Region region, {
    required DateTime afterUtc,
    required DateTime throughUtc,
  }) {
    _requireUtc(afterUtc, 'afterUtc');
    _requireUtc(throughUtc, 'throughUtc');
    if (!throughUtc.isAfter(afterUtc)) {
      return const <({ServerDate gameDay, DateTime rolloverUtc})>[];
    }
    final List<({ServerDate gameDay, DateTime rolloverUtc})> out =
        <({ServerDate gameDay, DateTime rolloverUtc})>[];
    DateTime cursor = nextDailyLoginRolloverAfter(region, afterUtc);
    while (!cursor.isAfter(throughUtc)) {
      out.add((
        gameDay: gameLoginDay(region, cursor),
        rolloverUtc: cursor,
      ));
      cursor = cursor.add(const Duration(days: 1));
    }
    return List<({ServerDate gameDay, DateTime rolloverUtc})>.unmodifiable(out);
  }

  /// Enumerates all weekly master-mission resets (Monday `00:00` server time)
  /// in `(afterUtc, throughUtc]`.
  static List<({ServerDate weekDate, DateTime rolloverUtc})>
      enumerateWeeklyMissionRollovers(
    Region region, {
    required DateTime afterUtc,
    required DateTime throughUtc,
  }) {
    _requireUtc(afterUtc, 'afterUtc');
    _requireUtc(throughUtc, 'throughUtc');
    if (!throughUtc.isAfter(afterUtc)) {
      return const <({ServerDate weekDate, DateTime rolloverUtc})>[];
    }
    final DateTime shifted = _toServerClock(region, afterUtc);
    final int daysSinceMonday = shifted.weekday - DateTime.monday;
    DateTime mondayMidnightUtc = serverWallTimeToUtc(
      region,
      year: shifted.year,
      month: shifted.month,
      day: shifted.day,
    ).subtract(Duration(days: daysSinceMonday));
    if (!mondayMidnightUtc.isAfter(afterUtc)) {
      mondayMidnightUtc = mondayMidnightUtc.add(const Duration(days: 7));
    }
    final List<({ServerDate weekDate, DateTime rolloverUtc})> out =
        <({ServerDate weekDate, DateTime rolloverUtc})>[];
    while (!mondayMidnightUtc.isAfter(throughUtc)) {
      out.add((
        weekDate: serverCalendarDate(region, mondayMidnightUtc),
        rolloverUtc: mondayMidnightUtc,
      ));
      mondayMidnightUtc = mondayMidnightUtc.add(const Duration(days: 7));
    }
    return List<({ServerDate weekDate, DateTime rolloverUtc})>.unmodifiable(out);
  }

  /// Enumerates all monthly Da Vinci shop resets (1st of month `00:00` server
  /// time) in `(afterUtc, throughUtc]`.
  static List<({ServerDate monthDate, DateTime rolloverUtc})>
      enumerateMonthlyShopRollovers(
    Region region, {
    required DateTime afterUtc,
    required DateTime throughUtc,
  }) {
    _requireUtc(afterUtc, 'afterUtc');
    _requireUtc(throughUtc, 'throughUtc');
    if (!throughUtc.isAfter(afterUtc)) {
      return const <({ServerDate monthDate, DateTime rolloverUtc})>[];
    }
    final DateTime shifted = _toServerClock(region, afterUtc);
    int year = shifted.year;
    int month = shifted.month;
    DateTime firstOfMonthUtc = serverWallTimeToUtc(
      region,
      year: year,
      month: month,
      day: 1,
    );
    if (!firstOfMonthUtc.isAfter(afterUtc)) {
      month += 1;
      if (month > 12) {
        month = 1;
        year += 1;
      }
      firstOfMonthUtc = serverWallTimeToUtc(
        region,
        year: year,
        month: month,
        day: 1,
      );
    }
    final List<({ServerDate monthDate, DateTime rolloverUtc})> out =
        <({ServerDate monthDate, DateTime rolloverUtc})>[];
    while (!firstOfMonthUtc.isAfter(throughUtc)) {
      out.add((
        monthDate: ServerDate(year: year, month: month, day: 1),
        rolloverUtc: firstOfMonthUtc,
      ));
      month += 1;
      if (month > 12) {
        month = 1;
        year += 1;
      }
      firstOfMonthUtc = serverWallTimeToUtc(
        region,
        year: year,
        month: month,
        day: 1,
      );
    }
    return List<({ServerDate monthDate, DateTime rolloverUtc})>.unmodifiable(out);
  }

  /// Formats [utcInstant] strictly in server wall time (`YYYY-MM-DD HH:mm (UTC+8|9)`).
  static String formatServerDateTime(Region region, DateTime utcInstant) {
    final DateTime s = _toServerClock(region, utcInstant);
    final String y = s.year.toString().padLeft(4, '0');
    final String mo = s.month.toString().padLeft(2, '0');
    final String d = s.day.toString().padLeft(2, '0');
    final String h = s.hour.toString().padLeft(2, '0');
    final String mi = s.minute.toString().padLeft(2, '0');
    return '$y-$mo-$d $h:$mi (${timezoneLabel(region)})';
  }

  /// Derives a CN Future Sight forecast timestamp from a JP banner instant.
  ///
  /// Strictly marked [ScheduleDateSource.estimatedFromJp] — never treated as an
  /// officially confirmed CN date or used to invent P2 event drop statistics!
  static ({DateTime estimatedCnUtc, ScheduleDateSource dateSource})
      projectCnFutureSightFromJp(
    DateTime jpUtc, {
    Duration cnLag = const Duration(days: 365),
  }) {
    _requireUtc(jpUtc, 'jpUtc');
    return (
      estimatedCnUtc: jpUtc.add(cnLag),
      dateSource: ScheduleDateSource.estimatedFromJp,
    );
  }
}
