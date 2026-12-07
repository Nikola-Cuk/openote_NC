import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../canvas/diagram_links.dart';
import '../canvas/portal_view.dart';
import '../editor/text_block_view.dart';
import '../editor/timeline_block_view.dart';
import '../l10n/l10n.dart';
import '../model/models.dart';
import '../model/page_stats.dart';
import '../state/app_state.dart';
import '../theme/onote_theme.dart';
import 'md_common.dart';
import 'pdf_vector_export.dart';
import 'widget_raster.dart';

List<ContextMenuButtonItem> printTextSelectionItems(
  BuildContext context,
  AppState app,
  EditableTextState editor, {
  Block? source,
}) {
  final value = editor.textEditingValue;
  if (!value.selection.isValid || value.selection.isCollapsed) return const [];
  final text = value.selection.textInside(value.text);
  if (text.trim().isEmpty) return const [];
  return [
    ContextMenuButtonItem(
      label: 'Print selection…',
      onPressed: () {
        if (!context.mounted) return;
        editor.hideToolbar();
        unawaited(
          showCanvasPrintPreview(
            context,
            app,
            textBlock: source,
            selectedText: text,
          ),
        );
      },
    ),
  ];
}

Future<void> showCanvasPrintPreview(
  BuildContext context,
  AppState app, {
  Set<String>? selectedIds,
  Block? textBlock,
  String? selectedText,
}) async {
  final pageId = app.pageId;
  final page = pageId == null ? null : app.node(pageId);
  if (pageId == null || page == null || app.isLocked(pageId)) return;
  final includeTitle = selectedIds == null && selectedText == null;
  final title = page.title.isEmpty ? 'Openote page' : page.title;
  final selection = selectedIds == null ? null : {...selectedIds};
  if (selection != null) {
    for (final block in app.blocks) {
      if (selection.contains(block.frameId)) selection.add(block.id);
    }
  }
  final blocks = selectedText == null
      ? [
          for (final block in app.blocks)
            if (selection == null || selection.contains(block.id))
              Block.fromJson(
                block.toJson()..['h'] = app.blockRect(block).height,
              ),
        ]
      : [
          Block(
            type: BlockType.text,
            x: 0,
            y: 0,
            w: textBlock?.w ?? 420,
            content: {
              ...?textBlock?.content,
              'text': selectedText,
              'autoWidth': false,
            },
          ),
        ];
  if (!includeTitle && blocks.isEmpty) return;
  if (selectedText != null) {
    final block = blocks.single;
    final insets = TextBlockView.insetFor(block);
    final painter = TextPainter(
      text: TextSpan(
        text: visibleMarkdownText(selectedText),
        style: TextBlockView.baseStyle(block, dark: false),
      ),
      textDirection: Directionality.of(context),
    )..layout(maxWidth: (block.w - insets.horizontal).clamp(1.0, block.w));
    block.h = painter.height + insets.vertical + 8;
    painter.dispose();
  }
  final theme = onoteTheme(Brightness.light);
  final locale = Localizations.localeOf(context);
  final media = MediaQuery.of(context);
  Widget environment(Widget child) => MediaQuery(
    data: media.copyWith(disableAnimations: true),
    child: Localizations(
      locale: locale,
      delegates: kOnoteLocalizations,
      child: Theme(
        data: theme,
        child: Material(type: MaterialType.transparency, child: child),
      ),
    ),
  );
  final artwork = _renderCanvasObjects(app, blocks, environment);
  final frames = {for (final b in blocks) b.id: app.blockRect(b)};
  final connections = app.pageProps.diagramConnections
      .where(
        (edge) => frames.containsKey(edge.from) && frames.containsKey(edge.to),
      )
      .map((edge) {
        final path = diagramPath(
          frames[edge.from]!,
          frames[edge.to]!,
          edge.route,
          fromSide: edge.fromSide,
          toSide: edge.toSide,
        );
        return (edge: edge, bounds: path.getBounds().inflate(64));
      })
      .toList();
  await showDialog<void>(
    context: context,
    builder: (_) => _CanvasPrintDialog(
      title: title,
      selection: !includeTitle,
      buildPdf: (fitOnePage) async => buildCanvasPrintPdf(
        app,
        pageId: pageId,
        title: title,
        blocks: blocks,
        includeTitle: includeTitle,
        fitOnePage: fitOnePage,
        pictures: await artwork,
        renderConnections: (tile) async {
          final edges = [
            for (final entry in connections)
              if (entry.bounds.overlaps(tile)) entry.edge,
          ];
          if (edges.isEmpty) return null;
          return rasteriseOffscreen(
            environment(
              SizedBox(
                width: tile.width,
                height: tile.height,
                child: ClipRect(
                  child: DiagramConnectionLayer(
                    app: app,
                    frames: {
                      for (final entry in frames.entries)
                        entry.key: entry.value.shift(-tile.topLeft),
                    },
                    visible: Offset.zero & tile.size,
                    edges: edges,
                  ),
                ),
              ),
            ),
            maxWidth: tile.width,
            pixelRatio: (4096 / tile.size.longestSide).clamp(.001, 2.0),
          );
        },
      ),
    ),
  );
}

Future<Map<String, Uint8List>> _renderCanvasObjects(
  AppState app,
  List<Block> blocks,
  Widget Function(Widget) environment,
) async {
  final pictures = <String, Uint8List>{};
  for (final block in blocks) {
    final needsPicture = switch (block.type) {
      BlockType.timeline ||
      BlockType.board ||
      BlockType.file ||
      BlockType.flashcard ||
      BlockType.embed => true,
      BlockType.text => (block.content['text'] as String? ?? '').contains('!{'),
      _ => false,
    };
    if (!needsPicture) continue;
    final renderBlock = Block.fromJson(
      block.toJson()..['id'] = 'print:${block.id}',
    );
    final bounds = app.blockRect(block);
    final child = block.type == BlockType.timeline
        ? TimelineBlockView(block: renderBlock, app: app)
        : PortalContent(
            app: app,
            source: PortalSource.forPrint([renderBlock]),
            rect: bounds,
            chain: [if (app.pageId case final id?) id],
          );
    final png = await rasteriseOffscreen(
      environment(
        SizedBox(width: bounds.width, height: bounds.height, child: child),
      ),
      maxWidth: bounds.width,
      pixelRatio: (4096 / bounds.size.longestSide).clamp(.001, 2.0),
    );
    if (png != null) pictures[block.id] = png;
  }
  return pictures;
}

class _CanvasPrintDialog extends StatefulWidget {
  const _CanvasPrintDialog({
    required this.title,
    required this.selection,
    required this.buildPdf,
  });

  final String title;
  final bool selection;
  final Future<Uint8List> Function(bool fitOnePage) buildPdf;

  @override
  State<_CanvasPrintDialog> createState() => _CanvasPrintDialogState();
}

class _CanvasPrintDialogState extends State<_CanvasPrintDialog> {
  bool _fit = true;
  bool _busy = false;
  String? _error;
  late Future<Uint8List> _pdf = widget.buildPdf(_fit);

  void _setLayout(bool fit) {
    if (fit == _fit) return;
    setState(() {
      _fit = fit;
      _error = null;
      _pdf = widget.buildPdf(fit);
    });
  }

  Future<void> _run(Future<void> Function(Uint8List) action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(await _pdf);
    } catch (error) {
      if (mounted)
        setState(() => _error = 'Could not complete printing. $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(Uint8List bytes) async {
    final location = await getSaveLocation(
      suggestedName: '${safeFilename(widget.title, fallback: 'page')}.pdf',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'PDF', extensions: ['pdf']),
      ],
    );
    if (location != null) await File(location.path).writeAsBytes(bytes);
  }

  Future<void> _print(Uint8List bytes) async {
    await Printing.layoutPdf(name: widget.title, onLayout: (_) async => bytes);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return AlertDialog(
      title: Text(widget.selection ? 'Print selection' : 'Print canvas'),
      content: SizedBox(
        width: size.width * .72,
        height: size.height * .64,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<bool>(
              initialValue: _fit,
              decoration: const InputDecoration(labelText: 'Page layout'),
              items: const [
                DropdownMenuItem(value: true, child: Text('Fit on one page')),
                DropdownMenuItem(
                  value: false,
                  child: Text('Tile across pages (actual size)'),
                ),
              ],
              onChanged: _busy
                  ? null
                  : (value) {
                      if (value != null) _setLayout(value);
                    },
            ),
            const SizedBox(height: 12),
            Expanded(
              child: FutureBuilder<Uint8List>(
                future: _pdf,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(
                      child: Text(
                        'Could not build the preview. ${snapshot.error}',
                      ),
                    );
                  }
                  final bytes = snapshot.requireData;
                  return PdfPreview(
                    key: ValueKey(_fit),
                    build: (_) async => bytes,
                    useActions: false,
                    canChangeOrientation: false,
                    canChangePageFormat: false,
                    canDebug: false,
                  );
                },
              ),
            ),
            if (_error case final error?) Text(error),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        TextButton(
          onPressed: _busy ? null : () => _run(_save),
          child: const Text('Save PDF'),
        ),
        FilledButton.icon(
          onPressed: _busy ? null : () => _run(_print),
          icon: const Icon(Icons.print_outlined),
          label: const Text('Print'),
        ),
      ],
    );
  }
}
