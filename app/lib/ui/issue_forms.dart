import 'package:flutter/material.dart';

import '../model/issues.dart';
import '../model/timeline.dart';

String issueDateTime(DateTime date) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${timelineDateLabel(date)} ${two(date.hour)}:${two(date.minute)}';
}

typedef IssueDraft = ({String title, IssueDetails details, String description});
typedef EntryDraft = ({String title, IssueEntry entry, String description});

Future<IssueDraft?> editIssue(BuildContext context, {
  required String author,
  required List<String> environments,
  TrackerIssue? issue,
}) => showDialog<IssueDraft>(
  context: context,
  builder: (_) => _IssueForm(author: author, environments: environments, issue: issue),
);

Future<EntryDraft?> editIssueEntry(BuildContext context, String issueId, String author) =>
    showDialog<EntryDraft>(context: context,
      builder: (_) => _EntryForm(issueId: issueId, author: author));

Future<DateTime?> _pickMoment(BuildContext context, DateTime current) async {
  final date = await showDatePicker(context: context, initialDate: current,
    firstDate: DateTime(1900), lastDate: DateTime(2500));
  if (date == null || !context.mounted) return null;
  final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(current));
  if (time == null) return null;
  return DateTime(date.year, date.month, date.day, time.hour, time.minute);
}

Widget _issueField(TextEditingController controller, String label, {
  bool required = false, int lines = 1,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: TextFormField(controller: controller, maxLines: lines,
    decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
    validator: required ? (value) => (value ?? '').trim().isEmpty ? 'Obavezno polje' : null : null,
  ),
);

Widget _issueChoice<T>(String label, T selected, Iterable<T> values,
    String Function(T) name, ValueChanged<T> change) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: DropdownButtonFormField<T>(initialValue: selected, isExpanded: true,
    decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
    items: [for (final value in values)
      DropdownMenuItem(value: value, child: Text(name(value), overflow: TextOverflow.ellipsis)),
    ],
    onChanged: (value) { if (value != null) change(value); },
  ),
);

class _IssueForm extends StatefulWidget {
  const _IssueForm({required this.author, required this.environments, this.issue});
  final String author;
  final List<String> environments;
  final TrackerIssue? issue;
  @override
  State<_IssueForm> createState() => _IssueFormState();
}

class _IssueFormState extends State<_IssueForm> {
  final _form = GlobalKey<FormState>();
  IssueDetails? get _previous => widget.issue?.details;
  late final _fields = {
    'Naslov': TextEditingController(text: widget.issue?.title),
    'Prijavio': TextEditingController(text: _previous?.reporter),
    'Evidentirao': TextEditingController(text: widget.author),
    'Sistem / komponenta': TextEditingController(text: _previous?.system),
    'DGP broj': TextEditingController(text: _previous?.dgpNumber),
    'DGP link': TextEditingController(text: _previous?.dgpLink),
    'Link do mejla': TextEditingController(text: _previous?.emailLink),
    'Zaglavlja mejla': TextEditingController(text: _previous?.emailHeaders),
    'Opseg uticaja': TextEditingController(text: _previous?.impact),
    'Koraci za reprodukciju': TextEditingController(text: _previous?.reproduction),
    'Ishod': TextEditingController(text: _previous?.resolution),
    'Opis originalne prijave': TextEditingController(),
  };
  late final _environments = {...issueEnvironments, ...widget.environments};
  late String _environment = _previous?.environment.isNotEmpty == true
      ? _previous!.environment : issueEnvironments.first;
  late String _source = issueSources.contains(_previous?.source) ? _previous!.source : issueSources.first;
  late DateTime _moment = _previous?.reportedAt ?? DateTime.now();
  late IssueStatus _status = _previous?.status ?? IssueStatus.reported;
  late IssuePriority _priority = _previous?.priority ?? IssuePriority.normal;
  late IssueWait _wait = _previous?.wait ?? IssueWait.none;

  @override
  void dispose() {
    for (final field in _fields.values) { field.dispose(); }
    super.dispose();
  }

  String _value(String field) => _fields[field]!.text.trim();

  Future<void> _addEnvironment() async {
    String name = '';
    final picked = await showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: const Text('Novo okruženje'),
      content: TextField(autofocus: true, onChanged: (value) => name = value.trim(),
        onSubmitted: (value) => Navigator.pop(context, value.trim())),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Otkaži')),
        FilledButton(onPressed: () => Navigator.pop(context, name), child: const Text('Dodaj')),
      ],
    ));
    if (!mounted || picked == null || picked.isEmpty) return;
    setState(() {
      _environment = _environments.where((item) => item.toLowerCase() == picked.toLowerCase())
          .firstOrNull ?? picked;
      _environments.add(_environment);
    });
  }

  void _save() {
    if (!(_form.currentState?.validate() ?? false)) return;
    Navigator.pop<IssueDraft>(context, (
      title: _value('Naslov'), description: _value('Opis originalne prijave'),
      details: IssueDetails(
        reportedAt: _moment, reporter: _value('Prijavio'), environment: _environment,
        author: _value('Evidentirao'), source: _source, status: _status, priority: _priority,
        wait: _wait, system: _value('Sistem / komponenta'),
        dgpNumber: _value('DGP broj'), dgpLink: _value('DGP link'),
        emailLink: _value('Link do mejla'), emailHeaders: _value('Zaglavlja mejla'), impact: _value('Opseg uticaja'),
        reproduction: _value('Koraci za reprodukciju'), resolution: _value('Ishod'),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    Widget field(String name, {bool required = false, int lines = 1}) =>
        _issueField(_fields[name]!, name, required: required, lines: lines);
    return AlertDialog(
      title: Text(widget.issue == null ? 'Nova prijava' : 'Izmena prijave'),
      scrollable: true,
      content: SizedBox(width: 610, child: Form(key: _form, child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field('Naslov', required: true),
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.schedule),
            title: const Text('Datum i vreme prijave'), subtitle: Text(issueDateTime(_moment)),
            onTap: () async {
              final date = await _pickMoment(context, _moment);
              if (mounted && date != null) setState(() => _moment = date);
            }),
          field('Prijavio', required: true),
          field('Evidentirao', required: true),
          Row(children: [
            Expanded(child: _issueChoice('Environment', _environment, {..._environments, _environment},
              (item) => item, (item) => setState(() => _environment = item))),
            IconButton(tooltip: 'Dodaj environment', onPressed: _addEnvironment, icon: const Icon(Icons.add)),
          ]),
          _issueChoice('Izvor', _source, issueSources, (item) => item,
            (item) => setState(() => _source = item)),
          if (widget.issue == null) ...[
            field('Opis originalne prijave', lines: 3),
            const Padding(padding: EdgeInsets.only(bottom: 10),
              child: Text('Posle kreiranja, nalepi tabele, slike i ostale priloge u otvoreni editor.')),
          ],
          _issueChoice('Status', _status, IssueStatus.values, (item) => item.label,
            (item) => setState(() => _status = item)),
          _issueChoice('Prioritet', _priority, IssuePriority.values, (item) => item.label,
            (item) => setState(() => _priority = item)),
          _issueChoice('Zastoj', _wait, IssueWait.values, (item) => item.label,
            (item) => setState(() => _wait = item)),
          field('Sistem / komponenta'),
          field('DGP broj'),
          field('DGP link'),
          field('Opseg uticaja'),
          field('Koraci za reprodukciju', lines: 2),
          field('Ishod', lines: 2),
          field('Link do mejla'),
          field('Zaglavlja mejla', lines: 3),
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Otkaži')),
        FilledButton(onPressed: _save, child: Text(widget.issue == null ? 'Kreiraj prijavu' : 'Sačuvaj')),
      ],
    );
  }
}

class _EntryForm extends StatefulWidget {
  const _EntryForm({required this.issueId, required this.author});
  final String issueId, author;
  @override
  State<_EntryForm> createState() => _EntryFormState();
}

class _EntryFormState extends State<_EntryForm> {
  final _form = GlobalKey<FormState>();
  final _description = TextEditingController();
  late final _author = TextEditingController(text: widget.author);
  DateTime _moment = DateTime.now();

  @override
  void dispose() {
    _description.dispose();
    _author.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Novi unos rada'), scrollable: true,
    content: SizedBox(width: 500, child: Form(key: _form, child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.schedule), title: Text(issueDateTime(_moment)),
          onTap: () async {
            final date = await _pickMoment(context, _moment);
            if (mounted && date != null) setState(() => _moment = date);
          }),
        _issueField(_author, 'Autor', required: true),
        _issueField(_description, 'Opis rada', lines: 4),
      ],
    ))),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Otkaži')),
      FilledButton(onPressed: () {
        if (!(_form.currentState?.validate() ?? false)) return;
        final description = _description.text.trim();
        final firstLine = description.split('\n').first.trim();
        final title = firstLine.characters.length <= 90
            ? firstLine : '${firstLine.characters.take(90)}…';
        Navigator.pop<EntryDraft>(context, (
          title: title.isEmpty ? 'Unos rada ${issueDateTime(_moment)}' : title,
          description: description,
          entry: IssueEntry(issueId: widget.issueId, at: _moment, author: _author.text.trim()),
        ));
      }, child: const Text('Sačuvaj i otvori editor')),
    ],
  );
}
