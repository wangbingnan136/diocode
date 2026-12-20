import 'dart:typed_data';

import 'package:baocode/chat/chat_models.dart';
import 'package:baocode/chat/conversation_text.dart';
import 'package:baocode/l10n/l10n.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final items = <ChatItem>[
    const UserMessageItem(text: 'Read the file'),
    const ThinkingItem(text: 'Let me look.', tokens: 3),
    const ToolCallItem(
      kind: ToolKind.read,
      target: 'a.dart',
      output: 'has ``` in it',
    ),
    const AssistantTextItem('It says hi.'),
    const UserMessageItem(text: 'Thanks', fromAgent: 'Bot'),
    const AssistantTextItem('  '),
  ];

  test('messages only: who said what, steps left out', () {
    expect(
      conversationText(items, full: false, l10n: englishLocalizations),
      '## User\n\nRead the file\n\n## Assistant\n\nIt says hi.\n\n'
      '## Bot\n\nThanks',
    );
  });

  test('in full: the steps opened, fenced past their own backticks, under '
      'the same heading as the reply they lead to', () {
    final text = conversationText(
      items,
      full: true,
      l10n: englishLocalizations,
    );
    expect('## Assistant'.allMatches(text), hasLength(1));
    expect(text, contains('Let me look.'));
    expect(text, contains('````\n'));
    expect(text, contains('has ``` in it\n````'));
    expect(text.indexOf('a.dart'), lessThan(text.indexOf('It says hi.')));
  });
  test('full copy includes nested work and a report just once', () {
    const items = [
      AgentItem(
        description: 'Research',
        prompt: 'Look it up',
        children: [
          ToolCallItem(
            kind: ToolKind.read,
            target: 'nested.txt',
            output: 'nested output',
          ),
          AssistantTextItem('Report'),
        ],
        result: 'Report',
      ),
    ];
    final text = conversationText(
      items,
      full: true,
      l10n: englishLocalizations,
    );
    expect(text, contains('Look it up'));
    expect(text, contains('nested output'));
    expect('Report'.allMatches(text), hasLength(1));
    expect(
      conversationText(items, full: false, l10n: englishLocalizations),
      isEmpty,
    );
  });

  test('preserves indentation and image references, skips unsent text', () {
    final image = ImageAttachment(
      bytes: Uint8List(0),
      mediaType: 'image/png',
      number: 3,
    );
    final text = conversationText(
      [
        UserMessageItem(text: '', images: [image]),
        const AssistantTextItem('    code'),
        UserMessageItem(text: 'See [Image #3]', images: [image]),
        const UserMessageItem(text: 'draft', queued: true),
      ],
      full: true,
      l10n: englishLocalizations,
    );
    expect(
      text,
      '## User\n\n[Image #3]\n\n## Assistant\n\n    code\n\n## User\n\nSee [Image #3]',
    );
  });
}
