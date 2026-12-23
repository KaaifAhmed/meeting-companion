class ActionItem {
  final String task;
  final String owner;
  final String due;

  const ActionItem({
    required this.task,
    this.owner = 'Unassigned',
    this.due = 'TBD',
  });

  factory ActionItem.fromJson(Map<String, dynamic> json) {
    final rawOwner = json['owner']?.toString().trim();
    final rawDue = json['due']?.toString().trim();

    return ActionItem(
      task: (json['task']?.toString().trim() ?? ''),
      owner: (rawOwner == null || rawOwner.isEmpty) ? 'Unassigned' : rawOwner,
      due: (rawDue == null || rawDue.isEmpty) ? 'TBD' : rawDue,
    );
  }

  Map<String, dynamic> toJson() => {
        'task': task,
        'owner': owner,
        'due': due,
      };
}

class MeetingMinutes {
  final String summary;
  final List<String> decisions;
  final List<ActionItem> actionItems;

  const MeetingMinutes({
    required this.summary,
    required this.decisions,
    required this.actionItems,
  });

  factory MeetingMinutes.fromJson(Map<String, dynamic> json) {
    final rawDecisions = json['decisions'];
    final decisions = rawDecisions is List
        ? rawDecisions
            .map((item) => item.toString().trim())
            .where((item) => item.isNotEmpty)
            .toList()
        : <String>[];

    final rawActionItems = json['action_items'];
    final actionItems = rawActionItems is List
        ? rawActionItems
            .whereType<Map<String, dynamic>>()
            .map(ActionItem.fromJson)
            .toList()
        : <ActionItem>[];

    return MeetingMinutes(
      summary: json['summary']?.toString().trim() ?? '',
      decisions: decisions,
      actionItems: actionItems,
    );
  }

  Map<String, dynamic> toJson() => {
        'summary': summary,
        'decisions': decisions,
        'action_items': actionItems.map((item) => item.toJson()).toList(),
      };

  String toMarkdown() {
    final buffer = StringBuffer();

    buffer.writeln('# Minutes of Meeting');
    buffer.writeln();

    buffer.writeln('## Summary');
    buffer.writeln(summary.isEmpty ? '_No summary provided._' : summary);
    buffer.writeln();

    buffer.writeln('## Decisions');
    if (decisions.isEmpty) {
      buffer.writeln('- _None recorded._');
    } else {
      for (final decision in decisions) {
        buffer.writeln('- $decision');
      }
    }
    buffer.writeln();

    buffer.writeln('## Action Items');
    if (actionItems.isEmpty) {
      buffer.writeln('- _None recorded._');
    } else {
      buffer.writeln('| Task | Owner | Due |');
      buffer.writeln('| --- | --- | --- |');
      for (final item in actionItems) {
        buffer.writeln('| ${item.task} | ${item.owner} | ${item.due} |');
      }
    }

    return buffer.toString().trimRight();
  }
}
