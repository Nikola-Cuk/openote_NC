const issueSectionTitle = 'Issue Tracker';
const issueMetadataKey = 'openoteNC.issue';
const issueEntryKey = 'openoteNC.issueEntry';
const issueTimelineKey = 'openoteNC.issueTimeline';

enum PageSortOrder { newestCreated, oldestCreated, aToZ, zToA, activeFirst, closedFirst }

const issueEnvironments = ['Produkcija', 'CroProdukcija', 'Test', 'UAT', 'MPoC'];
const issueSources = ['Ručno', 'Email', 'Telefon', 'Chat', 'Drugo'];

enum IssueStatus {
  reported('Prijavljeno', '#64748B'),
  dgp('Otvoren tiket DGP', '#7C3AED'),
  inProgress('U obradi', '#2563EB'),
  testing('Testira se', '#A16207'),
  done('Završeno', '#15803D');

  const IssueStatus(this.label, this.color);
  final String label, color;
}

enum IssuePriority {
  low('Nizak'), normal('Normalan'), high('Visok'), critical('Kritičan');

  const IssuePriority(this.label);
  final String label;
}

enum IssueWait {
  none('Bez zastoja'), dgp('Čeka DGP'), reply('Čeka odgovor'), other('Drugo');

  const IssueWait(this.label);
  final String label;
}

String _text(Map raw, String key) => raw[key] is String ? raw[key] as String : '';

DateTime? _date(Map raw, String key) => DateTime.tryParse(_text(raw, key))?.toLocal();

class IssueHistory {
  const IssueHistory(this.at, this.author, this.from, this.to);
  final DateTime at;
  final String author;
  final IssueStatus from, to;

  Map<String, Object?> toJson() => {
    'at': at.toUtc().toIso8601String(), 'author': author, 'from': from.name, 'to': to.name,
  };

  static IssueHistory? fromJson(Object? value) {
    if (value is! Map) return null;
    final at = _date(value, 'at');
    final from = IssueStatus.values.asNameMap()[value['from']];
    final to = IssueStatus.values.asNameMap()[value['to']];
    if (at == null || from == null || to == null) return null;
    return IssueHistory(at, _text(value, 'author'), from, to);
  }
}

class IssueDetails {
  const IssueDetails({required this.reportedAt, required this.reporter,
    required this.environment, this.source = 'Ručno', this.author = '',
    this.status = IssueStatus.reported, this.priority = IssuePriority.normal,
    this.wait = IssueWait.none, this.system = '', this.dgpNumber = '',
    this.dgpLink = '', this.emailLink = '', this.emailHeaders = '', this.impact = '', this.reproduction = '',
    this.resolution = '', this.history = const []});

  final DateTime reportedAt;
  final String reporter, environment, source, author, system, dgpNumber,
      dgpLink, emailLink, emailHeaders, impact, reproduction, resolution;
  final IssueStatus status;
  final IssuePriority priority;
  final IssueWait wait;
  final List<IssueHistory> history;

  Map<String, Object?> toJson() => {
    'reportedAt': reportedAt.toUtc().toIso8601String(), 'reporter': reporter,
    'environment': environment, 'source': source, 'author': author, 'status': status.name,
    'priority': priority.name, 'wait': wait.name, 'system': system,
    'dgpNumber': dgpNumber, 'dgpLink': dgpLink, 'emailLink': emailLink, 'emailHeaders': emailHeaders,
    'impact': impact, 'reproduction': reproduction, 'resolution': resolution,
    'history': history.map((change) => change.toJson()).toList(),
  };

  static IssueDetails? fromJson(Object? value) {
    if (value is! Map) return null;
    final date = _date(value, 'reportedAt');
    if (date == null) return null;
    final changes = value['history'];
    return IssueDetails(
      reportedAt: date, reporter: _text(value, 'reporter'),
      environment: _text(value, 'environment'), source: _text(value, 'source'),
      author: _text(value, 'author'), system: _text(value, 'system'),
      status: IssueStatus.values.asNameMap()[value['status']] ?? IssueStatus.reported,
      priority: IssuePriority.values.asNameMap()[value['priority']] ?? IssuePriority.normal,
      wait: IssueWait.values.asNameMap()[value['wait']] ?? IssueWait.none,
      dgpNumber: _text(value, 'dgpNumber'), dgpLink: _text(value, 'dgpLink'),
      emailLink: _text(value, 'emailLink'), emailHeaders: _text(value, 'emailHeaders'), impact: _text(value, 'impact'),
      reproduction: _text(value, 'reproduction'), resolution: _text(value, 'resolution'),
      history: changes is List ? changes.map(IssueHistory.fromJson).whereType<IssueHistory>().toList()
          : const [],
    );
  }

  IssueDetails withHistoryFrom(IssueDetails old, String by, DateTime now) =>
      fromJson({...toJson(), 'author': old.author, 'history': [
        ...old.history.map((entry) => entry.toJson()),
        if (old.status != status) IssueHistory(now, by, old.status, status).toJson(),
      ]})!;
}

class IssueEntry {
  const IssueEntry({required this.issueId, required this.at, required this.author});
  final String issueId, author;
  final DateTime at;

  Map<String, Object?> toJson() =>
      {'issueId': issueId, 'at': at.toUtc().toIso8601String(), 'author': author};

  static IssueEntry? fromJson(Object? value) {
    if (value is! Map) return null;
    final at = _date(value, 'at');
    final issueId = _text(value, 'issueId');
    if (at == null || issueId.isEmpty) return null;
    return IssueEntry(issueId: issueId, at: at, author: _text(value, 'author'));
  }
}

typedef TrackerIssue = ({String id, String title, IssueDetails details});
typedef TrackerEntry = ({String id, String title, IssueEntry entry});
