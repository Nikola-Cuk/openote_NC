import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/editor/flashcard_view.dart';
import 'package:openote/markdown/md_render.dart';
import 'package:openote/model/inline_atom.dart';
import 'package:openote/study/flashcards.dart';

void main() {
  test('selected text combines family, size and foreground color', () {
    final spans = inlineSpans('{{@Times%20New%20Roman {{%18 {{#123456 text}}}}}}',
        const TextStyle(), false);
    final span = spans.single as TextSpan;
    expect(span.text, 'text');
    expect(span.style?.fontFamily, 'Times New Roman');
    expect(span.style?.fontSize, 30);
    expect(span.style?.color, const Color(0xFF123456));
  });

  test('table typography survives structural changes and serialization', () {
    final table = const TableData(cells: [['Heading']], colWidths: [])
        .withTypography(family: 'Arial', size: 20)
        .insertRow(1).insertColumn(1).withCell(1, 1, 'Value');
    final reopened = TableData.from(table.toContent());
    expect(reopened.sameAs(table), isTrue);
    expect(reopened.fontFamily, 'Arial');
    expect(reopened.fontSize, 20);
  });

  testWidgets('a flashcard corner changes its own width and height', (tester) async {
    var card = const CardFaces(front: 'Question', back: 'Answer');
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: Align(alignment: Alignment.topLeft, child: ResizableFlashcard(
        width: 300, height: 170, maxWidth: 400,
        onResize: (width, height) => card = card.resized(width, height),
        child: const ColoredBox(color: Colors.white),
      )),
    )));
    final handle = find.byKey(const ValueKey('flashcard-resize-handle'));
    await tester.drag(handle, const Offset(-55, -35));
    await tester.pumpAndSettle();
    expect(card.width, closeTo(245, 1));
    expect(card.height, closeTo(135, 1));
    final reopened = inlineCardAtLine(card.toInlineSource());
    expect(reopened?.width, card.width);
    expect(reopened?.height, card.height);
    expect(reopened?.front, 'Question');
  });
}
