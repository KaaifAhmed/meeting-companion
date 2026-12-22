import 'dart:convert';

import '../models/mom_report.dart';

/// Result of parsing and validating a raw LLM JSON string.
class MomValidationResult {
  final MomReport report;
  final bool isValidJson;
  final List<String> warnings;

  const MomValidationResult({
    required this.report,
    required this.isValidJson,
    this.warnings = const [],
  });
}

/// Validates, sanitizes, and merges JSON outputs from Stage 2 LLM calls.
class MomJsonValidator {
  static const Set<String> _placeholderOwners = {
    '',
    'unknown',
    'unnamed',
    'none',
    'n/a',
    'na',
    'null',
    'tbd',
    'unassigned',
  };

  static const Set<String> _placeholderDates = {
    '',
    'unknown',
    'none',
    'n/a',
    'na',
    'null',
    'tbd',
    'unassigned',
    'not specified',
    'not confirmed',
  };

  const MomJsonValidator();

  /// Parses [rawOutput] into a validated [MomReport] with graceful fallbacks
  /// on malformed JSON or missing fields.
  MomValidationResult parseAndValidate(String rawOutput) {
    final warnings = <String>[];
    final jsonString = extractJsonObject(rawOutput);

    if (jsonString == null) {
      warnings.add('No JSON object found in LLM output.');
      final fallbackSummary = rawOutput.trim();
      return MomValidationResult(
        report: MomReport(
          summary: fallbackSummary,
          decisions: const [],
          actionItems: const [],
        ),
        isValidJson: false,
        warnings: warnings,
      );
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(jsonString);
    } on FormatException catch (e) {
      warnings.add('Malformed JSON from LLM: ${e.message}');
      return MomValidationResult(
        report: MomReport(
          summary: rawOutput.trim(),
          decisions: const [],
          actionItems: const [],
        ),
        isValidJson: false,
        warnings: warnings,
      );
    }

    if (decoded is! Map<String, dynamic>) {
      warnings.add('Expected top-level JSON object.');
      return MomValidationResult(
        report: MomReport.empty(),
        isValidJson: false,
        warnings: warnings,
      );
    }

    // 1. Summary
    final rawSummary = decoded['summary'];
    final summary = rawSummary is String ? rawSummary.trim() : '';
    if (rawSummary is! String) {
      warnings.add('Missing or non-string "summary" field.');
    }

    // 2. Decisions
    final decisions = <String>[];
    final rawDecisions = decoded['decisions'];
    if (rawDecisions is List) {
      for (final entry in rawDecisions) {
        if (entry is String && entry.trim().isNotEmpty) {
          decisions.add(entry.trim());
        }
      }
    } else if (rawDecisions != null) {
      warnings.add('Non-list "decisions" field ignored.');
    }

    // 3. Action Items
    final actionItems = <ActionItem>[];
    final rawItems = decoded['action_items'];
    if (rawItems is List) {
      for (final entry in rawItems) {
        if (entry is! Map) {
          warnings.add('Skipped malformed action item entry.');
          continue;
        }
        final rawTask = entry['task'];
        final task = rawTask is String ? rawTask.trim() : '';
        if (task.isEmpty) {
          warnings.add('Skipped action item with empty task.');
          continue;
        }

        final owner = _normalizeOwner(entry['owner']);
        final due = _normalizeDue(entry['due']);
        actionItems.add(ActionItem(task: task, owner: owner, due: due));
      }
    } else if (rawItems != null) {
      warnings.add('Non-list "action_items" field ignored.');
    }

    return MomValidationResult(
      report: MomReport(
        summary: summary,
        decisions: decisions,
        actionItems: actionItems,
      ),
      isValidJson: true,
      warnings: warnings,
    );
  }

  /// Merges multiple chunk-level [MomReport]s into one deduplicated report.
  MomReport merge(List<MomReport> reports) {
    if (reports.isEmpty) return MomReport.empty();
    if (reports.length == 1) return reports.first;

    final summaries = <String>[];
    final seenDecisions = <String>{};
    final decisions = <String>[];
    final seenActionKeys = <String>{};
    final actionItems = <ActionItem>[];

    for (final report in reports) {
      if (report.summary.trim().isNotEmpty) {
        summaries.add(report.summary.trim());
      }
      for (final decision in report.decisions) {
        final key = decision.trim().toLowerCase();
        if (key.isNotEmpty && seenDecisions.add(key)) {
          decisions.add(decision.trim());
        }
      }
      for (final item in report.actionItems) {
        final key =
            '${item.task.toLowerCase()}|${item.owner.toLowerCase()}|${item.due.toLowerCase()}';
        if (seenActionKeys.add(key)) {
          actionItems.add(item);
        }
      }
    }

    return MomReport(
      summary: summaries.join(' '),
      decisions: decisions,
      actionItems: actionItems,
    );
  }

  /// Strips optional markdown fences and extracts the outermost JSON object.
  String? extractJsonObject(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('```')) {
      cleaned = cleaned
          .replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '')
          .replaceFirst(RegExp(r'\s*```$'), '')
          .trim();
    }

    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start == -1 || end == -1 || end <= start) {
      return null;
    }
    return cleaned.substring(start, end + 1);
  }

  String _normalizeOwner(dynamic rawOwner) {
    if (rawOwner is! String) return ActionItem.defaultOwner;
    final trimmed = rawOwner.trim();
    if (_placeholderOwners.contains(trimmed.toLowerCase())) {
      return ActionItem.defaultOwner;
    }
    return trimmed;
  }

  String _normalizeDue(dynamic rawDue) {
    if (rawDue is! String) return ActionItem.defaultDue;
    final trimmed = rawDue.trim();
    if (_placeholderDates.contains(trimmed.toLowerCase())) {
      return ActionItem.defaultDue;
    }
    return trimmed;
  }
}
