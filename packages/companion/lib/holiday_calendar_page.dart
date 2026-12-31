import 'dart:async';

import 'package:dart_couch_widgets/dart_couch.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:intl/intl.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared/shared.dart';
import 'package:watch_it/watch_it.dart';

import 'ics_import.dart';

final _log = Logger('HolidayCalendarPage');

/// Admin page for the `holiday-calendar` document: the days on which
/// "Ferien & Feiertage" applies in hearing constraints.
class HolidayCalendarPage extends StatefulWidget {
  const HolidayCalendarPage({super.key});

  @override
  State<HolidayCalendarPage> createState() => _HolidayCalendarPageState();
}

class _HolidayCalendarPageState extends State<HolidayCalendarPage> {
  StreamSubscription<dynamic>? _sub;
  List<HolidayEntry> _entries = const [];
  Object? _loadError;
  bool _loading = true;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _sub = di<DartCouchDb>()
        .useDoc(HolidayCalendar.docId)
        .listen(
          (doc) {
            if (!mounted) return;
            setState(() {
              _loading = false;
              _loadError = null;
              _entries = doc is HolidayCalendar
                  ? mergeHolidays(doc.entries, const [])
                  : const [];
            });
          },
          onError: (Object e) {
            _log.warning('Failed to load ${HolidayCalendar.docId}: $e');
            if (!mounted) return;
            setState(() {
              _loading = false;
              _loadError = e;
            });
          },
        );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  /// Applies [change] to the current entries of the stored document.
  Future<void> _update(
    List<HolidayEntry> Function(List<HolidayEntry>) change,
  ) async {
    final saved = await DocStore(CouchDocDb(di<DartCouchDb>()))
        .update<HolidayCalendar>(HolidayCalendar.docId, (current) {
          final base = current ?? HolidayCalendar(id: HolidayCalendar.docId);
          return base.copyWith(entries: change(base.entries));
        });
    if (!mounted) return;
    if (saved == null) {
      _showMessage(SharedL10n.of(context).holidayCalendarSaveError);
      return;
    }
    setState(() => _entries = mergeHolidays(saved.entries, const []));
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _addManually() async {
    final entry = await showDialog<HolidayEntry>(
      context: context,
      builder: (_) => const _AddEntryDialog(),
    );
    if (entry == null) return;
    await _update((entries) => mergeHolidays(entries, [entry]));
  }

  Future<void> _pickIcsFile() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'iCalendar',
          extensions: ['ics'],
          uniformTypeIdentifiers: ['com.apple.ical.ics'],
        ),
      ],
    );
    if (file == null || !mounted) return;
    await _importFiles([file]);
  }

  Future<void> _importFiles(List<XFile> files) async {
    if (files.isEmpty || !mounted) return;
    final l10n = SharedL10n.of(context);

    var entries = <HolidayEntry>[];
    var skipped = 0;
    var simplified = 0;
    try {
      for (final file in files) {
        final result = parseIcsHolidays(
          decodeIcsBytes(await file.readAsBytes()),
        );
        entries = mergeHolidays(entries, result.entries);
        skipped += result.skipped;
        simplified += result.simplifiedRecurrences;
      }
    } catch (e) {
      _log.warning('Failed to read ICS file: $e');
      if (mounted) _showMessage(l10n.holidayCalendarReadError('$e'));
      return;
    }
    if (!mounted) return;
    if (entries.isEmpty) {
      _showMessage(l10n.holidayCalendarNoEvents);
      return;
    }

    final selected = await showDialog<List<HolidayEntry>>(
      context: context,
      builder: (_) => _ImportPreviewDialog(
        entries: entries,
        skipped: skipped,
        simplified: simplified,
      ),
    );
    if (selected == null || selected.isEmpty) return;
    await _update((existing) => mergeHolidays(existing, selected));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = SharedL10n.of(context);
    // Once the last date has passed, rules silently fall back to weekdays.
    final lastDay = lastDatedDay(_entries);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.dayHolidays)),
      body: DropTarget(
        enable: ModalRoute.isCurrentOf(context) ?? true,
        onDragEntered: (_) => setState(() => _dragging = true),
        onDragExited: (_) => setState(() => _dragging = false),
        onDragDone: (details) async {
          setState(() => _dragging = false);
          await _importFiles(details.files);
        },
        child: Container(
          color: _dragging ? Colors.blue.withValues(alpha: 0.08) : null,
          padding: const EdgeInsets.all(16),
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _loadError != null
              ? Center(
                  child: Text(l10n.holidayCalendarLoadError('$_loadError')),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.holidayCalendarDescription),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _pickIcsFile,
                          icon: const Icon(Icons.upload_file),
                          label: Text(l10n.holidayCalendarImportIcs),
                        ),
                        OutlinedButton.icon(
                          onPressed: _addManually,
                          icon: const Icon(Icons.add),
                          label: Text(l10n.holidayCalendarAdd),
                        ),
                      ],
                    ),
                    if (lastDay != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        l10n.holidayCalendarValidUntil(
                          _formatDay(l10n, lastDay),
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 8),
                    Expanded(
                      child: _entries.isEmpty
                          ? Center(child: Text(l10n.holidayCalendarEmpty))
                          : ListView.builder(
                              itemCount: _entries.length,
                              itemBuilder: (context, index) {
                                final entry = _entries[index];
                                return ListTile(
                                  title: Text(entry.name),
                                  subtitle: Text(_formatSpan(l10n, entry)),
                                  trailing: IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      color: Colors.red,
                                    ),
                                    tooltip: l10n.commonDelete,
                                    onPressed: () => _update(
                                      (entries) => [
                                        for (final e in entries)
                                          if (e != entry) e,
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

String _formatDay(SharedL10n l10n, String isoDay) =>
    DateFormat.yMd(l10n.localeName).format(DateTime.parse(isoDay));

String _formatSpan(SharedL10n l10n, HolidayEntry entry) {
  final from = _formatDay(l10n, entry.start);
  final span = entry.start == entry.end
      ? from
      : '$from – ${_formatDay(l10n, entry.end)}';
  return entry.yearly ? '$span · ${l10n.holidayCalendarYearly}' : span;
}

class _AddEntryDialog extends StatefulWidget {
  const _AddEntryDialog();

  @override
  State<_AddEntryDialog> createState() => _AddEntryDialogState();
}

class _AddEntryDialogState extends State<_AddEntryDialog> {
  final _name = TextEditingController();
  DateTime _from = DateUtils.dateOnly(DateTime.now());
  late DateTime _to = _from;
  bool _yearly = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool isFrom}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isFrom ? _from : _to,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isFrom) {
        _from = picked;
        if (_to.isBefore(_from)) _to = _from;
      } else {
        _to = picked;
        if (_to.isBefore(_from)) _from = _to;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = SharedL10n.of(context);
    final format = DateFormat.yMd(l10n.localeName);
    final name = _name.text.trim();

    return AlertDialog(
      title: Text(l10n.holidayCalendarAddTitle),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              autofocus: true,
              decoration: InputDecoration(labelText: l10n.holidayCalendarName),
              onChanged: (_) => setState(() {}),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.commonFrom),
              trailing: Text(format.format(_from)),
              onTap: () => _pickDate(isFrom: true),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.commonUntil),
              trailing: Text(format.format(_to)),
              onTap: () => _pickDate(isFrom: false),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.holidayCalendarYearly),
              value: _yearly,
              onChanged: (v) => setState(() => _yearly = v ?? false),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: name.isEmpty
              ? null
              : () => Navigator.of(context).pop(
                  HolidayEntry(
                    name: name,
                    start: HolidayCalendar.isoDay(_from),
                    end: HolidayCalendar.isoDay(_to),
                    yearly: _yearly,
                  ),
                ),
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}

/// Lets the parent pick what to import: public calendars also contain days
/// that are not holidays.
class _ImportPreviewDialog extends StatefulWidget {
  final List<HolidayEntry> entries;
  final int skipped;
  final int simplified;

  const _ImportPreviewDialog({
    required this.entries,
    required this.skipped,
    required this.simplified,
  });

  @override
  State<_ImportPreviewDialog> createState() => _ImportPreviewDialogState();
}

class _ImportPreviewDialogState extends State<_ImportPreviewDialog> {
  late final Set<HolidayEntry> _selected;

  @override
  void initState() {
    super.initState();
    final today = HolidayCalendar.isoDay(DateTime.now());
    _selected = {
      for (final e in widget.entries)
        if (e.yearly || e.end.compareTo(today) >= 0) e,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = SharedL10n.of(context);
    return AlertDialog(
      title: Text(l10n.holidayCalendarImportTitle),
      content: SizedBox(
        width: 480,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.skipped > 0)
              Text(l10n.holidayCalendarImportSkipped(widget.skipped)),
            if (widget.simplified > 0)
              Text(l10n.holidayCalendarImportSimplified(widget.simplified)),
            Expanded(
              child: ListView.builder(
                itemCount: widget.entries.length,
                itemBuilder: (context, index) {
                  final entry = widget.entries[index];
                  return CheckboxListTile(
                    title: Text(entry.name),
                    subtitle: Text(_formatSpan(l10n, entry)),
                    value: _selected.contains(entry),
                    onChanged: (v) => setState(() {
                      if (v ?? false) {
                        _selected.add(entry);
                      } else {
                        _selected.remove(entry);
                      }
                    }),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.commonCancel),
        ),
        FilledButton(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(_selected.toList()),
          child: Text(l10n.commonImport),
        ),
      ],
    );
  }
}
