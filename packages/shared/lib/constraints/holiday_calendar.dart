import 'package:dart_couch/dart_couch.dart';
import 'package:dart_mappable/dart_mappable.dart';

part 'holiday_calendar.mapper.dart';

/// One span of school holidays or a public holiday.
///
/// [start] and [end] are inclusive local calendar days as `yyyy-MM-dd`, so
/// lookups are plain string comparisons without timezone or DST handling.
@MappableClass(ignoreNull: true)
class HolidayEntry with HolidayEntryMappable {
  final String name;
  final String start;
  final String end;

  /// Repeats every year from [start] on (same month and day).
  final bool yearly;

  const HolidayEntry({
    required this.name,
    required this.start,
    required this.end,
    this.yearly = false,
  });

  /// Whether the day [isoDay] (`yyyy-MM-dd`) lies within this entry.
  ///
  /// A yearly entry on 29 February therefore matches in leap years only.
  bool covers(String isoDay) {
    if (isoDay.compareTo(start) < 0) return false;
    if (!yearly) return isoDay.compareTo(end) <= 0;

    final day = isoDay.substring(5);
    final from = start.substring(5);
    final to = end.substring(5);
    // A span over New Year has its first month-day after its last one.
    if (from.compareTo(to) > 0) {
      return day.compareTo(from) >= 0 || day.compareTo(to) <= 0;
    }
    return day.compareTo(from) >= 0 && day.compareTo(to) <= 0;
  }
}

/// The calendar behind "Ferien & Feiertage" in hearing constraints.
///
/// Stored in CouchDB with a deterministic ID (`holiday-calendar`). Managed
/// exclusively by the companion app — the player only reads and subscribes
/// to changes.
@MappableClass(discriminatorValue: 'holiday_calendar', ignoreNull: true)
class HolidayCalendar extends CouchDocumentBase with HolidayCalendarMappable {
  static const String docId = 'holiday-calendar';

  final List<HolidayEntry> entries;

  HolidayCalendar({
    this.entries = const [],
    super.id,
    super.rev,
    super.attachments,
    super.deleted,
    super.revisions,
    super.revsInfo,
    super.unmappedProps,
  });

  /// Whether the local day of [localNow] is a holiday.
  bool isHoliday(DateTime localNow) {
    final day = isoDay(localNow);
    return entries.any((e) => e.covers(day));
  }

  static String isoDay(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}
