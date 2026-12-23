import 'package:flutter_test/flutter_test.dart';
import 'package:meeting_companion/models/mom_models.dart';

void main() {
  group('ActionItem.fromJson', () {
    test('defaults missing owner to Unassigned and missing due to TBD', () {
      final item = ActionItem.fromJson({'task': 'Clean up staging DB logs'});

      expect(item.task, 'Clean up staging DB logs');
      expect(item.owner, 'Unassigned');
      expect(item.due, 'TBD');
    });

    test('defaults null and blank owner/due to Unassigned and TBD', () {
      final item = ActionItem.fromJson({
        'task': 'Update invoice PDF font',
        'owner': '   ',
        'due': null,
      });

      expect(item.owner, 'Unassigned');
      expect(item.due, 'TBD');
    });

    test('preserves trimmed owner and due when provided', () {
      final item = ActionItem.fromJson({
        'task': 'Review iOS promo code PR',
        'owner': '  Saad ',
        'due': ' Tomorrow 11 AM ',
      });

      expect(item.task, 'Review iOS promo code PR');
      expect(item.owner, 'Saad');
      expect(item.due, 'Tomorrow 11 AM');
    });
  });

  group('MeetingMinutes', () {
    test('parses valid JSON and applies defaults on action items', () {
      final minutes = MeetingMinutes.fromJson({
        'summary': 'Weekly sprint sync covering checkout fixes and dark mode.',
        'decisions': [
          'Skip Redis retry queue and log failed webhooks to Sentry.',
          'Push dark mode launch to next Wednesday.',
        ],
        'action_items': [
          {
            'task': 'Review iOS promo code PR',
            'owner': 'Saad',
            'due': 'Tomorrow 11 AM',
          },
          {
            'task': 'Run staging DB log cleanup script',
          },
          {
            'task': 'Change invoice PDF font to Inter',
            'owner': 'Usman',
            'due': '',
          },
        ],
      });

      expect(
        minutes.summary,
        'Weekly sprint sync covering checkout fixes and dark mode.',
      );
      expect(minutes.decisions.length, 2);
      expect(minutes.actionItems.length, 3);
      expect(minutes.actionItems[0].owner, 'Saad');
      expect(minutes.actionItems[0].due, 'Tomorrow 11 AM');
      expect(minutes.actionItems[1].owner, 'Unassigned');
      expect(minutes.actionItems[1].due, 'TBD');
      expect(minutes.actionItems[2].owner, 'Usman');
      expect(minutes.actionItems[2].due, 'TBD');
    });

    test('toMarkdown renders summary, decisions, and action items table', () {
      const minutes = MeetingMinutes(
        summary: 'Sprint sync summary.',
        decisions: ['Use click-to-play for onboarding video.'],
        actionItems: [
          ActionItem(task: 'Cleanup staging logs'),
          ActionItem(task: 'Inform marketing', owner: 'Bilal', due: 'Today'),
        ],
      );

      final markdown = minutes.toMarkdown();

      expect(markdown, contains('# Minutes of Meeting'));
      expect(markdown, contains('## Summary\nSprint sync summary.'));
      expect(markdown, contains('- Use click-to-play for onboarding video.'));
      expect(markdown, contains('| Task | Owner | Due |'));
      expect(markdown, contains('| Cleanup staging logs | Unassigned | TBD |'));
      expect(markdown, contains('| Inform marketing | Bilal | Today |'));
    });

    test('toMarkdown handles empty fields gracefully', () {
      const minutes = MeetingMinutes(
        summary: '',
        decisions: [],
        actionItems: [],
      );

      final markdown = minutes.toMarkdown();

      expect(markdown, contains('_No summary provided._'));
      expect(markdown, contains('- _None recorded._'));
    });
  });
}
