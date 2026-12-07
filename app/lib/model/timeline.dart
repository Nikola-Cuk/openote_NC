import '../core/ids.dart';
import 'models.dart';

const timelineEventsKey = 'events';
const timelineDefaultSize = (width: 720.0, height: 350.0);

const timelineCategoriesKey = 'categories';
const timelineScaleKey = 'timescale';
const timelineConnectionsKey = 'eventConnections';

class TimelineScaleStyle {
  const TimelineScaleStyle({this.enabled = false, this.fullHeight = false,
    this.extendToBottom = false,
    this.length = 25, this.lengthDown = 7, this.thickness = 1, this.stroke = DiagramStroke.solid,
    this.color});

  final bool enabled, fullHeight, extendToBottom;
  final double length, lengthDown, thickness;
  final DiagramStroke stroke;
  final String? color;

  factory TimelineScaleStyle.fromJson(Object? value) {
    if (value is! Map) return const TimelineScaleStyle();
    double number(String key, double fallback, double min, double max) {
      final raw = value[key];
      return raw is num && raw.isFinite ? raw.toDouble().clamp(min, max) : fallback;
    }
    return TimelineScaleStyle(
      enabled: value['enabled'] == true,
      fullHeight: value['fullHeight'] == true,
      extendToBottom: value['extendToBottom'] == true,
      length: number('length', 25, 0, 120),
      lengthDown: number('lengthDown', 7, 0, 120),
      thickness: number('thickness', 1, .5, 6),
      stroke: DiagramStroke.values.asNameMap()[value['stroke']] ?? DiagramStroke.solid,
      color: value['color'] is String ? value['color'] as String : null,
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled, 'fullHeight': fullHeight, 'length': length,
    'extendToBottom': extendToBottom,
    'lengthDown': lengthDown,
    'thickness': thickness, 'stroke': stroke.name, if (color != null) 'color': color,
  };
}

List<DiagramConnection> timelineConnections(Block block) {
  final raw = block.content[timelineConnectionsKey];
  if (raw is! List) return [];
  final ids = TimelineEvent.of(block).map((event) => event.id).toSet();
  return raw.map(DiagramConnection.fromJson).whereType<DiagramConnection>()
      .where((edge) => ids.contains(edge.from) && ids.contains(edge.to)).toList();
}

String timelineDateLabel(DateTime day) =>
    '${day.day.toString().padLeft(2, '0')}.'
    '${day.month.toString().padLeft(2, '0')}.'
    '${day.year.toString().padLeft(4, '0')}';
const defaultTimelineCategories = [
  'New feature',
  'Milestone',
  'BugFix',
  'Certificate expiration',
];

List<String> timelineCategories(Block block) {
  final stored = block.content[timelineCategoriesKey];
  return {
    ...defaultTimelineCategories,
    if (stored is List) ...stored.whereType<String>(),
    for (final event in TimelineEvent.of(block))
      if (event.details.category.isNotEmpty) event.details.category,
  }.toList();
}

enum TimelineShape {
  rectangle('Rectangle'),
  circle('Circle'),
  parallelogram('Parallelogram'),
  activity('Activity'),
  decision('Decision'),
  note('Note');

  const TimelineShape(this.label);
  final String label;
}

enum TimelineHorizontal { left, center, right }

enum TimelineVertical { top, center, bottom }

class TimelineEventDetails {
  const TimelineEventDetails({
    this.category = '',
    this.shape = TimelineShape.rectangle,
    this.accent,
    this.background,
    this.textColor,
    this.bold = true,
    this.note = '',
    this.location = '',
    this.url = '',
    this.showTitle = true,
    this.showNote = false,
    this.showLocation = false,
    this.showUrl = false,
    this.showResizeHandle = false,
    this.width,
    this.height,
    this.offsetX = 0,
    this.offsetY = 0,
    this.horizontal = TimelineHorizontal.center,
    this.vertical = TimelineVertical.center,
  });

  final String category;
  final TimelineShape shape;
  final String? accent, background, textColor;
  final bool bold;
  final String note, location, url;
  final bool showTitle, showNote, showLocation, showUrl;
  final bool showResizeHandle;
  final double? width, height;
  final double offsetX, offsetY;
  final TimelineHorizontal horizontal;
  final TimelineVertical vertical;

  TimelineEventDetails withSize(double width, double height) =>
      TimelineEventDetails.fromJson({...toJson(), 'width': width, 'height': height});

  TimelineEventDetails withOffset(double x, double y) =>
      TimelineEventDetails.fromJson({...toJson(), 'offsetX': x, 'offsetY': y});

  Map<String, dynamic> toJson() => {
    if (category.isNotEmpty) 'category': category,
    if (shape != TimelineShape.rectangle) 'shape': shape.name,
    if (accent != null) 'accent': accent,
    if (background != null) 'background': background,
    if (textColor != null) 'textColor': textColor,
    if (!bold) 'bold': false,
    if (note.isNotEmpty) 'note': note,
    if (location.isNotEmpty) 'location': location,
    if (url.isNotEmpty) 'url': url,
    if (!showTitle) 'showTitle': false,
    if (showNote) 'showNote': true,
    if (showLocation) 'showLocation': true,
    if (showUrl) 'showUrl': true,
    if (showResizeHandle) 'showResizeHandle': true,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
    if (offsetX != 0) 'offsetX': offsetX,
    if (offsetY != 0) 'offsetY': offsetY,
    if (horizontal != TimelineHorizontal.center) 'horizontal': horizontal.name,
    if (vertical != TimelineVertical.center) 'vertical': vertical.name,
  };

  factory TimelineEventDetails.fromJson(Object? raw) {
    if (raw is! Map) return const TimelineEventDetails();
    String string(String key) => raw[key] is String ? raw[key] as String : '';
    String? color(String key) => raw[key] is String ? raw[key] as String : null;
    double? dimension(String key, double min, double max) {
      final value = raw[key];
      return value is num && value.isFinite ? value.toDouble().clamp(min, max) : null;
    }
    return TimelineEventDetails(
      category: string('category'),
      shape: TimelineShape.values.asNameMap()[raw['shape']] ?? TimelineShape.rectangle,
      accent: color('accent'),
      background: color('background'),
      textColor: color('textColor'),
      bold: raw['bold'] != false,
      note: string('note'),
      location: string('location'),
      url: string('url'),
      showTitle: raw['showTitle'] != false,
      showNote: raw['showNote'] == true,
      showLocation: raw['showLocation'] == true,
      showUrl: raw['showUrl'] == true,
      showResizeHandle: raw['showResizeHandle'] == true,
      width: dimension('width', 72, 480),
      height: dimension('height', 56, 280),
      offsetX: dimension('offsetX', -2000, 2000) ?? 0,
      offsetY: dimension('offsetY', -2000, 2000) ?? 0,
      horizontal: TimelineHorizontal.values.asNameMap()[raw['horizontal']] ??
          TimelineHorizontal.center,
      vertical: TimelineVertical.values.asNameMap()[raw['vertical']] ??
          TimelineVertical.center,
    );
  }
}

class TimelineEvent {
  TimelineEvent({
    String? id,
    required this.title,
    required this.day,
    this.canvasPageId,
    this.details = const TimelineEventDetails(),
  }) : id = id ?? newId();

  final String id;
  final String title;
  final DateTime day;
  final String? canvasPageId;
  final TimelineEventDetails details;

  TimelineEvent withCanvas(String? pageId) => TimelineEvent(
      id: id, title: title.trim(), day: day, canvasPageId: pageId, details: details);

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'day': day.toIso8601String(),
    if (canvasPageId != null) 'canvasPageId': canvasPageId,
    if (details.toJson().isNotEmpty) 'details': details.toJson(),
  };

  static TimelineEvent? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], title = raw['title'], date = raw['day'];
    final day = date is String ? DateTime.tryParse(date) : null;
    if (id is! String || id.isEmpty || title is! String || day == null) return null;
    return TimelineEvent(
      id: id, title: title, day: day,
      canvasPageId: raw['canvasPageId'] is String ? raw['canvasPageId'] as String : null,
      details: TimelineEventDetails.fromJson(raw['details']),
    );
  }

  static List<TimelineEvent> of(Block block) {
    final raw = block.content[timelineEventsKey];
    if (raw is! List) return [];
    return raw.map(fromJson).whereType<TimelineEvent>().toList()
      ..sort((a, b) {
        final byDay = a.day.compareTo(b.day);
        return byDay == 0 ? a.id.compareTo(b.id) : byDay;
      });
  }
}

String timelineSummary(Block block) => [
  'Timeline',
  for (final event in TimelineEvent.of(block))
    '${event.day.toIso8601String().split("T").first} — ${event.title}',
].join('\n');
