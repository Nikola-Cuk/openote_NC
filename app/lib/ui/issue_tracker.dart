import 'package:flutter/material.dart';

import '../core/platform_open.dart';
import '../model/issues.dart';
import '../state/app_state.dart';
import 'color_picker.dart';
import 'issue_forms.dart';

Future<void> showIssueTracker(BuildContext context, AppState app) async {
  final notebook = app.notebookId;
  final timeline = await app.ensureIssueTimeline();
  if (!context.mounted || app.notebookId != notebook) return;
  await showDialog<void>(context: context,
      builder: (_) => _IssueTracker(app: app, timeline: timeline));
}

class _IssueTracker extends StatefulWidget {
  const _IssueTracker({required this.app, required this.timeline});
  final AppState app;
  final String? timeline;
  @override
  State<_IssueTracker> createState() => _IssueTrackerState();
}

class _IssueTrackerState extends State<_IssueTracker> {
  AppState get app => widget.app;
  late final _notebook = app.notebookId;
  late var _data = app.issueTrackerData();
  final _query = TextEditingController();
  late String? _selected = _data.entries
      .where((entry) => entry.id == app.pageId).firstOrNull?.entry.issueId ?? app.pageId;
  Map<String, String> _filters = {};
  bool _busy = false;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _refresh() => setState(() => _data = app.issueTrackerData());

  Future<void> _openCanvas(String id) async {
    if (app.notebookId != _notebook || app.node(id) == null || app.isLocked(id)) return;
    Navigator.of(context).pop();
    await app.selectPage(id);
  }

  Future<void> _save(Future<void> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Prijava nije sačuvana. $error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit([TrackerIssue? issue]) async {
    final draft = await editIssue(context, issue: issue, author: app.authorFullName,
      environments: _data.issues.map((item) => item.details.environment).toList());
    if (!mounted || draft == null || app.notebookId != _notebook) return;
    await _save(() async {
      if (issue == null) {
        final id = await app.createIssue(draft.title, draft.details, draft.description);
        if (mounted && id != null) await _openCanvas(id);
      } else {
        await app.updateIssue(issue.id, draft.title, draft.details);
      }
    });
  }

  Future<void> _addEntry(TrackerIssue issue) async {
    final draft = await editIssueEntry(context, issue.id, app.authorFullName);
    if (!mounted || draft == null || app.notebookId != _notebook) return;
    await _save(() async {
      final id = await app.addIssueEntry(issue.id, draft.title, draft.entry, draft.description);
      if (mounted && id != null) await _openCanvas(id);
    });
  }

  Iterable<TrackerIssue> _matches() {
    final query = _query.text.trim().toLowerCase();
    final bodyHits = app.notebookId == _notebook ? app.issueContentMatches(query) : <String>{};
    final matchingEntries = {
      for (final row in _data.entries)
        if (query.isNotEmpty &&
            (bodyHits.contains(row.id) || row.title.toLowerCase().contains(query))) row.entry.issueId,
    };
    return _data.issues.where((item) {
      final issue = item.details;
      final from = DateTime.tryParse(_filters['from'] ?? '');
      final to = DateTime.tryParse(_filters['to'] ?? '');
      bool match(String key, String value) => !_filters.containsKey(key) || _filters[key] == value;
      final status = _filters['status'] == 'open'
          ? issue.status != IssueStatus.done : match('status', issue.status.name);
      return status && match('environment', issue.environment) && match('priority', issue.priority.name)
          && match('reporter', issue.reporter)
          && match('system', issue.system) && match('wait', issue.wait.name) && match('source', issue.source)
          && (from == null || !issue.reportedAt.isBefore(from))
          && (to == null || issue.reportedAt.isBefore(DateTime(to.year, to.month, to.day + 1)))
          && (query.isEmpty || bodyHits.contains(item.id) || matchingEntries.contains(item.id) ||
              [item.title, issue.dgpNumber, issue.system, issue.reporter,
                issue.resolution, issue.impact, issue.environment, issue.emailLink]
                  .any((word) => word.toLowerCase().contains(query)));
    });
  }

  Map<String, Map<String, String>> get _views => {
    'Otvoreno u produkciji': {'status': 'open', 'environment': 'Produkcija'},
    'Čeka testiranje': {'status': IssueStatus.testing.name},
    for (final entry in app.issueTrackerViews.entries)
      if (entry.value is Map)
        entry.key: {for (final value in (entry.value as Map).entries)
          if (value.key is String && value.key != 'assignee' && value.value is String)
            value.key as String: value.value as String},
  };

  Future<void> _saveView() async {
    String name = '';
    final result = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: const Text('Sačuvaj prikaz'),
      content: TextField(autofocus: true, decoration: const InputDecoration(labelText: 'Naziv'),
        onChanged: (value) => name = value.trim(),
        onSubmitted: (value) => Navigator.pop(context, value.trim())),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Otkaži')),
        FilledButton(onPressed: () => Navigator.pop(context, name), child: const Text('Sačuvaj')),
      ],
    ));
    if (!mounted || result == null || result.isEmpty || app.notebookId != _notebook) return;
    setState(() => app.saveIssueTrackerView(result, {
      ..._filters, if (_query.text.trim().isNotEmpty) 'query': _query.text.trim(),
    }));
  }

  Future<void> _chooseFilters() async {
    final filters = Map<String, String>.from(_filters);
    Map<String, String> values(String key, String Function(IssueDetails) read) => {
      if (filters[key] case final value?) value: value,
      for (final issue in _data.issues)
        if (read(issue.details).isNotEmpty) read(issue.details): read(issue.details),
    };
    final result = await showDialog<Map<String, String>>(context: context, builder: (context) =>
      StatefulBuilder(builder: (context, update) {
        Widget filter(String key, String label, Map<String, String> options) =>
            Padding(padding: const EdgeInsets.only(bottom: 7), child: DropdownButtonFormField<String>(
              initialValue: options.containsKey(filters[key]) ? filters[key] : '',
              isExpanded: true,
              decoration: InputDecoration(labelText: label),
              items: [
                const DropdownMenuItem(value: '', child: Text('Sve vrednosti')),
                for (final option in options.entries)
                  DropdownMenuItem(value: option.key, child: Text(option.value)),
              ],
              onChanged: (value) => update(() {
                if (value == null || value.isEmpty) {
                  filters.remove(key);
                } else {
                  filters[key] = value;
                }
              }),
            ));
        return AlertDialog(title: const Text('Filteri'), scrollable: true,
          content: SizedBox(width: 440, child: Column(mainAxisSize: MainAxisSize.min, children: [
            filter('status', 'Status', {'open': 'Otvoreno', for (final x in IssueStatus.values) x.name: x.label}),
            filter('environment', 'Environment', {
              for (final value in issueEnvironments) value: value,
              ...values('environment', (d) => d.environment),
            }),
            filter('priority', 'Prioritet', {for (final x in IssuePriority.values) x.name: x.label}),
            filter('reporter', 'Prijavio', values('reporter', (d) => d.reporter)),
            filter('system', 'Sistem', values('system', (d) => d.system)),
            filter('source', 'Izvor', values('source', (d) => d.source)),
            filter('wait', 'Zastoj', {for (final x in IssueWait.values) x.name: x.label}),
            ListTile(leading: const Icon(Icons.date_range), title: const Text('Period prijave'),
              subtitle: filters['from'] == null ? null : Text('${filters['from']} – ${filters['to']}'),
              trailing: filters['from'] == null ? null : IconButton(
                tooltip: 'Očisti period', icon: const Icon(Icons.close),
                onPressed: () => update(() => filters..remove('from')..remove('to')),
              ),
              onTap: () async {
                final range = await showDateRangePicker(context: context,
                  firstDate: DateTime(1900), lastDate: DateTime(2500));
                if (range != null && context.mounted) update(() {
                  filters['from'] = range.start.toIso8601String().split('T').first;
                  filters['to'] = range.end.toIso8601String().split('T').first;
                });
              }),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, <String, String>{}),
              child: const Text('Očisti filtere')),
            FilledButton(onPressed: () => Navigator.pop(context, filters), child: const Text('Primeni')),
          ]);
      }),
    );
    if (mounted && result != null) setState(() => _filters = result);
  }

  @override
  Widget build(BuildContext context) {
    final matching = _matches().toList();
    final selected = matching.where((issue) => issue.id == _selected).firstOrNull;
    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(width: 1280, height: 860, child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.bug_report_outlined),
            const SizedBox(width: 8),
            Expanded(child: Text(issueSectionTitle, style: Theme.of(context).textTheme.titleLarge)),
            IconButton(onPressed: _busy ? null : _refresh, tooltip: 'Osveži prijave',
              icon: const Icon(Icons.refresh)),
            IconButton(onPressed: () => Navigator.pop(context), tooltip: 'Zatvori', icon: const Icon(Icons.close)),
          ]),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(width: 260, child: TextField(controller: _query,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(), labelText: 'Pretraži prijave'))),
            OutlinedButton.icon(onPressed: _chooseFilters, icon: const Icon(Icons.filter_list),
              label: Text(_filters.isEmpty ? 'Filteri' : 'Filteri (${_filters.length})')),
            PopupMenuButton<String>(tooltip: 'Sačuvani prikazi',
              icon: const Icon(Icons.view_list_outlined),
              itemBuilder: (_) => [
                for (final view in _views.keys) PopupMenuItem(value: view, child: Text(view)),
              ],
              onSelected: (name) => setState(() {
                final view = Map<String, String>.from(_views[name]!);
                _query.text = view.remove('query') ?? '';
                _filters = view;
              })),
            IconButton(onPressed: _saveView, tooltip: 'Sačuvaj prikaz', icon: const Icon(Icons.bookmark_border)),
            if (widget.timeline case final timeline?)
              OutlinedButton.icon(onPressed: () => _openCanvas(timeline),
                icon: const Icon(Icons.timeline), label: const Text('Timeline')),
            FilledButton.icon(onPressed: !_busy && app.canWriteIssues() ? () => _edit() : null,
              icon: const Icon(Icons.add), label: const Text('Nova prijava')),
          ]),
          const SizedBox(height: 8),
          const Divider(),
          Expanded(child: LayoutBuilder(builder: (context, constraints) {
            final list = matching.isEmpty
                ? const Center(child: Text('Nema prijava za izabrane filtere.'))
                : ListView.builder(itemCount: matching.length, itemBuilder: (context, index) {
                    final item = matching[index];
                    final info = item.details;
                    final colors = Theme.of(context).colorScheme;
                    final active = selected?.id == item.id;
                    final accent = onoteColorFromHex(info.status.color) ?? colors.primary;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Material(
                        color: active ? colors.secondaryContainer : colors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(8),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          selected: active, isThreeLine: true,
                          leading: Icon(Icons.circle, size: 12, color: accent),
                          title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _statusLabel(info.status),
                              Text('${info.environment} · ${issueDateTime(info.reportedAt)}'),
                            ]),
                          onTap: () => setState(() => _selected = item.id),
                        ),
                      ),
                    );
                  });
            if (constraints.maxWidth < 660) {
              return selected == null ? list : Column(children: [
                Align(alignment: Alignment.centerLeft, child: TextButton.icon(
                  onPressed: () => setState(() => _selected = null),
                  icon: const Icon(Icons.arrow_back), label: const Text('Sve prijave'))),
                Expanded(child: _details(selected)),
              ]);
            }
            return Row(children: [
              SizedBox(width: constraints.maxWidth * .34, child: list),
              const VerticalDivider(width: 20),
              Expanded(child: selected == null
                  ? const Center(child: Text('Izaberi prijavu za pregled.'))
                  : _details(selected)),
            ]);
          })),
        ]),
      )),
    );
  }

  Widget _statusLabel(IssueStatus status) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = onoteColorFromHex(status.color) ?? colors.primary;
    final background = Color.alphaBlend(accent.withValues(alpha: .17), colors.surface);
    return DecoratedBox(
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(6)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Text(status.label, style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onSurface, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _details(TrackerIssue item) {
    final info = item.details;
    final canWrite = !_busy && app.canWriteIssues(item.id);
    final activities = <({DateTime time, Widget tile})>[
      for (final entry in _data.entries.where((entry) => entry.entry.issueId == item.id))
        (time: entry.entry.at, tile: ListTile(contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.edit_note), title: Text(entry.title),
          subtitle: Text('${issueDateTime(entry.entry.at)} · ${entry.entry.author}'),
          trailing: const Icon(Icons.open_in_new, size: 17), onTap: () => _openCanvas(entry.id))),
      for (final change in info.history)
        (time: change.at, tile: ListTile(contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.swap_horiz),
          title: Text('${change.from.label} → ${change.to.label}'),
          subtitle: Text('${issueDateTime(change.at)} · ${change.author}'))),
    ]..sort((a, b) => b.time.compareTo(a.time));
    Widget field(String label, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 5), child: SelectableText('$label  $value'));
    return ListView(key: ValueKey(item.id), children: [
      Text(item.title, style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _statusLabel(info.status),
        Chip(label: Text(info.environment)),
        Chip(label: Text(info.priority.label)),
        if (info.wait != IssueWait.none) Chip(label: Text(info.wait.label)),
      ]),
      const SizedBox(height: 6),
      field('Prijavljeno', issueDateTime(info.reportedAt)),
      field('Prijavio', info.reporter),
      if (info.author.isNotEmpty) field('Evidentirao', info.author),
      field('Izvor', info.source),
      if (info.system.isNotEmpty) field('Sistem', info.system),
      if (info.dgpNumber.isNotEmpty) field('DGP', info.dgpNumber),
      if (info.dgpLink.isNotEmpty)
        PlatformOpen.isOpenableUrl(info.dgpLink)
            ? Align(alignment: Alignment.centerLeft, child: TextButton.icon(
                onPressed: () => PlatformOpen.url(info.dgpLink),
                icon: const Icon(Icons.open_in_new, size: 16), label: const Text('Otvori DGP tiket')))
            : field('DGP link', info.dgpLink),
      if (info.impact.isNotEmpty) field('Uticaj', info.impact),
      if (info.reproduction.isNotEmpty) field('Reprodukcija', info.reproduction),
      if (info.resolution.isNotEmpty) field('Ishod', info.resolution),
      if (info.emailLink.isNotEmpty)
        PlatformOpen.isOpenableUrl(info.emailLink)
            ? Align(alignment: Alignment.centerLeft, child: TextButton.icon(
                onPressed: () => PlatformOpen.url(info.emailLink),
                icon: const Icon(Icons.email_outlined), label: const Text('Otvori originalni mejl')))
            : field('Link do mejla', info.emailLink),
      if (info.emailHeaders.isNotEmpty)
        ExpansionTile(tilePadding: EdgeInsets.zero, title: const Text('Zaglavlja originalnog mejla'),
          children: [Align(alignment: Alignment.centerLeft, child: SelectableText(info.emailHeaders))]),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, children: [
        OutlinedButton.icon(onPressed: () => _openCanvas(item.id), icon: const Icon(Icons.article_outlined),
          label: const Text('Sadržaj i prilozi')),
        OutlinedButton(onPressed: canWrite ? () => _edit(item) : null, child: const Text('Izmeni prijavu')),
        FilledButton.tonalIcon(onPressed: canWrite ? () => _addEntry(item) : null,
          icon: const Icon(Icons.add), label: const Text('Unos rada')),
      ]),
      const Divider(),
      Text('Aktivnost', style: Theme.of(context).textTheme.titleMedium),
      if (activities.isEmpty) const Text('Još nema unosa rada.'),
      for (final activity in activities) activity.tile,
    ]);
  }
}
