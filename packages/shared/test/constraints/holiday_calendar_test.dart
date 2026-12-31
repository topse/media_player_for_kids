import 'package:dart_couch/dart_couch.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared/constraints/holiday_calendar.dart';
import 'package:shared/init.dart';

void main() {
  HolidayCalendar calendar(String start, String end, {bool yearly = false}) =>
      HolidayCalendar(
        entries: [
          HolidayEntry(name: 'x', start: start, end: end, yearly: yearly),
        ],
      );

  test('first and last day of a span are inclusive', () {
    final c = calendar('2026-03-02', '2026-03-06');
    expect(c.isHoliday(DateTime(2026, 3, 1, 23, 59)), isFalse);
    expect(c.isHoliday(DateTime(2026, 3, 2)), isTrue);
    expect(c.isHoliday(DateTime(2026, 3, 6, 23, 59)), isTrue);
    expect(c.isHoliday(DateTime(2026, 3, 7)), isFalse);
  });

  test('yearly entry repeats from its first year on', () {
    final c = calendar('2026-05-01', '2026-05-01', yearly: true);
    expect(c.isHoliday(DateTime(2025, 5, 1)), isFalse);
    expect(c.isHoliday(DateTime(2026, 5, 1)), isTrue);
    expect(c.isHoliday(DateTime(2031, 5, 1)), isTrue);
    expect(c.isHoliday(DateTime(2031, 5, 2)), isFalse);
  });

  test('yearly span over New Year', () {
    final c = calendar('2026-12-24', '2027-01-02', yearly: true);
    expect(c.isHoliday(DateTime(2026, 1, 1)), isFalse);
    expect(c.isHoliday(DateTime(2026, 12, 23)), isFalse);
    expect(c.isHoliday(DateTime(2028, 12, 31)), isTrue);
    expect(c.isHoliday(DateTime(2029, 1, 2)), isTrue);
    expect(c.isHoliday(DateTime(2029, 1, 3)), isFalse);
  });

  test('yearly 29 February matches in leap years only', () {
    final c = calendar('2028-02-29', '2028-02-29', yearly: true);
    expect(c.isHoliday(DateTime(2032, 2, 29)), isTrue);
    expect(c.isHoliday(DateTime(2029, 2, 28)), isFalse);
    expect(c.isHoliday(DateTime(2029, 3, 1)), isFalse);
  });

  test('empty calendar knows no holidays', () {
    expect(HolidayCalendar().isHoliday(DateTime(2026, 12, 25)), isFalse);
  });

  test('map round trip through CouchDocumentBase', () {
    initializeMappers();
    final map = HolidayCalendar(
      id: HolidayCalendar.docId,
      entries: const [
        HolidayEntry(name: 'Ostern', start: '2026-04-06', end: '2026-04-07'),
      ],
    ).toMap();
    expect(map['!doc_type'], 'holiday_calendar');

    final restored = CouchDocumentBaseMapper.fromMap(map);
    expect(restored, isA<HolidayCalendar>());
    expect((restored as HolidayCalendar).entries.single.end, '2026-04-07');
  });
}
