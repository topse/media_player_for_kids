// Reads holiday dates from iCalendar (.ics) files. Deliberately not a general
// iCalendar implementation: only what school holiday and public holiday
// calendars need.

import 'dart:convert';

import 'package:shared/constraints/holiday_calendar.dart';

class IcsImportResult {
  final List<HolidayEntry> entries;

  /// Events dropped because they are cancelled, have no valid start date or an
  /// unreadable duration.
  final int skipped;

  /// Events with a recurrence that is not a plain yearly one; only their first
  /// occurrence is in [entries].
  final int simplifiedRecurrences;

  const IcsImportResult({
    required this.entries,
    required this.skipped,
    required this.simplifiedRecurrences,
  });
}

/// Decodes the bytes of an .ics file: UTF-8, falling back to latin1.
///
/// Folded lines are joined before decoding: lines are folded by octet count,
/// which can split a multi-byte character.
String decodeIcsBytes(List<int> bytes) {
  final unfolded = _unfoldBytes(bytes);
  String text;
  try {
    text = utf8.decode(unfolded);
  } on FormatException {
    text = latin1.decode(unfolded);
  }
  return text.startsWith('\uFEFF') ? text.substring(1) : text;
}

/// Removes every line break that is followed by a space or tab, together with
/// that space or tab.
List<int> _unfoldBytes(List<int> bytes) {
  const tab = 0x09, lf = 0x0A, cr = 0x0D, space = 0x20;
  final result = <int>[];
  for (var i = 0; i < bytes.length; i++) {
    final next = i + 1 < bytes.length ? bytes[i + 1] : null;
    if (bytes[i] == lf && (next == space || next == tab)) {
      if (result.isNotEmpty && result.last == cr) result.removeLast();
      i++;
      continue;
    }
    result.add(bytes[i]);
  }
  return result;
}

/// The last day covered by the entries that do not repeat, or `null` if there
/// is none. Yearly entries never run out, so they say nothing about how far the
/// dated ones (school holidays) reach.
String? lastDatedDay(List<HolidayEntry> entries) {
  String? last;
  for (final entry in entries) {
    if (entry.yearly) continue;
    if (last == null || entry.end.compareTo(last) > 0) last = entry.end;
  }
  return last;
}

/// Appends [added] to [existing], drops exact duplicates and sorts by date.
List<HolidayEntry> mergeHolidays(
  List<HolidayEntry> existing,
  List<HolidayEntry> added,
) {
  return {...existing, ...added}.toList()..sort((a, b) {
    var result = a.start.compareTo(b.start);
    if (result == 0) result = a.end.compareTo(b.end);
    if (result == 0) result = a.name.compareTo(b.name);
    return result;
  });
}

/// [toLocal] converts UTC times; tests replace it, so that they do not depend
/// on the time zone of the machine.
IcsImportResult parseIcsHolidays(
  String content, {
  DateTime Function(DateTime utc) toLocal = _toLocal,
}) {
  final entries = <HolidayEntry>[];
  var skipped = 0;
  var simplified = 0;

  // Properties are only read directly inside a VEVENT: VTIMEZONE has its own
  // DTSTART/RRULE and a nested VALARM its own DURATION.
  final components = <String>[];
  var event = <String, _Property>{};

  // Long lines are folded: a continuation starts with a space or tab.
  final unfolded = content.replaceAll(RegExp(r'\r?\n[ \t]'), '');
  for (final line in unfolded.split(RegExp(r'\r?\n'))) {
    final property = _parseLine(line);
    if (property == null) continue;

    if (property.name == 'BEGIN') {
      components.add(property.value.trim().toUpperCase());
      if (components.last == 'VEVENT') event = {};
    } else if (property.name == 'END') {
      if (components.isEmpty) continue;
      if (components.removeLast() != 'VEVENT') continue;

      final entry = _toEntry(event, toLocal);
      if (entry == null) {
        skipped++;
        continue;
      }
      final (holiday, isSimplified) = entry;
      entries.add(holiday);
      if (isSimplified) simplified++;
    } else if (components.isNotEmpty && components.last == 'VEVENT') {
      event[property.name] = property;
    }
  }

  return IcsImportResult(
    entries: mergeHolidays(const [], entries),
    skipped: skipped,
    simplifiedRecurrences: simplified,
  );
}

class _Property {
  final String name;
  final String value;
  const _Property(this.name, this.value);
}

/// Splits `NAME;PARAM="a:b":value` at the first colon outside quotes. The
/// parameters are not needed: the value itself tells dates from date-times,
/// and a TZID time is read as its wall-clock date.
_Property? _parseLine(String line) {
  var quoted = false;
  int? nameEnd;
  for (var i = 0; i < line.length; i++) {
    final char = line[i];
    if (char == '"') {
      quoted = !quoted;
    } else if (!quoted && char == ';') {
      nameEnd ??= i;
    } else if (!quoted && char == ':') {
      return _Property(
        line.substring(0, nameEnd ?? i).toUpperCase(),
        line.substring(i + 1),
      );
    }
  }
  return null;
}

/// The entry for one VEVENT and whether its recurrence was simplified, or
/// `null` if the event has to be skipped.
(HolidayEntry, bool)? _toEntry(
  Map<String, _Property> event,
  DateTime Function(DateTime utc) toLocal,
) {
  if (event['STATUS']?.value.trim().toUpperCase() == 'CANCELLED') return null;

  final start = _parseDate(event['DTSTART']?.value, toLocal);
  if (start == null) return null;

  var end = start.day;
  final dtEnd = _parseDate(event['DTEND']?.value, toLocal);
  final duration = event['DURATION']?.value;
  if (dtEnd != null) {
    end = dtEnd.lastDayBefore;
  } else if (duration != null) {
    final length = _parseDuration(duration);
    if (length == null) return null;
    end = _Date(start.time.add(length)).lastDayBefore;
  }
  if (end.isBefore(start.day)) end = start.day;

  var yearly = false;
  var simplified = false;
  final rule = event['RRULE']?.value;
  if (rule != null || event.containsKey('RDATE')) {
    yearly =
        rule != null &&
        _isPlainYearly(rule, start.day) &&
        !event.containsKey('EXDATE') &&
        !event.containsKey('RDATE');
    simplified = !yearly;
  }

  return (
    HolidayEntry(
      name: _unescape(event['SUMMARY']?.value ?? '').trim(),
      start: HolidayCalendar.isoDay(start.day),
      end: HolidayCalendar.isoDay(end),
      yearly: yearly,
    ),
    simplified,
  );
}

/// A wall-clock moment, held as a UTC [DateTime] so arithmetic ignores DST. A
/// date without a time is its midnight.
class _Date {
  final DateTime time;
  const _Date(this.time);

  DateTime get day => DateTime.utc(time.year, time.month, time.day);

  /// The last day of a span ending here: the end is exclusive, but a time of
  /// day after midnight still uses its day.
  DateTime get lastDayBefore =>
      time.hour == 0 && time.minute == 0 ? _addDays(day, -1) : day;
}

DateTime _toLocal(DateTime utc) => utc.toLocal();

_Date? _parseDate(String? value, DateTime Function(DateTime utc) toLocal) {
  if (value == null) return null;
  final match = RegExp(
    r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})(\d{2})(Z?))?$',
  ).firstMatch(value.trim().toUpperCase());
  if (match == null) return null;

  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final dayOfMonth = int.parse(match[3]!);
  final date = DateTime.utc(year, month, dayOfMonth);
  if (date.month != month || date.day != dayOfMonth) return null;

  if (match[4] == null) return _Date(date);

  final time = DateTime.utc(
    year,
    month,
    dayOfMonth,
    int.parse(match[4]!),
    int.parse(match[5]!),
    int.parse(match[6]!),
  );
  if (match[7] != 'Z') return _Date(time);

  final local = toLocal(time);
  return _Date(
    DateTime.utc(
      local.year,
      local.month,
      local.day,
      local.hour,
      local.minute,
      local.second,
    ),
  );
}

/// An RFC 5545 duration (`P2W`, `P15DT0H0M0S`, `PT48H`), or `null` if [value]
/// is not a non-negative one of at most [_maxDuration].
Duration? _parseDuration(String value) {
  final text = value.trim().toUpperCase();
  final match = RegExp(
    // The digit limit keeps the numbers far from overflowing.
    r'^\+?P(?:(\d{1,7})W|(?:(\d{1,7})D)?'
    r'(?:T(?:(\d{1,7})H)?(?:(\d{1,7})M)?(?:(\d{1,7})S)?)?)$',
  ).firstMatch(text);
  // Every part is optional in the pattern, but a bare `P` or `T` says nothing.
  if (match == null || text.endsWith('P') || text.endsWith('T')) return null;

  int part(int group) => int.parse(match[group] ?? '0');
  final duration = Duration(
    days: part(1) * 7 + part(2),
    hours: part(3),
    minutes: part(4),
    seconds: part(5),
  );
  return duration > _maxDuration ? null : duration;
}

/// No holiday lasts longer; anything above comes from a broken file.
const _maxDuration = Duration(days: 3660);

DateTime _addDays(DateTime utcDay, int days) =>
    DateTime.utc(utcDay.year, utcDay.month, utcDay.day + days);

bool _isPlainYearly(String rule, DateTime start) {
  final parts = <String, String>{};
  for (final part in rule.trim().toUpperCase().split(';')) {
    if (part.isEmpty) continue;
    final separator = part.indexOf('=');
    if (separator < 0) return false;
    parts[part.substring(0, separator)] = part.substring(separator + 1);
  }
  if (parts.remove('FREQ') != 'YEARLY') return false;
  if ((parts.remove('INTERVAL') ?? '1') != '1') return false;
  parts.remove('WKST');
  final month = parts.remove('BYMONTH');
  if (month != null && int.tryParse(month) != start.month) return false;
  final day = parts.remove('BYMONTHDAY');
  if (day != null && int.tryParse(day) != start.day) return false;
  return parts.isEmpty;
}

String _unescape(String text) => text.replaceAllMapped(
  RegExp(r'\\([\\;,nN])'),
  (m) => m[1] == 'n' || m[1] == 'N' ? '\n' : m[1]!,
);
