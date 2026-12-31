import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_player_for_kids_companion/ics_import.dart';
import 'package:shared/shared.dart';

String _ics(List<String> eventLines) => [
  'BEGIN:VCALENDAR',
  'BEGIN:VEVENT',
  ...eventLines,
  'END:VEVENT',
  'END:VCALENDAR',
].join('\r\n');

HolidayEntry _single(List<String> eventLines) =>
    parseIcsHolidays(_ics(eventLines)).entries.single;

(String, String) _span(List<String> eventLines) {
  final e = _single(eventLines);
  return (e.start, e.end);
}

void main() {
  group('dates', () {
    test('one-day event: DTEND is exclusive', () {
      expect(
        _span(['DTSTART;VALUE=DATE:20260501', 'DTEND;VALUE=DATE:20260502']),
        ('2026-05-01', '2026-05-01'),
      );
    });

    test('multi-day event across a month boundary', () {
      expect(
        _span(['DTSTART;VALUE=DATE:20260720', 'DTEND;VALUE=DATE:20260901']),
        ('2026-07-20', '2026-08-31'),
      );
    });

    test('DTEND equal to or before DTSTART means one day', () {
      for (final end in ['20260501', '20260401']) {
        expect(
          _span(['DTSTART;VALUE=DATE:20260501', 'DTEND;VALUE=DATE:$end']),
          ('2026-05-01', '2026-05-01'),
        );
      }
    });

    test('no DTEND means one day', () {
      expect(_span(['DTSTART;VALUE=DATE:20260501']), (
        '2026-05-01',
        '2026-05-01',
      ));
    });

    test('DURATION in days and weeks', () {
      expect(_span(['DTSTART;VALUE=DATE:20260501', 'DURATION:P3D']), (
        '2026-05-01',
        '2026-05-03',
      ));
      expect(_span(['DTSTART;VALUE=DATE:20260501', 'DURATION:P2W']), (
        '2026-05-01',
        '2026-05-14',
      ));
    });

    test('DURATION with a time part', () {
      for (final (duration, end) in [
        ('P15DT0H0M0S', '2026-05-15'),
        ('PT48H', '2026-05-02'),
        ('P1DT12H', '2026-05-02'),
        ('PT1H', '2026-05-01'),
        ('PT0S', '2026-05-01'),
      ]) {
        expect(_span(['DTSTART;VALUE=DATE:20260501', 'DURATION:$duration']), (
          '2026-05-01',
          end,
        ), reason: duration);
      }
      // Counted from the start time, not from midnight.
      expect(_span(['DTSTART:20260501T230000', 'DURATION:PT2H']), (
        '2026-05-01',
        '2026-05-02',
      ));
    });

    test('an unreadable DURATION skips the event', () {
      for (final duration in ['P', 'PT', 'P1DT', '-P1D', 'P1Y', '3 days']) {
        final result = parseIcsHolidays(
          _ics(['DTSTART;VALUE=DATE:20260501', 'DURATION:$duration']),
        );
        expect(result.entries, isEmpty, reason: duration);
        expect(result.skipped, 1, reason: duration);
      }
    });

    test('an absurdly large DURATION skips only that event', () {
      for (final duration in [
        'P99999999999999999999D',
        'PT99999999999999999999S',
        'P9999999W',
        'P3661D',
      ]) {
        final result = parseIcsHolidays(
          _ics(['DTSTART;VALUE=DATE:20260501', 'DURATION:$duration']),
        );
        expect(result.entries, isEmpty, reason: duration);
        expect(result.skipped, 1, reason: duration);
      }
    });

    test('UTC time is converted to the local day', () {
      // A fixed offset, so that the test does not depend on the machine.
      final entry = parseIcsHolidays(
        _ics(['DTSTART:20260501T233000Z', 'DTEND:20260502T233000Z']),
        toLocal: (utc) => utc.add(const Duration(hours: 2)),
      ).entries.single;
      expect((entry.start, entry.end), ('2026-05-02', '2026-05-03'));
    });

    test('TZID time keeps its wall-clock date', () {
      expect(
        _span([
          'DTSTART;TZID="Europe/Berlin":20260501T233000',
          'DTEND;TZID="Europe/Berlin":20260502T013000',
        ]),
        ('2026-05-01', '2026-05-02'),
      );
    });

    test('an end at midnight belongs to the previous day', () {
      expect(_span(['DTSTART:20260501T000000', 'DTEND:20260503T000000']), (
        '2026-05-01',
        '2026-05-02',
      ));
    });
  });

  group('text', () {
    test('folded lines and escapes', () {
      final e = _single([
        'summary;LANGUAGE=de:Sommer',
        ' ferien\\, Teil 1\\; a\\\\b',
        'DTSTART;VALUE=DATE:20260501',
      ]);
      expect(e.name, 'Sommerferien, Teil 1; a\\b');
    });

    test('UTF-8 with BOM and latin1 fallback', () {
      final bom = [0xEF, 0xBB, 0xBF, ...utf8.encode('BEGIN:Ferien ä')];
      expect(decodeIcsBytes(bom), 'BEGIN:Ferien ä');
      expect(
        decodeIcsBytes(latin1.encode('Ostern für alle')),
        'Ostern für alle',
      );
    });
  });

  group('folding by octets', () {
    // Folds inside the first non-ASCII character of the summary.
    List<int> folded(Encoding encoding, String lineBreak) {
      final bytes = encoding.encode(
        _ics(['SUMMARY:Ferien für alle', 'DTSTART;VALUE=DATE:20260501']),
      );
      final split = bytes.indexWhere((b) => b > 0x7F) + 1;
      return [
        ...bytes.sublist(0, split),
        ...'$lineBreak '.codeUnits,
        ...bytes.sublist(split),
      ];
    }

    test('a split UTF-8 character is joined before decoding', () {
      for (final lineBreak in ['\r\n', '\n']) {
        final result = parseIcsHolidays(
          decodeIcsBytes(folded(utf8, lineBreak)),
        );
        expect(result.entries.single.name, 'Ferien für alle');
      }
    });

    test('a folded latin1 file still decodes', () {
      final result = parseIcsHolidays(decodeIcsBytes(folded(latin1, '\r\n')));
      expect(result.entries.single.name, 'Ferien für alle');
    });
  });

  test('lastDatedDay ignores yearly entries', () {
    const summer = HolidayEntry(
      name: 's',
      start: '2026-07-20',
      end: '2026-08-31',
    );
    const autumn = HolidayEntry(
      name: 'a',
      start: '2026-10-05',
      end: '2026-10-09',
    );
    const christmas = HolidayEntry(
      name: 'c',
      start: '2026-12-24',
      end: '2026-12-26',
      yearly: true,
    );
    expect(lastDatedDay([autumn, christmas, summer]), '2026-10-09');
    expect(lastDatedDay([christmas]), isNull);
    expect(lastDatedDay([]), isNull);
  });

  group('components', () {
    test('VTIMEZONE and VALARM are ignored', () {
      final result = parseIcsHolidays(
        [
          'BEGIN:VCALENDAR',
          'BEGIN:VTIMEZONE',
          'BEGIN:STANDARD',
          'DTSTART:19701025T030000',
          'RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU',
          'END:STANDARD',
          'END:VTIMEZONE',
          'BEGIN:VEVENT',
          'DTSTART;VALUE=DATE:20260501',
          'BEGIN:VALARM',
          'DURATION:P5D',
          'END:VALARM',
          'END:VEVENT',
          'END:VCALENDAR',
        ].join('\n'),
      );
      expect(result.entries.single.end, '2026-05-01');
      expect(result.entries.single.yearly, isFalse);
      expect(result.simplifiedRecurrences, 0);
    });

    test('cancelled events and events without a valid start are skipped', () {
      for (final lines in [
        ['DTSTART;VALUE=DATE:20260501', 'STATUS:CANCELLED'],
        ['SUMMARY:ohne Datum'],
        ['DTSTART;VALUE=DATE:20260231'],
        ['DTSTART:morgen'],
      ]) {
        final result = parseIcsHolidays(_ics(lines));
        expect(result.entries, isEmpty, reason: '$lines');
        expect(result.skipped, 1, reason: '$lines');
      }
    });

    test('malformed input yields nothing', () {
      for (final input in ['', 'no calendar', 'END:VEVENT\nBEGIN:VEVENT']) {
        expect(parseIcsHolidays(input).entries, isEmpty);
      }
    });
  });

  group('recurrence', () {
    test('plain yearly rules become yearly entries', () {
      for (final rule in [
        'FREQ=YEARLY',
        'FREQ=YEARLY;INTERVAL=1;BYMONTH=5;BYMONTHDAY=1',
      ]) {
        final result = parseIcsHolidays(
          _ics(['DTSTART;VALUE=DATE:20260501', 'RRULE:$rule']),
        );
        expect(result.entries.single.yearly, isTrue, reason: rule);
        expect(result.simplifiedRecurrences, 0, reason: rule);
      }
    });

    test('other rules import the first occurrence only', () {
      for (final lines in [
        ['RRULE:FREQ=YEARLY;BYMONTH=5;BYDAY=1MO'],
        ['RRULE:FREQ=YEARLY;UNTIL=20300101'],
        ['RRULE:FREQ=YEARLY;COUNT=3'],
        ['RRULE:FREQ=YEARLY;INTERVAL=2'],
        ['RRULE:FREQ=WEEKLY'],
        ['RRULE:FREQ=YEARLY', 'EXDATE;VALUE=DATE:20270501'],
      ]) {
        final result = parseIcsHolidays(
          _ics(['DTSTART;VALUE=DATE:20260501', ...lines]),
        );
        expect(result.entries.single.yearly, isFalse, reason: '$lines');
        expect(result.simplifiedRecurrences, 1, reason: '$lines');
      }
    });
  });

  test('mergeHolidays drops duplicates and sorts by date', () {
    const may = HolidayEntry(
      name: 'Mai',
      start: '2026-05-01',
      end: '2026-05-01',
    );
    const easter = HolidayEntry(
      name: 'Ostern',
      start: '2026-04-06',
      end: '2026-04-06',
    );
    expect(mergeHolidays([may], [easter, may.copyWith()]), [easter, may]);
  });
}
