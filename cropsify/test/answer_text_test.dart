import 'package:cropsify/widgets/answer_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('### lines are headings and their text is a paragraph', () {
    final b = parseAnswer('Sow in November [1].\n\n### Seed rate\n50 kg per acre [2].\n\n### Conditions\nLate sowing: more seed [2].');
    expect(b.map((x) => x.kind).toList(), [
      AnswerBlockKind.paragraph,
      AnswerBlockKind.heading,
      AnswerBlockKind.paragraph,
      AnswerBlockKind.heading,
      AnswerBlockKind.paragraph,
    ]);
    expect(b[1].text, 'Seed rate');
    expect(b[3].text, 'Conditions');
  });

  test('the old "- **Label:**" shape reads as headings, not dashes', () {
    final b = parseAnswer('**Direct answer:** Plant certified seed [1].\n\n**Steps**\n\n'
        '- **Variety & seed treatment:** Use certified seed [1].\n\n'
        '- **Land preparation:**\n  - For irrigated fields, plough 2-3 times [3].\n  - Calibrate the drill [3].');
    final headings = b.where((x) => x.kind == AnswerBlockKind.heading).map((x) => x.text).toList();
    expect(headings, ['Direct answer', 'Steps', 'Variety & seed treatment', 'Land preparation']);
    final bullets = b.where((x) => x.kind == AnswerBlockKind.bullet).toList();
    expect(bullets.length, 2);
    expect(bullets.every((x) => x.level == 0 && !x.text.startsWith('-')), isTrue);
    expect(b.any((x) => x.text.contains('**')), isFalse);
  });

  test('the live answer from the phone screenshot', () {
    final b = parseAnswer('Plant certified wheat seed at the recommended time. Follow the steps below in order.\r\n\r\n'
        '### Variety and Seed Treatment\r\nUse certified, disease-free seed. [1]\r\n\r\n'
        '​### Land Preparation and Sowing Method\nFor irrigated fields, plough 2-3 times. [3]');
    expect(b.where((x) => x.kind == AnswerBlockKind.heading).map((x) => x.text).toList(),
        ['Variety and Seed Treatment', 'Land Preparation and Sowing Method']);
    expect(b.any((x) => x.text.contains('#')), isFalse);
  });

  test('plain text is one paragraph, untouched', () {
    final b = parseAnswer('Hello, how can I help?');
    expect(b.single.kind, AnswerBlockKind.paragraph);
    expect(b.single.text, 'Hello, how can I help?');
  });
}
