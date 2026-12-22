/// A single concrete action item extracted from a meeting transcript.
class ActionItem {
  static const String defaultOwner = 'Unassigned';
  static const String defaultDue = 'TBD';

  final String task;
  final String owner;
  final String due;

  const ActionItem({
    required this.task,
    this.owner = defaultOwner,
    this.due = defaultDue,
  });

  Map<String, dynamic> toJson() => {
        'task': task,
        'owner': owner,
        'due': due,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ActionItem &&
          runtimeType == other.runtimeType &&
          task == other.task &&
          owner == other.owner &&
          due == other.due;

  @override
  int get hashCode => Object.hash(task, owner, due);

  @override
  String toString() => 'ActionItem(task: $task, owner: $owner, due: $due)';
}

/// Standardized Stage 2 Minutes of Meeting (MoM) output.
class MomReport {
  final String summary;
  final List<String> decisions;
  final List<ActionItem> actionItems;

  const MomReport({
    required this.summary,
    required this.decisions,
    required this.actionItems,
  });

  factory MomReport.empty() => const MomReport(
        summary: '',
        decisions: [],
        actionItems: [],
      );

  Map<String, dynamic> toJson() => {
        'summary': summary,
        'decisions': decisions,
        'action_items': actionItems.map((e) => e.toJson()).toList(),
      };

  /// Renders this MoM report as clean, copy/export-ready Markdown.
  String toMarkdown() {
    final buffer = StringBuffer()
      ..writeln('# Minutes of Meeting')
      ..writeln()
      ..writeln('## Summary')
      ..writeln(summary.isNotEmpty ? summary : 'No summary generated.')
      ..writeln()
      ..writeln('## Key Decisions');

    if (decisions.isEmpty) {
      buffer.writeln('- None recorded.');
    } else {
      for (final decision in decisions) {
        buffer.writeln('- $decision');
      }
    }

    buffer
      ..writeln()
      ..writeln('## Action Items');

    if (actionItems.isEmpty) {
      buffer.writeln('- None recorded.');
    } else {
      buffer
        ..writeln('| Task | Owner | Due |')
        ..writeln('| :--- | :--- | :--- |');
      for (final item in actionItems) {
        buffer.writeln('| ${item.task} | ${item.owner} | ${item.due} |');
      }
    }

    return buffer.toString().trimRight();
  }
}
