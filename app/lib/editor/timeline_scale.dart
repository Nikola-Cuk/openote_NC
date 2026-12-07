import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../model/models.dart';
import '../model/timeline.dart';
import '../ui/color_picker.dart';

enum TimelineScaleUnit {
  day, month, year;

  int periodIndex(DateTime date) => switch (this) {
    day => DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
        Duration.millisecondsPerDay,
    month => date.year * 12 + date.month - 1,
    year => date.year,
  };

  DateTime date(int index) => switch (this) {
    day => DateTime.fromMillisecondsSinceEpoch(
        index * Duration.millisecondsPerDay, isUtc: true),
    month => DateTime.utc(index ~/ 12, index % 12 + 1),
    year => DateTime.utc(index),
  };
}

/// Empty periods share the measured label width. Only occupied periods
/// need extra space for cards and reminders.
class TimelineScaleLayout {
  TimelineScaleLayout(this.unit, this.step, List<DateTime> days, List<double> widths)
      : first = unit.periodIndex(days.first), last = unit.periodIndex(days.last) {
    var i = 0;
    var extra = 0.0;
    while (i < days.length) {
      final period = unit.periodIndex(days[i]);
      final start = 8 + (period - first) * step + extra;
      var used = 6.0;
      do {
        centers.add(start + used + widths[i] / 2);
        used += widths[i] + 8;
        i++;
      } while (i < days.length && unit.periodIndex(days[i]) == period);
      extra += math.max(0, used - step);
      _occupied.add((index: period, extra: extra));
    }
  }

  final TimelineScaleUnit unit;
  final int first, last;
  final double step;
  final centers = <double>[];
  final _occupied = <({int index, double extra})>[];

  double start(int index) {
    var low = 0, high = _occupied.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_occupied[mid].index < index) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return 8 + (index - first) * step + (low == 0 ? 0 : _occupied[low - 1].extra);
  }

  double get width => start(last + 1) + 8;

  int periodAt(double x) {
    var low = first, high = last;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      if (start(mid) <= x) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }
}

class TimelineTickPainter extends CustomPainter {
  const TimelineTickPainter(this.style, this.color);
  final TimelineScaleStyle style;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final thickness = style.thickness;
    final paint = Paint()
      ..color = color
      ..strokeWidth = thickness
      ..strokeCap = StrokeCap.round;
    final center = size.width / 2;
    switch (style.stroke) {
      case DiagramStroke.solid:
        canvas.drawLine(Offset(center, 0), Offset(center, size.height), paint);
      case DiagramStroke.doubleLine:
        for (final x in [center - thickness, center + thickness]) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
        }
      case DiagramStroke.dashed:
      case DiagramStroke.dotted:
        final dot = style.stroke == DiagramStroke.dotted;
        for (var y = 0.0; y < size.height; y += dot ? 5 + thickness : 12 + thickness) {
          canvas.drawLine(Offset(center, y),
              Offset(center, math.min(y + (dot ? .2 : 7), size.height)), paint);
        }
    }
  }

  @override
  bool shouldRepaint(TimelineTickPainter oldDelegate) =>
      oldDelegate.style != style || oldDelegate.color != color;
}

String timelineStrokeLabel(DiagramStroke stroke) => switch (stroke) {
  DiagramStroke.solid => 'Solid',
  DiagramStroke.dashed => 'Dashed',
  DiagramStroke.dotted => 'Dotted',
  DiagramStroke.doubleLine => 'Double',
};

Future<TimelineScaleStyle?> editTimelineScale(
    BuildContext context, TimelineScaleStyle original,
    Future<String?> Function(BuildContext context, String? color) chooseColor) =>
  showDialog<TimelineScaleStyle>(
    context: context,
    builder: (context) {
      var fullHeight = original.fullHeight, length = original.length;
      var extendToBottom = original.extendToBottom;
      var lengthDown = original.lengthDown;
      var thickness = original.thickness, stroke = original.stroke;
      var color = original.color;
      return StatefulBuilder(builder: (context, update) => AlertDialog(
        title: const Text('Timescale settings'),
        scrollable: true,
        content: SizedBox(width: 380, child: Column(mainAxisSize: MainAxisSize.min, children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Extend lines to the top'),
            value: fullHeight,
            onChanged: (value) => update(() => fullHeight = value),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Extend lines to the bottom'),
            value: extendToBottom,
            onChanged: (value) => update(() => extendToBottom = value),
          ),
          ListTile(contentPadding: EdgeInsets.zero, title: const Text('Tick length up'),
              trailing: Text('${length.round()} px')),
          Slider(value: length, min: 0, max: 120,
            onChanged: fullHeight ? null : (value) => update(() => length = value.roundToDouble())),
          ListTile(contentPadding: EdgeInsets.zero,
            title: const Text('Tick length down'),
            trailing: Text('${lengthDown.round()} px')),
          Slider(value: lengthDown, min: 0, max: 120,
            onChanged: extendToBottom ? null
                : (value) => update(() => lengthDown = value.roundToDouble())),
          ListTile(contentPadding: EdgeInsets.zero, title: const Text('Line thickness'),
              trailing: Text('${thickness.toStringAsFixed(1)} px')),
          Slider(value: thickness, min: .5, max: 6, divisions: 11,
            onChanged: (value) => update(() => thickness = value)),
          DropdownButtonFormField<DiagramStroke>(
            initialValue: stroke,
            decoration: const InputDecoration(labelText: 'Line style'),
            items: [
              for (final style in DiagramStroke.values)
                DropdownMenuItem(value: style, child: Text(timelineStrokeLabel(style))),
            ],
            onChanged: (value) { if (value != null) update(() => stroke = value); },
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Line colour'),
            trailing: CircleAvatar(radius: 9, backgroundColor:
              onoteColorFromHex(color) ?? Theme.of(context).colorScheme.outlineVariant),
            onTap: () async {
              final picked = await chooseColor(context, color);
              if (context.mounted && picked != null) {
                update(() => color = picked == 'auto' ? null : picked);
              }
            },
          ),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, TimelineScaleStyle(
            enabled: original.enabled, fullHeight: fullHeight, length: length,
            extendToBottom: extendToBottom,
            lengthDown: lengthDown, thickness: thickness, stroke: stroke, color: color,
          )), child: const Text('Save')),
        ],
      ));
    },
  );
