// Say which grid-on time was really the generator, not utility ("gov") power.
//
// The inverter only reports that it had AC input, so a generator run looks exactly
// like the grid being on. The quick way to fix that is the run list: the backend
// groups grid-on time into the stretches it happened in, so one tap marks a whole
// run and another tap takes it back. The custom range below is for a run that was
// only partly the genset.
import 'package:flutter/material.dart';

import '../grid.dart';
import '../models.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

Future<void> showGeneratorSheet(BuildContext context, AppState state) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: C.bg,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.9,
      child: _GeneratorSheet(state: state),
    ),
  );
}

String _two(int n) => n.toString().padLeft(2, '0');

/// "Yesterday 19:40 – 23:05", or "… – now" while the run is still going.
String _describeRun(GridRun run, DateTime now) {
  final start = run.start.toLocal();
  final end = run.end.toLocal();
  final prefix = dayWord(start, now);
  final head = prefix.isEmpty ? '' : '${prefix.trim()} ';
  return '$head${clock(start)} – ${run.live ? 'now' : clock(end)}';
}

String _describeMark(GridMark mark) {
  final start = mark.start.toLocal();
  final end = mark.end.toLocal();
  final label = mark.source == sourceGenerator ? 'Generator' : 'Grid';
  final sameDay = start.year == end.year && start.month == end.month && start.day == end.day;
  final when = sameDay
      ? '${start.day}/${_two(start.month)} ${clock(start)}–${clock(end)}'
      : '${start.day}/${_two(start.month)} ${clock(start)} – ${end.day}/${_two(end.month)} ${clock(end)}';
  return '$label · $when';
}

class _GeneratorSheet extends StatefulWidget {
  final AppState state;

  const _GeneratorSheet({required this.state});

  @override
  State<_GeneratorSheet> createState() => _GeneratorSheetState();
}

class _GeneratorSheetState extends State<_GeneratorSheet> {
  Object? _busy; // the run or mark currently being saved
  String? _error;

  AppState get state => widget.state;

  Future<void> _run(Object key, Future<void> Function() work) async {
    setState(() {
      _busy = key;
      _error = null;
    });
    try {
      await work();
      await state.refreshGrid();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// One tap: generator if it wasn't, back to plain grid if it was.
  void _toggleRun(GridRun run) => _run(
        run,
        () => run.isGenerator
            ? state.api.clearGridSources(run.start, run.end)
            : state.api.markGenerator(run.start, run.end),
      );

  Future<DateTime?> _pickMoment(DateTime initial) async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: now.subtract(const Duration(days: 14)),
      lastDate: now,
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  Future<void> _markCustom() async {
    final now = DateTime.now();
    final start = await _pickMoment(now.subtract(const Duration(hours: 2)));
    if (start == null || !mounted) return;
    final end = await _pickMoment(now);
    if (end == null) return;
    if (!end.isAfter(start)) {
      setState(() => _error = 'The end has to be after the start.');
      return;
    }
    await _run('custom', () => state.api.markGenerator(start, end));
  }

  @override
  Widget build(BuildContext context) {
    final grid = state.grid;
    final now = DateTime.now();
    final runs = [...(grid?.runs ?? const <GridRun>[])].reversed.toList();
    final marks = grid?.sources ?? const <GridMark>[];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      children: [
        const Text('Generator time',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: C.text)),
        const SizedBox(height: 6),
        const Text(
          'Grid-on time counts as utility power unless you say otherwise. '
          'Tap a run to mark it as the generator — tap again to take it back.',
          style: TextStyle(fontSize: 12.5, color: C.muted),
        ),
        const SizedBox(height: 16),
        if (_error != null) ...[
          Text(_error!, style: const TextStyle(fontSize: 12, color: C.danger)),
          const SizedBox(height: 12),
        ],
        if (runs.isEmpty)
          Text(
            (grid?.segments.isNotEmpty ?? false)
                ? 'Marking runs needs the latest MonitorMyInverter gateway.'
                : 'No grid-on time in this window.',
            style: const TextStyle(fontSize: 12.5, color: C.faint),
          )
        else
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                for (final run in runs) _runRow(run, now),
              ],
            ),
          ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: _busy != null ? null : _markCustom,
          icon: const Icon(Icons.schedule, size: 18),
          label: const Text('Mark a custom range'),
          style: OutlinedButton.styleFrom(
            foregroundColor: C.text,
            side: const BorderSide(color: C.border),
          ),
        ),
        if (marks.isNotEmpty) ...[
          const SizedBox(height: 20),
          const SectionLabel('Marked ranges'),
          Panel(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [for (final mark in marks) _markRow(mark)]),
          ),
        ],
      ],
    );
  }

  Widget _runRow(GridRun run, DateTime now) {
    final isGen = run.isGenerator;
    final detail = StringBuffer(formatHours(run.onSeconds / 3600));
    if (run.source == 'mixed') {
      detail.write(' · ${formatHours(run.generatorSeconds / 3600)} of it generator');
    }
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      title: Row(children: [
        Flexible(
          child: Text(_describeRun(run, now),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: isGen ? generatorColor : C.text)),
        ),
        if (run.live) ...[
          const SizedBox(width: 8),
          const Text('live', style: TextStyle(fontSize: 11, color: C.grid)),
        ],
      ]),
      subtitle: Text(detail.toString(), style: const TextStyle(fontSize: 11.5, color: C.faint)),
      trailing: _busy == run
          ? const SizedBox(
              width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : isGen
              ? FilledButton.icon(
                  onPressed: _busy != null ? null : () => _toggleRun(run),
                  icon: const Icon(Icons.bolt, size: 16),
                  label: const Text('Generator'),
                  style: FilledButton.styleFrom(
                    backgroundColor: generatorColor,
                    foregroundColor: C.bg,
                    visualDensity: VisualDensity.compact,
                  ),
                )
              : OutlinedButton(
                  onPressed: _busy != null ? null : () => _toggleRun(run),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: C.text,
                    side: const BorderSide(color: C.border),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('Mark'),
                ),
    );
  }

  Widget _markRow(GridMark mark) {
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      title: Text(_describeMark(mark),
          style: TextStyle(
              fontSize: 13.5, color: mark.source == sourceGenerator ? generatorColor : C.grid)),
      subtitle: mark.note == null
          ? null
          : Text(mark.note!, style: const TextStyle(fontSize: 11.5, color: C.faint)),
      trailing: _busy == mark
          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : IconButton(
              icon: const Icon(Icons.delete_outline, size: 20, color: C.faint),
              onPressed: _busy != null ? null : () => _run(mark, () => state.api.deleteGridSource(mark.id)),
            ),
    );
  }
}
