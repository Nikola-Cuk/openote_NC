import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show DragStartBehavior, EagerGestureRecognizer, kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../canvas/diagram_links.dart';
import '../core/platform_open.dart';
import '../core/local_paths.dart';
import '../model/models.dart';
import '../model/timeline.dart';
import '../state/app_state.dart';
import '../ui/color_picker.dart';
import '../ui/local_path_links.dart';
import '../ui/onote_dialog.dart';
import '../ui/reminder_time_picker.dart';
import 'timeline_scale.dart';

typedef _AxisItem = ({
  String id,
  DateTime day,
  double width,
  int? eventIndex,
  List<TimelineEvent> reminders,
});

class TimelineBlockView extends StatefulWidget {
  const TimelineBlockView({super.key, required this.block, required this.app});

  final Block block;
  final AppState app;

  @override
  State<TimelineBlockView> createState() => _TimelineBlockViewState();
}

class _TimelineBlockViewState extends State<TimelineBlockView> {
  final _scroll = ScrollController();
  final _cardKeys = <String, GlobalKey>{};
  String _query = '';
  String? _focusedEvent;
  DateTime? _focusedDay;
  bool? _readOnlyScale;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  AppState get app => widget.app;
  Block get block => widget.block;
  TimelineScaleStyle get _scaleStyle =>
      TimelineScaleStyle.fromJson(block.content[timelineScaleKey]);

  bool get _viewScale => _readOnlyScale ?? _scaleStyle.enabled;

  void _saveScale(Map<String, Object?> style) {
    if (!app.canEditTimeline(block)) return;
    app.pushUndo();
    setState(() {
      _readOnlyScale = null;
      block.content[timelineScaleKey] = style;
    });
    app.updateBlock(block);
  }

  Future<void> _configureScale() async {
    final style = await editTimelineScale(context, _scaleStyle, (context, color) =>
        showOnoteColorPicker(context, app, title: 'Line colour', initial: color, allowAuto: true));
    if (mounted && style != null) _saveScale(style.toJson());
  }

  Future<void> _editConnection(TimelineEvent source, [DiagramConnection? existing]) async {
    final targets = {
      for (final event in TimelineEvent.of(block))
        if (event.id != source.id)
          event.id: '${event.title} · ${timelineDateLabel(event.day)}',
    };
    if (targets.isEmpty) return;
    final result = await editDiagramConnector(context, from: source.id, targets: targets,
      initial: existing, existing: existing != null, defaultFlow: DiagramFlow.forward);
    if (!mounted || result == null || !app.canEditTimeline(block)) return;
    final (edge, remove) = result;
    final ids = TimelineEvent.of(block).map((event) => event.id).toSet();
    if (!remove && (edge == null || !ids.contains(edge.from) || !ids.contains(edge.to))) return;
    final links = timelineConnections(block);
    if (remove && !links.any((edge) => edge.id == existing?.id)) return;
    app.pushUndo();
    setState(() => block.content[timelineConnectionsKey] = [
      for (final link in links)
        if (link.id != existing?.id) link.toJson(),
      if (!remove) edge!.toJson(),
    ]);
    app.updateBlock(block);
  }

  Future<void> _eventMenu(TimelineEvent event, Offset position) async {
    final events = TimelineEvent.of(block);
    final titles = {for (final event in events) event.id: event.title};
    final links = timelineConnections(block).where((edge) => edge.from == event.id).toList();
    final chosen = await showMenu<String>(
      context: context,
      position: RelativeRect.fromSize(Rect.fromLTWH(position.dx, position.dy, 0, 0),
          MediaQuery.sizeOf(context)),
      items: [
        PopupMenuItem(value: 'connect', enabled: events.length > 1,
          child: const Text('Connect to')),
        for (final link in links)
          PopupMenuItem(value: link.id, child: Text('Edit connection to ${titles[link.to]}')),
      ],
    );
    if (!mounted || chosen == null || !app.canEditTimeline(block)) return;
    if (chosen == 'connect') {
      await _editConnection(event);
    } else {
      final selected = links.where((link) => link.id == chosen).firstOrNull;
      if (selected != null) await _editConnection(event, selected);
    }
  }

  Future<void> _edit({TimelineEvent? event, bool reminder = false}) async {
    app.select(block.id);
    final existing = event == null ? null : app.timelineReminder(block, event);
    final result = await showDialog<_EventEdit>(
      context: context,
      builder: (context) => _EventDialog(
        event: event,
        reminderAt: existing != null && !existing.dismissed ? existing.at : null,
        startWithReminder: reminder,
        app: app,
        categories: timelineCategories(block),
      ),
    );
    if (!mounted || result == null) return;
    if (result.remove && event != null) {
      app.removeTimelineEvent(block, event);
      return;
    }
    final saved = result.event;
    if (saved != null) {
      app.saveTimelineEvent(block, saved, reminderAt: result.reminderAt,
          changeReminder: result.changeReminder);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final events = app.timelineEvents(block);
    final editable = app.canEditTimeline(block);
    return Material(
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListenableBuilder(
        listenable: app.planner,
        builder: (context, _) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 6, 2),
              child: Row(children: [
                Icon(Icons.timeline, size: 19, color: colors.primary),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Timeline', maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
                PopupMenuButton<double>(
                  tooltip: 'Timeline zoom',
                  initialValue: _zoom,
                  icon: const Icon(Icons.zoom_out_map, size: 19),
                  onSelected: (value) => _setZoom(events, value),
                  itemBuilder: (_) => [
                    for (final level in _zoomLevels)
                      CheckedPopupMenuItem(
                        value: level,
                        checked: level == _zoom,
                        child: Text('${(level * 100).round()}% · ${_scaleName(level)}'),
                      ),
                  ],
                ),
                IconButton(
                  tooltip: 'View timescale',
                  constraints: _headerButton,
                  padding: EdgeInsets.zero,
                  isSelected: _viewScale,
                  icon: const Icon(Icons.calendar_view_week_outlined, size: 19),
                  selectedIcon: const Icon(Icons.calendar_view_week, size: 19),
                  onPressed: () {
                    final visible = !_viewScale;
                    if (editable) {
                      _saveScale({..._scaleStyle.toJson(), 'enabled': visible});
                    } else {
                      setState(() => _readOnlyScale = visible);
                    }
                  },
                ),
                IconButton(
                  tooltip: 'Timescale settings',
                  constraints: _headerButton,
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.tune, size: 19),
                  onPressed: editable ? _configureScale : null,
                ),
                IconButton(
                  tooltip: 'Add reminder event',
                  constraints: _headerButton,
                  padding: EdgeInsets.zero,
                  onPressed: editable ? () => _edit(reminder: true) : null,
                  icon: const Icon(Icons.notification_add_outlined, size: 19),
                ),
                IconButton(
                  tooltip: 'Add timeline event',
                  constraints: _headerButton,
                  padding: EdgeInsets.zero,
                  onPressed: editable ? () => _edit() : null,
                  icon: const Icon(Icons.add, size: 21),
                ),
              ]),
            ),
            _navigation(events),
            const Divider(height: 1),
            Expanded(
              child: events.isEmpty
                  ? Center(
                      child: Text('Add an event to start the timeline.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: colors.onSurfaceVariant)),
                    )
                  : LayoutBuilder(builder: (context, constraints) =>
                      _track(context, events, constraints, editable)),
            ),
          ],
        ),
      ),
    );
  }

  static const _zoomLevels = [0.24, 0.32, 0.45, 0.60, 0.8, 1.0, 1.25, 1.5];
  static const _headerButton = BoxConstraints.tightFor(width: 32, height: 34);
  double _zoom = 1;
  String? _resizingEvent;
  Size? _resizePreview;
  Size? _resizeStartSize;
  Offset? _resizeStartPointer;
  int? _resizePointer;
  String? _movingEvent;
  Offset? _moveStart;
  Offset? _movePreview;

  Offset _eventOffset(TimelineEvent event) =>
      _movingEvent == event.id && _movePreview != null
          ? _movePreview!
          : Offset(event.details.offsetX, event.details.offsetY);

  void _finishMove({required bool save}) {
    final id = _movingEvent;
    final offset = _movePreview;
    if (save && id != null && offset != null) {
      app.moveTimelineEvent(block, id, offset);
    }
    setState(() {
      _movingEvent = null;
      _moveStart = null;
      _movePreview = null;
    });
  }

  Size _eventSize(TimelineEvent event) {
    if (_resizingEvent == event.id && _resizePreview != null) return _resizePreview!;
    final details = event.details;
    if (details.shape == TimelineShape.circle) {
      final diameter = math.min(details.width ?? 96.0, details.height ?? 96.0).clamp(72.0, 280.0);
      return Size.square(diameter);
    }
    return Size(details.width ?? 154, details.height ?? 96);
  }

  List<_AxisItem> _axisItems(List<TimelineEvent> events) {
    final reminders = <DateTime, List<TimelineEvent>>{};
    for (final event in events) {
      final reminder = app.timelineReminder(block, event);
      if (reminder == null || reminder.dismissed) continue;
      final day = DateUtils.dateOnly(reminder.at.toLocal());
      (reminders[day] ??= []).add(event);
    }
    return <_AxisItem>[
      for (var i = 0; i < events.length; i++)
        (id: events[i].id, day: events[i].day, width: _eventSize(events[i]).width,
          eventIndex: i, reminders: const <TimelineEvent>[]),
      for (final entry in reminders.entries)
        (id: 'reminder-${_dayNumber(entry.key)}', day: entry.key, width: 84.0,
          eventIndex: null, reminders: entry.value),
    ]..sort((first, second) {
      final byDay = _dayNumber(first.day).compareTo(_dayNumber(second.day));
      if (byDay != 0) return byDay;
      return (first.eventIndex ?? events.length).compareTo(second.eventIndex ?? events.length);
    });
  }

  List<double> _centers(List<_AxisItem> items) {
    final span = math.max(1, _dayNumber(items.last.day) - _dayNumber(items.first.day));
    final result = <double>[10 + items.first.width * _zoom / 2];
    for (var i = 1; i < items.length; i++) {
      final gap = _dayNumber(items[i].day) - _dayNumber(items[i - 1].day);
      final halfWidths = (items[i - 1].width + items[i].width) / 2;
      result.add(result.last + (halfWidths + 10 + 190 * gap / span) * _zoom);
    }
    return result;
  }

  int _dayNumber(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;

  double _boundary(List<_AxisItem> items, List<double> centers, int index) {
    if (index == 0) return 8;
    final previousRight = centers[index - 1] + items[index - 1].width * _zoom / 2;
    final nextLeft = centers[index] - items[index].width * _zoom / 2;
    return (previousRight + nextLeft) / 2;
  }

  (int, int, int) _period(DateTime date, double zoom) => (
        date.year,
        zoom <= .32 ? 1 : date.month,
        zoom <= .60 ? 1 : date.day,
      );

  String _scaleName(double zoom) => zoom <= .32 ? 'Years' : (zoom <= .60 ? 'Months' : 'Days');

  String _periodLabel(BuildContext context, DateTime day) {
    if (_zoom <= .32) return day.year.toString();
    if (_zoom <= .60) return DateFormat.yMMM(Localizations.localeOf(context).toString()).format(day);
    return timelineDateLabel(day);
  }

  TimelineScaleLayout? _scaleLayout(BuildContext context, List<_AxisItem> items) {
    if (!_viewScale) return null;
    final unit = _zoom <= .32 ? TimelineScaleUnit.year
        : _zoom <= .60 ? TimelineScaleUnit.month : TimelineScaleUnit.day;
    final sampleLabels = switch (unit) {
      TimelineScaleUnit.day => ['88.88.8888'],
      TimelineScaleUnit.year => ['8888'],
      TimelineScaleUnit.month => [
        for (var month = 1; month <= 12; month++)
          _periodLabel(context, DateTime(8888, month)),
      ],
    };
    var widest = 0.0;
    final painter = TextPainter(textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context), maxLines: 1);
    for (final label in sampleLabels) {
      painter.text = TextSpan(text: label, style: DefaultTextStyle.of(context)
          .style.copyWith(fontSize: 10));
      painter.layout();
      widest = math.max(widest, painter.width);
    }
    painter.dispose();
    return TimelineScaleLayout(unit, widest.ceilToDouble() + 10,
        items.map((item) => item.day).toList(),
        items.map((item) => item.width * _zoom).toList());
  }

  double _dayPosition(List<_AxisItem> items, List<double> centers, DateTime day) {
    final wanted = _dayNumber(day);
    var previousDay = _dayNumber(items.first.day);
    var previousX = _boundary(items, centers, 0);
    if (wanted <= previousDay) return previousX;
    for (var i = 1; i < items.length; i++) {
      final nextDay = _dayNumber(items[i].day);
      if (nextDay == previousDay) continue;
      final nextX = _boundary(items, centers, i);
      if (wanted <= nextDay) {
        return previousX + (nextX - previousX) * (wanted - previousDay) / (nextDay - previousDay);
      }
      previousDay = nextDay;
      previousX = nextX;
    }
    return centers.last;
  }

  void _setZoom(List<TimelineEvent> events, double value) {
    if (_zoom == value) return;
    final position = _scroll.hasClients ? _scroll.position : null;
    final middle = position == null ? 0.0 : position.pixels + position.viewportDimension / 2;
    final scaledMiddle = 10 + (middle - 10) * value / _zoom;
    final items = _viewScale && events.isNotEmpty ? _axisItems(events) : null;
    final before = items == null ? null : _scaleLayout(context, items);
    final anchor = before == null ? null : before.unit.date(before.periodAt(middle));
    setState(() => _zoom = value);
    final after = items == null ? null : _scaleLayout(context, items);
    if (anchor != null && after != null) {
      _reveal(after.start(after.unit.periodIndex(anchor).clamp(after.first, after.last)));
    } else if (events.isNotEmpty) {
      _reveal(scaledMiddle);
    }
  }

  void _startResize(TimelineEvent event, Offset pointer) {
    final size = _eventSize(event);
    setState(() {
      _resizingEvent = event.id;
      _resizeStartSize = size;
      _resizePreview = size;
      _resizeStartPointer = pointer;
    });
  }

  void _resize(TimelineEvent event, Offset pointer, {required bool above}) {
    final start = _resizeStartSize;
    final anchor = _resizeStartPointer;
    if (_resizingEvent != event.id || start == null || anchor == null) return;
    final delta = (pointer - anchor) / _zoom;
    final heightDelta = above ? -delta.dy : delta.dy;
    setState(() {
      if (event.details.shape == TimelineShape.circle) {
        final change = delta.dx.abs() >= heightDelta.abs() ? delta.dx : heightDelta;
        _resizePreview = Size.square((start.width + change).clamp(72.0, 280.0));
      } else {
        _resizePreview = Size(
          (start.width + delta.dx).clamp(72.0, 480.0),
          (start.height + heightDelta).clamp(56.0, 280.0),
        );
      }
    });
  }

  void _finishResize({required bool save}) {
    final id = _resizingEvent;
    final size = _resizePreview;
    if (save && id != null && size != null && size != _resizeStartSize) {
      app.resizeTimelineEvent(block, id, size);
    }
    setState(() {
      _resizingEvent = null;
      _resizePreview = null;
      _resizeStartSize = null;
      _resizeStartPointer = null;
      _resizePointer = null;
    });
  }

  void _reveal(double x) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final target = (x - position.viewportDimension / 2)
          .clamp(0.0, position.maxScrollExtent);
      _scroll.animateTo(target, duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic);
    });
  }

  List<TimelineEvent> _matches(List<TimelineEvent> events) => _query.isEmpty
      ? const []
      : events.where((event) => [
            event.title, event.details.category, event.details.note,
            event.details.location, event.details.url,
          ].any((value) => value.toLowerCase().contains(_query))).toList();

  void _jumpToEvent(TimelineEvent event) {
    setState(() {
      _focusedEvent = event.id;
      _focusedDay = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _cardKeys[event.id]?.currentContext;
      if (!mounted || card == null) return;
      Scrollable.ensureVisible(card, alignment: .5,
        duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
    });
  }

  Future<void> _goToDate(List<TimelineEvent> events) async {
    final first = DateTime(1700), last = DateTime(2500, 12, 31);
    final initial = _focusedDay ?? events.first.day;
    final day = await showDatePicker(
      context: context,
      calendarDelegate: const _TimelineCalendar(),
      initialDate: initial.isBefore(first) ? first : (initial.isAfter(last) ? last : initial),
      firstDate: first,
      lastDate: last,
    );
    if (!mounted || day == null) return;
    final currentEvents = app.timelineEvents(block);
    if (currentEvents.isEmpty) return;
    setState(() {
      _focusedDay = day;
      _focusedEvent = null;
    });
    final items = _axisItems(currentEvents);
    final scale = _scaleLayout(context, items);
    _reveal(scale == null ? _dayPosition(items, _centers(items), day)
        : scale.start(scale.unit.periodIndex(day).clamp(scale.first, scale.last)));
  }

  Widget _navigation(List<TimelineEvent> events) {
    final matches = _matches(events);
    final at = matches.indexWhere((event) => event.id == _focusedEvent);
    void step(int direction) {
      final index = at < 0
          ? (direction > 0 ? 0 : matches.length - 1)
          : (at + direction) % matches.length;
      _jumpToEvent(matches[index]);
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 6, 4),
      child: Row(children: [
        Expanded(child: TextField(
          key: const ValueKey('timeline-search'),
          decoration: const InputDecoration(
            hintText: 'Search events', isDense: true, prefixIcon: Icon(Icons.search, size: 17),
          ),
          onChanged: (value) {
            setState(() {
              _query = value.trim().toLowerCase();
              _focusedDay = null;
              _focusedEvent = null;
            });
            final updated = _matches(events);
            if (updated.isNotEmpty) _jumpToEvent(updated.first);
          },
          onSubmitted: (_) { if (matches.isNotEmpty) step(1); },
        )),
        if (_query.isNotEmpty) ...[
          const SizedBox(width: 6),
          Text(matches.isEmpty ? '0' : '${at < 0 ? 0 : at + 1}/${matches.length}'),
          IconButton(
            tooltip: 'Previous event match',
            icon: const Icon(Icons.chevron_left),
            visualDensity: VisualDensity.compact,
            onPressed: matches.isEmpty ? null : () => step(-1),
          ),
          IconButton(
            tooltip: 'Next event match',
            icon: const Icon(Icons.chevron_right),
            visualDensity: VisualDensity.compact,
            onPressed: matches.isEmpty ? null : () => step(1),
          ),
        ],
        IconButton(
          tooltip: 'Go to date',
          icon: const Icon(Icons.calendar_month_outlined),
          visualDensity: VisualDensity.compact,
          onPressed: events.isEmpty ? null : () => _goToDate(events),
        ),
      ]),
    );
  }

  Widget _track(BuildContext context, List<TimelineEvent> events,
      BoxConstraints constraints, bool editable) {
    final colors = Theme.of(context).colorScheme;
    final items = _axisItems(events);
    final scale = _scaleLayout(context, items);
    final style = _scaleStyle;
    final axisCenters = scale?.centers ?? _centers(items);
    final centers = [
      for (var i = 0; i < items.length; i++)
        if (items[i].eventIndex != null) axisCenters[i],
    ];
    final eventIds = events.map((event) => event.id).toSet();
    _cardKeys.removeWhere((id, _) => !eventIds.contains(id));
    final sizes = events.map((event) => _eventSize(event) * _zoom).toList();
    final maxCardHeight = sizes.map((size) => size.height).reduce(math.max);
    const labelBand = 24.0;
    const labelGap = 4.0;
    final footerTop = constraints.maxHeight - labelBand;
    final baseMiddle =
        math.max((constraints.maxHeight - labelBand) / 2, maxCardHeight + 32);
    final positions = [
      for (var i = 0; i < events.length; i++)
        Rect.fromLTWH(
          math.max(8.0, centers[i] - sizes[i].width / 2 + _eventOffset(events[i]).dx * _zoom),
          (i.isEven ? -23 - sizes[i].height : 23) + _eventOffset(events[i]).dy * _zoom,
          sizes[i].width,
          sizes[i].height,
        ),
    ];
    final middle = math.max(baseMiddle, 8 - positions.map((r) => r.top).reduce(math.min));
    final height = middle + math.max(baseMiddle, 8 + positions.map((r) => r.bottom).reduce(math.max));
    final width = math.max(
      math.max(constraints.maxWidth,
          scale?.width ?? axisCenters.last + items.last.width * _zoom / 2 + 10),
      positions.map((r) => r.right).reduce(math.max) + 10,
    );
    final pointSize = 30.0 * _zoom.clamp(.45, 1.0);
    final bellSize = math.max(18.0, pointSize);
    final focusedDay = _focusedDay;
    final gotoX = focusedDay == null ? null
        : scale == null ? _dayPosition(items, axisCenters, focusedDay)
        : scale.start(scale.unit.periodIndex(focusedDay).clamp(scale.first, scale.last));
    final periods = scale == null ? _periods(context, items, axisCenters, width)
        : <({String id, double x, double width, String label})>[];
    final edges = timelineConnections(block);
    final byId = {for (final event in events) event.id: event};
    return Scrollbar(
      key: const ValueKey('timeline-track-scrollbar'),
      controller: _scroll,
      thumbVisibility: width > constraints.maxWidth,
      // Keep labels in the horizontal viewport shared with the cards, but
      // outside the vertical scroll view used by oversized cards.
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: width,
          height: constraints.maxHeight,
          child: Stack(children: [
            Positioned.fill(
              bottom: labelBand,
              child: SingleChildScrollView(
                key: const ValueKey('timeline-track-body'),
                primary: false,
                child: SizedBox(
                  width: width,
                  height: height,
                  child: Stack(children: [
                    _tickLayer(context, scale, periods, style, middle, height,
                      constraints.maxWidth),
                    Positioned(
                      left: 8,
                      right: 10,
                      top: middle - 1,
                      child: Container(height: 2, color: colors.primary.withValues(alpha: .35)),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(
                          key: const ValueKey('timeline-event-connectors'),
                          painter: _EventConnectors([
                            for (var i = 0; i < events.length; i++)
                              (
                                point: Offset(centers[i], middle),
                                card: positions[i].shift(Offset(0, middle)),
                                color: _accent(events[i], colors).withValues(alpha: .55),
                              ),
                          ]),
                        ),
                      ),
                    ),
                    if (edges.isNotEmpty)
                      Positioned.fill(child: DiagramConnectionLayer(
                        key: const ValueKey('timeline-event-links'),
                        app: app,
                        frames: {
                          for (var i = 0; i < events.length; i++)
                            events[i].id: positions[i].shift(Offset(0, middle)),
                        },
                        visible: Rect.fromLTWH(0, 0, width, height),
                        edges: edges,
                        onEdit: editable ? (edge) => _editConnection(byId[edge.from]!, edge) : null,
                      )),
                    for (var i = 0; i < events.length; i++)
                      Positioned.fromRect(
                        key: _cardKeys.putIfAbsent(events[i].id, GlobalKey.new),
                        rect: positions[i].shift(Offset(0, middle)),
                        child: _eventTile(context, events[i], editable, above: i.isEven),
                      ),
                    for (var i = 0; i < events.length; i++)
                      Positioned(
                        left: centers[i] - pointSize / 2,
                        top: middle - pointSize / 2,
                        child: _eventPoint(context, events[i], editable, pointSize),
                      ),
                    for (var i = 0; i < items.length; i++)
                      if (items[i].reminders.isNotEmpty)
                        Positioned(
                          left: axisCenters[i] - bellSize / 2,
                          top: middle - bellSize / 2,
                          child: _reminderPoint(context, items[i], bellSize),
                        ),
                    if (gotoX != null) ...[
                      Positioned(
                        left: gotoX,
                        top: 6,
                        bottom: 0,
                        child: IgnorePointer(key: const ValueKey('timeline-goto-marker'),
                            child: Container(width: 1.5, color: colors.primary.withValues(alpha: .65))),
                      ),
                      Positioned(
                        left: (gotoX - 60).clamp(0.0, math.max(0.0, width - 120)),
                        width: math.min(width, 120.0),
                        top: middle + 8,
                        child: IgnorePointer(child: Text(
                          timelineDateLabel(_focusedDay!),
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 10, color: colors.primary),
                        )),
                      ),
                    ],
                  ]),
                ),
              ),
            ),
            Positioned.fill(child: ListenableBuilder(listenable: _scroll,
              builder: (context, _) => Stack(children: [
                for (final period in _visiblePeriods(context, scale, periods, constraints.maxWidth)) ...[
                  if (style.extendToBottom)
                    Positioned(
                      left: period.x, top: footerTop, height: labelGap,
                      width: _tickWidth(style),
                      child: _tick(context, style, 'timeline-period-footer-${period.id}'),
                    ),
                  _periodText(context, period, top: footerTop + labelGap),
                ],
              ]),
            )),
          ]),
        ),
      ),
    );
  }

  Iterable<({String id, double x, double width, String label})> _visiblePeriods(
      BuildContext context, TimelineScaleLayout? scale,
      List<({String id, double x, double width, String label})> periods,
      double viewportWidth) sync* {
    if (scale == null) {
      yield* periods;
      return;
    }
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    final first = scale.periodAt(offset - scale.step);
    final last = scale.periodAt(offset + viewportWidth + scale.step);
    for (var index = first; index <= last; index++) {
      final day = scale.unit.date(index);
      yield (id: 'scale-$index', x: scale.start(index), width: scale.step - 6,
          label: _periodLabel(context, day));
    }
  }

  Widget _periodText(BuildContext context,
      ({String id, double x, double width, String label}) period,
      {required double top}) => Positioned(
    left: period.x + 3, top: top, width: period.width,
    child: Tooltip(message: period.label, child: Text(
      period.label, key: ValueKey('timeline-period-label-${period.id}'),
      maxLines: 1, overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 10, color: Theme.of(context).colorScheme.onSurfaceVariant),
    )),
  );

  double _tickWidth(TimelineScaleStyle style) => style.stroke == DiagramStroke.doubleLine
      ? style.thickness * 3 : style.thickness;

  Widget _tick(BuildContext context, TimelineScaleStyle style, String id) =>
      IgnorePointer(child: CustomPaint(
        key: ValueKey(id),
        painter: TimelineTickPainter(style, onoteColorFromHex(style.color) ??
            Theme.of(context).colorScheme.outlineVariant.withValues(alpha: .65)),
      ));

  Widget _tickLayer(BuildContext context, TimelineScaleLayout? scale,
      List<({String id, double x, double width, String label})> periods,
      TimelineScaleStyle style, double middle, double height, double viewportWidth) {
    final top = style.fullHeight ? 8.0 : math.max(0.0, middle - style.length);
    final bottom = style.extendToBottom ? height : math.min(height, middle + style.lengthDown);
    return Positioned.fill(child: ListenableBuilder(listenable: _scroll,
      builder: (context, _) => Stack(children: [
        for (final period in _visiblePeriods(context, scale, periods, viewportWidth))
          Positioned(
            left: period.x, top: top, width: _tickWidth(style), height: math.max(0.0, bottom - top),
            child: _tick(context, style, 'timeline-period-line-${period.id}'),
          ),
      ]),
    ));
  }

  List<({String id, double x, double width, String label})> _periods(
      BuildContext context, List<_AxisItem> items, List<double> centers, double width) {
    final starts = [for (var i = 0; i < items.length; i++)
      if (i == 0 || _period(items[i].day, _zoom) != _period(items[i - 1].day, _zoom)) i];
    final periods = <({String id, double x, double width, String label})>[];
    for (var i = 0; i < starts.length; i++) {
      final item = items[starts[i]];
      final x = _boundary(items, centers, starts[i]);
      final end = i + 1 < starts.length
          ? _boundary(items, centers, starts[i + 1]) : width;
      periods.add((id: item.id, x: x, width: math.max(0.0, end - x - 6),
          label: _periodLabel(context, item.day)));
    }
    return periods;
  }

  Widget _reminderPoint(BuildContext context, _AxisItem item, double size) {
    final colors = Theme.of(context).colorScheme;
    final events = item.reminders;
    final day = timelineDateLabel(item.day);
    final single = events.length == 1;
    final icon = SizedBox.square(
      dimension: size,
      child: Icon(single ? Icons.notifications_outlined : Icons.notifications_active_outlined,
        size: size * .62, color: colors.onTertiaryContainer),
    );
    return Tooltip(
      key: ValueKey('timeline-reminder-$day'),
      message: single ? '$day · Reminder for ${events.single.title}'
          : '$day · ${events.length} reminders',
      child: Material(
        color: colors.tertiaryContainer,
        shape: CircleBorder(side: BorderSide(color: colors.tertiary)),
        child: single
            ? InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _jumpToEvent(events.single),
                child: icon,
              )
            : PopupMenuButton<TimelineEvent>(
                tooltip: '',
                onSelected: _jumpToEvent,
                itemBuilder: (context) => [
                  for (final event in events)
                    PopupMenuItem(value: event,
                      child: Text('${event.title} · ${timelineDateLabel(event.day)}')),
                ],
                child: icon,
              ),
      ),
    );
  }

  Offset _timelinePoint(Offset global) =>
      (context.findRenderObject()! as RenderBox).globalToLocal(global);

  Widget _eventTile(BuildContext context, TimelineEvent event, bool editable,
      {required bool above}) {
    final size = _eventSize(event);
    final movable = editable && event.details.showResizeHandle;
    Widget content = FittedBox(
      fit: BoxFit.fill,
      child: SizedBox.fromSize(size: size, child: _eventLabel(context, event, editable)),
    );
    if (movable) {
      content = Listener(
        onPointerDown: (pointer) {
          if ((pointer.buttons & kPrimaryButton) != 0) {
            app.claimedPointers.add(pointer.pointer);
          }
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.move,
          child: GestureDetector(
            dragStartBehavior: DragStartBehavior.down,
            onPanStart: (drag) {
              _moveStart = _timelinePoint(drag.globalPosition);
              _movePreview = _eventOffset(event);
              _movingEvent = event.id;
            },
            onPanUpdate: (drag) {
              final start = _moveStart;
              if (start == null) return;
              final delta = (_timelinePoint(drag.globalPosition) - start) / _zoom;
              setState(() => _movePreview = Offset(
                (event.details.offsetX + delta.dx).clamp(-2000.0, 2000.0),
                (event.details.offsetY + delta.dy).clamp(-2000.0, 2000.0),
              ));
            },
            onPanEnd: (_) => _finishMove(save: true),
            onPanCancel: () => _finishMove(save: false),
            child: content,
          ),
        ),
      );
    }
    return GestureDetector(
      key: ValueKey('timeline-event-${event.id}'),
      onSecondaryTapUp: editable ? (details) => _eventMenu(event, details.globalPosition) : null,
      child: Stack(
      fit: StackFit.expand,
      children: [
        content,
        if (movable)
          Positioned(
            right: 0,
            top: above ? 0 : null,
            bottom: above ? null : 0,
            width: 19,
            height: 19,
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (pointer) {
                if (_resizePointer != null || (pointer.buttons & kPrimaryButton) == 0) return;
                _resizePointer = pointer.pointer;
                app.claimedPointers.add(pointer.pointer);
                _startResize(event, _timelinePoint(pointer.position));
              },
              onPointerMove: (pointer) {
                if (pointer.pointer == _resizePointer) {
                  _resize(event, _timelinePoint(pointer.position), above: above);
                }
              },
              onPointerUp: (pointer) {
                if (pointer.pointer == _resizePointer) _finishResize(save: true);
              },
              onPointerCancel: (pointer) {
                if (pointer.pointer == _resizePointer) _finishResize(save: false);
              },
              child: Tooltip(
                message: 'Resize event',
                child: MouseRegion(
                  cursor: above ? SystemMouseCursors.resizeUpRightDownLeft
                      : SystemMouseCursors.resizeUpLeftDownRight,
                  child: RawGestureDetector(
                    key: ValueKey('timeline-resize-${event.id}'),
                    behavior: HitTestBehavior.opaque,
                    // The handle takes this pointer before either scroll view
                    // can consume a short move as a scroll gesture.
                    gestures: {
                      EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                          EagerGestureRecognizer.new, (_) {}),
                    },
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Transform.flip(flipY: above, child: const Icon(Icons.open_in_full, size: 12)),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
      ),
    );
  }

  Widget _eventPoint(BuildContext context, TimelineEvent event, bool editable, double size) {
    final colors = Theme.of(context).colorScheme;
    final hasCanvas = app.node(event.canvasPageId) != null;
    final accent = _accent(event, colors);
    final open = hasCanvas || editable;
    return Tooltip(
      key: ValueKey('timeline-point-${event.id}'),
      message: hasCanvas ? 'Open canvas for ${event.title}' : 'Create canvas for ${event.title}',
      child: Material(
        color: hasCanvas ? accent : Color.alphaBlend(accent.withValues(alpha: .24), colors.surface),
        shape: CircleBorder(side: BorderSide(color: accent, width: 1.5)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: open ? () => app.openTimelineCanvas(block, event) : null,
          child: SizedBox(
            width: size, height: size,
            child: Icon(hasCanvas ? Icons.layers_outlined : Icons.add, size: size * .56,
                color: hasCanvas ? colors.onPrimary : colors.onPrimaryContainer),
          ),
        ),
      ),
    );
  }

  Color _accent(TimelineEvent event, ColorScheme colors) =>
      onoteColorFromHex(event.details.accent) ?? colors.primary;

  Widget _eventLabel(BuildContext context, TimelineEvent event, bool editable) {
    final colors = Theme.of(context).colorScheme;
    final details = event.details;
    final reminder = app.timelineReminder(block, event);
    final hasReminder = reminder != null && !reminder.dismissed;
    final date = timelineDateLabel(event.day);
    final accent = _accent(event, colors);
    final focused = _focusedEvent == event.id;
    final shape = _EventCardBorder(details.shape,
        BorderSide(color: focused || details.accent != null
            ? accent : colors.outlineVariant, width: focused ? 2 : 1));
    final ink = onoteColorFromHex(details.textColor) ?? colors.onSurface;
    final circle = details.shape == TimelineShape.circle;
    final decision = details.shape == TimelineShape.decision;
    final padding = circle || decision
        ? const EdgeInsets.symmetric(horizontal: 17, vertical: 15)
        : EdgeInsets.symmetric(
            horizontal: details.shape == TimelineShape.parallelogram ? 23 : 9,
            vertical: 6);
    final horizontal = switch (details.horizontal) {
      TimelineHorizontal.left => (-1.0, CrossAxisAlignment.start, TextAlign.left, WrapAlignment.start),
      TimelineHorizontal.center => (0.0, CrossAxisAlignment.center, TextAlign.center, WrapAlignment.center),
      TimelineHorizontal.right => (1.0, CrossAxisAlignment.end, TextAlign.right, WrapAlignment.end),
    };
    final vertical = switch (details.vertical) {
      TimelineVertical.top => -1.0,
      TimelineVertical.center => 0.0,
      TimelineVertical.bottom => 1.0,
    };
    return Material(
      elevation: focused ? 3 : 1,
      color: onoteColorFromHex(details.background) ?? colors.surfaceContainer,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        customBorder: shape,
        mouseCursor: editable && details.showResizeHandle ? SystemMouseCursors.move : null,
        onTap: editable ? () => _edit(event: event)
            : app.isIssueTimeline(block) ? () => app.openTimelineCanvas(block, event) : null,
        child: Padding(
          padding: padding,
          child: Align(
            key: ValueKey('timeline-content-alignment-${event.id}'),
            alignment: Alignment(horizontal.$1, vertical),
            child: SingleChildScrollView(
              primary: false,
              child: DefaultTextStyle(
                textAlign: horizontal.$3,
                style: TextStyle(fontSize: 11, color: ink,
                    fontWeight: details.bold ? FontWeight.bold : FontWeight.normal),
                child: Column(mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: horizontal.$2, children: [
                  if (_zoom > .60) Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: horizontal.$4, children: [
                    Text(date, key: ValueKey('event-date-${event.id}'),
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10, color: ink)),
                    if (hasReminder)
                      Icon(Icons.notifications_active_outlined, size: 12, color: ink),
                    if (editable && !circle && !decision)
                      Icon(Icons.edit_outlined, size: 12, color: ink),
                  ]) else if (hasReminder)
                    Icon(Icons.notifications_active_outlined, size: 12, color: ink),
                  if (details.showTitle)
                    LocalPathText(event.title, app: app, key: ValueKey('event-title-${event.id}'),
                      style: const TextStyle(fontSize: 12)),
                  if (details.showNote && details.note.isNotEmpty)
                    LocalPathText(details.note, app: app),
                  if (details.showLocation && details.location.isNotEmpty)
                    LocalPathText(details.location, app: app),
                  if (details.showUrl && details.url.isNotEmpty)
                    if (localPathTarget(details.url) != null)
                      LocalPathText(details.url, app: app)
                    else
                    InkWell(
                      onTap: PlatformOpen.isOpenableUrl(details.url) ? () async {
                        final opened = await PlatformOpen.url(details.url);
                        if (!opened && context.mounted) {
                          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                            const SnackBar(content: Text('Could not open this URL.')));
                        }
                      } : null,
                      child: Text(details.url, style: const TextStyle(decoration: TextDecoration.underline)),
                    ),
                ]),
              ),
          ),
          ),
        ),
      ),
    );
  }
}

class _TimelineCalendar extends GregorianCalendarDelegate {
  const _TimelineCalendar();

  @override
  String formatCompactDate(DateTime date, MaterialLocalizations localizations) =>
      timelineDateLabel(date);

  @override
  String formatMediumDate(DateTime date, MaterialLocalizations localizations) =>
      timelineDateLabel(date);

  @override
  String dateHelpText(MaterialLocalizations localizations) => 'DD.MM.YYYY';

  @override
  DateTime? parseCompactDate(String? inputString, MaterialLocalizations localizations) {
    if (inputString == null) return null;
    try {
      return DateFormat('dd.MM.yyyy', 'en').parseStrict(inputString.trim());
    } on FormatException {
      return null;
    }
  }
}

class _EventConnectors extends CustomPainter {
  const _EventConnectors(this.connectors);

  final List<({Offset point, Rect card, Color color})> connectors;

  @override
  void paint(Canvas canvas, Size size) {
    for (final connector in connectors) {
      final paint = Paint()
        ..color = connector.color
        ..strokeWidth = 1.25;
      canvas.drawLine(connector.point, connector.card.center, paint);
    }
  }

  @override
  bool shouldRepaint(_EventConnectors oldDelegate) => oldDelegate.connectors != connectors;
}

class _EventCardBorder extends ShapeBorder {
  const _EventCardBorder(this.shape, this.side);

  final TimelineShape shape;
  final BorderSide side;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);

  @override
  ShapeBorder scale(double t) => _EventCardBorder(shape, side.scale(t));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final x = rect.left, y = rect.top, r = rect.right, b = rect.bottom;
    final w = rect.width, h = rect.height;
    return switch (shape) {
      TimelineShape.rectangle => Path()..addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(8))),
      TimelineShape.activity => Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(math.min(16.0, h / 2)))),
      TimelineShape.circle => Path()..addOval(rect),
      TimelineShape.parallelogram => Path()
        ..moveTo(x + 13, y)..lineTo(r, y)..lineTo(r - 13, b)..lineTo(x, b)..close(),
      TimelineShape.decision => Path()
        ..moveTo(x + w / 2, y)..lineTo(r, y + h / 2)
        ..lineTo(x + w / 2, b)..lineTo(x, y + h / 2)..close(),
      TimelineShape.note => Path()
        ..moveTo(x, y)..lineTo(r - 12, y)..lineTo(r, y + 12)
        ..lineTo(r, b)..lineTo(x, b)..close(),
    };
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect.deflate(side.width), textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final paint = side.toPaint();
    canvas.drawPath(getOuterPath(rect.deflate(side.width / 2)), paint);
    if (shape == TimelineShape.note) {
      canvas.drawPath(Path()
        ..moveTo(rect.right - 12, rect.top)
        ..lineTo(rect.right - 12, rect.top + 12)
        ..lineTo(rect.right, rect.top + 12), paint);
    }
  }
}

typedef _EventEdit = ({
  TimelineEvent? event,
  DateTime? reminderAt,
  bool changeReminder,
  bool remove,
});

class _EventDialog extends StatefulWidget {
  const _EventDialog({
    required this.event, required this.reminderAt, required this.startWithReminder,
    required this.app, required this.categories,
  });
  final AppState app;
  final List<String> categories;
  final TimelineEvent? event;
  final DateTime? reminderAt;
  final bool startWithReminder;

  @override
  State<_EventDialog> createState() => _EventDialogState();
}

class _EventDialogState extends State<_EventDialog> {
  final _form = GlobalKey<FormState>();
  late final _original = widget.event?.details ?? const TimelineEventDetails();
  late final _title = TextEditingController(text: widget.event?.title);
  late final _note = TextEditingController(text: _original.note);
  late final _location = TextEditingController(text: _original.location);
  late final _url = TextEditingController(text: _original.url);
  late final _categories = [...widget.categories];
  late String _category = _original.category;
  late TimelineShape _shape = _original.shape;
  late String? _accent = _original.accent;
  late String? _background = _original.background;
  late String? _textColor = _original.textColor;
  late bool _bold = _original.bold;
  late bool _showTitle = _original.showTitle;
  late bool _showNote = _original.showNote;
  late bool _showLocation = _original.showLocation;
  late bool _showUrl = _original.showUrl;
  late bool _showResizeHandle = _original.showResizeHandle;
  late TimelineHorizontal _horizontal = _original.horizontal;
  late TimelineVertical _vertical = _original.vertical;
  late DateTime _day = widget.event?.day ?? DateUtils.dateOnly(DateTime.now());
  late bool _remind = widget.startWithReminder || widget.reminderAt != null;
  late DateTime? _reminderAt =
      widget.reminderAt ?? (widget.startWithReminder ? _defaultReminder() : null);
  bool _customReminder = false;
  String? _reminderError;

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    _location.dispose();
    _url.dispose();
    super.dispose();
  }

  DateTime? _defaultReminder() {
    final now = DateTime.now();
    if (_day.isBefore(DateUtils.dateOnly(now))) return null;
    final at = DateTime(_day.year, _day.month, _day.day, 9);
    if (at.isAfter(now)) return at;
    final next = now.add(const Duration(minutes: 16));
    return DateTime(next.year, next.month, next.day, next.hour, next.minute);
  }

  Future<void> _pickDay() async {
    final first = DateTime(1700);
    final last = DateTime(2500, 12, 31);
    final selected = await showDatePicker(
      context: context,
      calendarDelegate: const _TimelineCalendar(),
      initialDate: _day.isBefore(first) || _day.isAfter(last) ? DateTime.now() : _day,
      firstDate: first,
      lastDate: last,
    );
    if (mounted && selected != null) setState(() {
      _day = selected;
      if (widget.reminderAt == null && _remind && !_customReminder) {
        _reminderAt = _defaultReminder();
      }
    });
  }

  Future<void> _pickTime() async {
    final hint = _reminderAt ?? DateTime(_day.year, _day.month, _day.day, 9);
    final result = await pickReminderTime(context, hint);
    if (mounted && result != null) setState(() {
      _reminderAt = result;
      _customReminder = true;
      _reminderError = null;
    });
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final at = _remind ? _reminderAt : null;
    if (_remind && at == null) {
      setState(() => _reminderError = 'Choose a date and time for the reminder.');
      return;
    }
    if (at != null && at != widget.reminderAt && !at.isAfter(DateTime.now())) {
      setState(() => _reminderError = 'Choose a reminder time in the future.');
      return;
    }
    Navigator.of(context).pop<_EventEdit>((
      event: TimelineEvent(id: widget.event?.id, title: _title.text.trim(), day: _day,
        details: TimelineEventDetails(
          category: _category, shape: _shape, accent: _accent, background: _background,
          textColor: _textColor, bold: _bold, note: _note.text.trim(),
          location: _location.text.trim(), url: _url.text.trim(), showTitle: _showTitle,
          showNote: _showNote, showLocation: _showLocation, showUrl: _showUrl,
          showResizeHandle: _showResizeHandle, width: _original.width, height: _original.height,
          offsetX: _original.offsetX, offsetY: _original.offsetY,
          horizontal: _horizontal, vertical: _vertical,
        )),
      reminderAt: at, changeReminder: at != widget.reminderAt, remove: false,
    ));
  }

  Future<void> _addCategory() async {
    final name = await promptForText(context, title: 'New event category', okLabel: 'Add');
    if (!mounted || name == null) return;
    setState(() {
      final existing = _categories.where((value) => value.toLowerCase() == name.toLowerCase()).firstOrNull;
      _category = existing ?? name;
      if (existing == null) _categories.add(name);
    });
  }

  Widget _field(String label, TextEditingController controller, bool visible,
      ValueChanged<bool> change, {bool requiredTitle = false, int maxLines = 1}) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(child: TextFormField(
        controller: controller, maxLines: maxLines, autofocus: requiredTitle,
        decoration: InputDecoration(labelText: label),
        contextMenuBuilder: (context, editable) =>
            localPathTextMenu(context, widget.app, editable),
        validator: requiredTitle ? (value) => (value ?? '').trim().isEmpty
            ? 'Enter a title for the event.' : null : null,
      )),
      const SizedBox(width: 8),
      Tooltip(message: 'Show $label on card', child: Switch(value: visible, onChanged: change)),
    ],
  );

  Widget _colour(String label, String? current, ValueChanged<String?> change) =>
      ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: CircleAvatar(radius: 10,
          backgroundColor: onoteColorFromHex(current) ?? Theme.of(context).colorScheme.outlineVariant),
        title: Text(label),
        trailing: Text(current ?? 'Automatic'),
        onTap: () async {
          final picked = await showOnoteColorPicker(context, widget.app,
              title: label, initial: current, allowAuto: true);
          if (mounted && picked != null) change(picked == 'auto' ? null : picked);
        },
      );

  Widget _group(String label, List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleMedium),
      for (final child in children) Padding(
        padding: const EdgeInsets.only(top: 6),
        child: child,
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final l = MaterialLocalizations.of(context);
    final at = _reminderAt;
    return AlertDialog(
      title: Text(widget.event == null ? 'New timeline event' : 'Edit timeline event'),
      content: SizedBox(
        width: 680,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: LayoutBuilder(builder: (context, constraints) {
              final event = _group('Event', [
                _field('Event title', _title, _showTitle,
                    (value) => setState(() => _showTitle = value), requiredTitle: true),
                ListTile(
                  leading: const Icon(Icons.event_outlined),
                  title: const Text('Timeline date'),
                  subtitle: Text(timelineDateLabel(_day)),
                  onTap: _pickDay,
                ),
                Row(children: [
                  Expanded(child: DropdownButtonFormField<String>(
                    initialValue: _category, isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('Uncategorized')),
                      for (final name in _categories)
                        DropdownMenuItem(value: name, child: Text(name, overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (value) => setState(() => _category = value ?? ''),
                  )),
                  IconButton(tooltip: 'Add category', onPressed: _addCategory,
                      icon: const Icon(Icons.add)),
                ]),
                _field('Note', _note, _showNote, (value) => setState(() => _showNote = value), maxLines: 2),
                _field('Location', _location, _showLocation, (value) => setState(() => _showLocation = value)),
                _field('URL', _url, _showUrl, (value) => setState(() => _showUrl = value)),
                SwitchListTile(
                  title: const Text('Remind me'),
                  value: _remind,
                  onChanged: (value) => setState(() {
                    _remind = value;
                    if (value) _reminderAt ??= _defaultReminder();
                    _reminderError = null;
                  }),
                ),
                if (_remind)
                  ListTile(
                    leading: const Icon(Icons.notifications_outlined),
                    title: Text(at == null ? 'Set reminder date and time'
                        : '${timelineDateLabel(at)} · ${l.formatTimeOfDay(TimeOfDay.fromDateTime(at))}'),
                    subtitle: _reminderError == null ? null : Text(_reminderError!,
                        style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    onTap: _pickTime,
                  ),
              ]);
              final appearance = _group('Appearance', [
                DropdownButtonFormField<TimelineShape>(
                  initialValue: _shape,
                  decoration: const InputDecoration(labelText: 'Shape'),
                  items: [for (final shape in TimelineShape.values)
                    DropdownMenuItem(value: shape, child: Text(shape.label))],
                  onChanged: (value) { if (value != null) setState(() => _shape = value); },
                ),
                _colour('Event colour', _accent, (value) => setState(() => _accent = value)),
                _colour('Shape background', _background, (value) => setState(() => _background = value)),
                _colour('Text colour', _textColor, (value) => setState(() => _textColor = value)),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Bold text'),
                    value: _bold, onChanged: (value) => setState(() => _bold = value)),
                SwitchListTile(
                  key: const ValueKey('timeline-show-resize-handle'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show resize handle'),
                  subtitle: const Text('Drag the card to move it.'),
                  value: _showResizeHandle,
                  onChanged: (value) => setState(() => _showResizeHandle = value),
                ),
                Row(children: [
                  Expanded(child: DropdownButtonFormField<TimelineHorizontal>(
                    key: const ValueKey('timeline-horizontal-alignment'),
                    initialValue: _horizontal,
                    decoration: const InputDecoration(labelText: 'Horizontal alignment'),
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: TimelineHorizontal.left, child: Text('Left')),
                      DropdownMenuItem(value: TimelineHorizontal.center, child: Text('Center')),
                      DropdownMenuItem(value: TimelineHorizontal.right, child: Text('Right')),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _horizontal = value);
                    },
                  )),
                  const SizedBox(width: 16),
                  Expanded(child: DropdownButtonFormField<TimelineVertical>(
                    key: const ValueKey('timeline-vertical-alignment'),
                    initialValue: _vertical,
                    decoration: const InputDecoration(labelText: 'Vertical alignment'),
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: TimelineVertical.top, child: Text('Top')),
                      DropdownMenuItem(value: TimelineVertical.center, child: Text('Center')),
                      DropdownMenuItem(value: TimelineVertical.bottom, child: Text('Bottom')),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _vertical = value);
                    },
                  )),
                ]),
              ]);
              if (constraints.maxWidth < 540) {
                return Column(children: [event, const SizedBox(height: 20), appearance]);
              }
              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: event),
                const SizedBox(width: 24),
                Expanded(child: appearance),
              ]);
            }),
          ),
        ),
      ),
      actions: [
        if (widget.event != null)
          TextButton(
            onPressed: () => Navigator.of(context).pop<_EventEdit>((
              event: null, reminderAt: null, changeReminder: false, remove: true,
            )),
            child: const Text('Remove event'),
          ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
