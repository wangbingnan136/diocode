import 'dart:convert';

import 'package:bao_remote/acp.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> entry(String type, String content) => {
  'type': type,
  'message': {'role': type, 'content': content},
};

List<String> texts(String reminder, int budget) {
  final rows = reminder.split('\n').where((line) => line.startsWith('{'));
  expect(utf8.encode(rows.join('\n')).length, lessThanOrEqualTo(budget));
  return [for (final row in rows) (jsonDecode(row) as Map)['text'] as String];
}

void main() {
  test('keep full instructions when the whole handoff fits', () {
    final text = 'START ${"🧪" * 9000} END';
    final reminder = handoffReminder([entry('user', text)])!;
    expect(texts(reminder, handoffBudget).single == text, isTrue);
  });

  test('long output preserves corrections and both ends of the summary', () {
    final reminder = handoffReminder([
      entry('user', 'before compression'),
      {'type': 'system', 'subtype': 'compact_boundary'},
      {
        ...entry('user', 'SUMMARY ${"中\n" * 12000} KEEP_LOCK'),
        'isCompactSummary': true,
      },
      entry('assistant', 'log' * 12000),
      entry('user', 'CORRECTION use the last duplicate'),
      entry('assistant', 'a' * 24000),
      entry('user', 'REVISED sort by first occurrence'),
      entry('assistant', '${"b" * 24000} TEST_PENDING'),
    ], budget: 6000)!;
    final text = texts(reminder, 6000).join(' ');
    expect(text.contains('before compression'), isFalse);
    expect(
      RegExp(r'SUMMARY[\s\S]*KEEP_LOCK.*CORRECTION.*REVISED.*TEST_PENDING')
          .hasMatch(text),
      isTrue,
    );
  });

  test('a tiny remaining allowance never throws or produces broken JSON', () {
    for (final budget in [0, 10, 75, 127]) {
      final reminder = handoffReminder([
        entry('user', '🧪' * 250),
        entry('assistant', 'test' * 300),
      ], budget: budget)!;
      texts(reminder, budget);
    }
  });
}
