import 'dart:async';

import 'package:flutter/material.dart';

import '../export/print_preview.dart';
import '../core/local_paths.dart';
import '../core/platform_open.dart';
import '../state/app_state.dart';
import 'onote_dialog.dart';

Future<void> openLocalPath(BuildContext context, AppState app, String target) async {
  final directory = await PlatformOpen.localPathIsDirectory(target);
  if (!context.mounted) return;
  void message(String text) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
  }

  if (directory == null) {
    message('Could not find $target');
    return;
  }
  if (!directory && PlatformOpen.isExecutableName(target)) {
    final confirmed = await showOnoteDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Run this file?'),
        content: Text(target),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Run it')),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
  }
  final commander = directory && app.localFolderManager == LocalFolderManager.totalCommander
      ? app.totalCommanderPath
      : null;
  if (commander == '') {
    message('Choose the Total Commander executable in Settings.');
    return;
  }
  final opened = await PlatformOpen.localPath(target, directory: directory, totalCommander: commander);
  if (!opened && context.mounted) message('Could not open $target');
}

class LocalPathScope extends InheritedWidget {
  const LocalPathScope({super.key, required this.app, required super.child});

  final AppState app;

  static AppState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LocalPathScope>()?.app;

  @override
  bool updateShouldNotify(LocalPathScope oldWidget) => !identical(app, oldWidget.app);
}

class LocalPathLink extends StatelessWidget {
  const LocalPathLink({super.key, required this.target, required this.label,
    this.style, this.app});

  final String target, label;
  final TextStyle? style;
  final AppState? app;

  @override
  Widget build(BuildContext context) {
    final state = app ?? LocalPathScope.maybeOf(context);
    if (state == null) return Text(label, style: style);
    return Tooltip(
      message: target,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        onTap: () => openLocalPath(context, state, target),
        child: Text(label, style: (style ?? DefaultTextStyle.of(context).style).copyWith(
          color: Theme.of(context).colorScheme.primary,
          decoration: TextDecoration.underline,
        )),
      ),
    );
  }
}

class LocalPathText extends StatelessWidget {
  const LocalPathText(this.text, {super.key, this.style, this.app});

  final String text;
  final TextStyle? style;
  final AppState? app;

  @override
  Widget build(BuildContext context) {
    final paths = localPathsIn(text).toList();
    if (paths.isEmpty) return Text(text, style: style);
    final spans = <InlineSpan>[];
    var last = 0;
    for (final path in paths) {
      spans.add(TextSpan(text: text.substring(last, path.start)));
      spans.add(WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: LocalPathLink(target: path.target,
          label: text.substring(path.start, path.end), style: style, app: app),
      ));
      last = path.end;
    }
    spans.add(TextSpan(text: text.substring(last)));
    return Text.rich(TextSpan(children: spans), style: style);
  }
}

List<ContextMenuButtonItem> localPathMenuItems(
    BuildContext context, AppState app, EditableTextState editable) {
  final value = editable.textEditingValue;
  final hit = editable.renderEditable.getPositionForPoint(editable.contextMenuAnchors.primaryAnchor);
  final paths = localPathsIn(value.text).toList();
  LocalPathMatch? at(int offset) =>
      paths.where((path) => offset >= path.start && offset <= path.end).firstOrNull;
  final path = at(hit.offset) ?? at(value.selection.baseOffset);
  if (path == null) return const [];
  return [
    ContextMenuButtonItem(
      label: 'Open local path',
      onPressed: () {
        editable.hideToolbar();
        unawaited(openLocalPath(context, app, path.target));
      },
    ),
  ];
}

Widget localPathTextMenu(BuildContext context, AppState app, EditableTextState editable) =>
    AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editable.contextMenuAnchors,
      buttonItems: [
        ...localPathMenuItems(context, app, editable),
        ...printTextSelectionItems(context, app, editable),
        ...editable.contextMenuButtonItems,
      ],
    );
