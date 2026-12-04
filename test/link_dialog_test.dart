import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slate/widgets/rich_text_editor.dart';

Future<QuillController> pumpToolbar(
  WidgetTester tester, {
  String initial = '',
}) async {
  final c = createSelectionSafeQuillController();
  if (initial.isNotEmpty) {
    c.document.insert(0, initial);
  }
  c.updateSelection(
    TextSelection.collapsed(offset: initial.length),
    ChangeSource.local,
  );
  final focus = FocusNode();
  addTearDown(focus.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: RichTextFormatToolbar(controller: c, editorFocusNode: focus),
      ),
    ),
  );
  return c;
}

Future<void> openLinkDialog(WidgetTester tester) async {
  await tester.tap(find.byIcon(Icons.link));
  await tester.pumpAndSettle();
}

String? linkAt(QuillController c, int offset) =>
    c.document.collectStyle(offset, 1).attributes[Attribute.link.key]?.value
        as String?;

void main() {
  testWidgets('typing text and a URL with nothing selected inserts a link', (
    tester,
  ) async {
    final c = await pumpToolbar(tester, initial: 'See ');
    await openLinkDialog(tester);

    await tester.enterText(
      find.widgetWithText(TextField, 'URL'),
      'example.com',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Text to show (optional)'),
      'my site',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(c.document.toPlainText(), 'See my site\n');
    for (var i = 4; i < 11; i++) {
      expect(linkAt(c, i), 'https://example.com', reason: 'offset $i');
    }
    expect(linkAt(c, 0), isNull);

    // Text typed straight after the link is not part of it.
    final at = c.selection.baseOffset;
    expect(at, 11);
    c.replaceText(at, 0, '!', const TextSelection.collapsed(offset: 12));
    expect(c.document.toPlainText(), 'See my site!\n');
    expect(linkAt(c, 11), isNull);
    expect(linkAt(c, 10), 'https://example.com');
  });

  testWidgets('a URL alone with nothing selected inserts the URL as a link', (
    tester,
  ) async {
    final c = await pumpToolbar(tester);
    await openLinkDialog(tester);

    await tester.enterText(
      find.widgetWithText(TextField, 'URL'),
      'example.com',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(c.document.toPlainText(), 'https://example.com\n');
    expect(linkAt(c, 0), 'https://example.com');
    expect(linkAt(c, 18), 'https://example.com');
  });

  testWidgets('selected text still becomes a link', (tester) async {
    final c = await pumpToolbar(tester, initial: 'hello world');
    c.updateSelection(
      const TextSelection(baseOffset: 6, extentOffset: 11),
      ChangeSource.local,
    );
    await tester.pump();
    await openLinkDialog(tester);

    await tester.enterText(
      find.widgetWithText(TextField, 'URL'),
      'example.com',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(c.document.toPlainText(), 'hello world\n');
    expect(linkAt(c, 5), isNull);
    expect(linkAt(c, 6), 'https://example.com');
    expect(linkAt(c, 10), 'https://example.com');
  });
}
