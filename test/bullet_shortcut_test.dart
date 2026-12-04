import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slate/widgets/rich_text_editor.dart';

/// Types [text] one character at a time at the caret, the way the editor
/// feeds keystrokes (and IME commits) into the controller.
void type(QuillController c, String text) {
  for (final ch in text.split('')) {
    final at = c.selection.baseOffset;
    c.replaceText(at, 0, ch, TextSelection.collapsed(offset: at + 1));
  }
}

QuillController controller({String initial = ''}) {
  final c = createSelectionSafeQuillController(bulletShortcut: true);
  if (initial.isNotEmpty) {
    c.document.insert(0, initial);
    c.updateSelection(
      TextSelection.collapsed(offset: initial.length),
      ChangeSource.local,
    );
  }
  return c;
}

/// Block attributes of the [lineIndex]-th line (lists live inside a Block).
Map<String, dynamic>? lineAttributes(QuillController c, int lineIndex) {
  final lines = c.document.toPlainText().split('\n');
  var offset = 0;
  for (var i = 0; i < lineIndex; i++) {
    offset += lines[i].length + 1;
  }
  final line = c.document.queryChild(offset).node! as Line;
  return line.style.toJson();
}

void main() {
  test('"- " at the start of a line becomes a bullet', () {
    final c = controller();
    type(c, '- milk');

    expect(c.document.toPlainText(), 'milk\n');
    expect(lineAttributes(c, 0), {'list': 'bullet'});
  });

  test('works on a later line too', () {
    final c = controller(initial: 'Shopping\n');
    type(c, '- eggs');

    expect(c.document.toPlainText(), 'Shopping\neggs\n');
    expect(lineAttributes(c, 0), isNull);
    expect(lineAttributes(c, 1), {'list': 'bullet'});
  });

  test('a dash mid-line is left alone', () {
    final c = controller();
    type(c, 'a - b');

    expect(c.document.toPlainText(), 'a - b\n');
    expect(lineAttributes(c, 0), isNull);
  });

  test('other characters after a leading dash are left alone', () {
    final c = controller();
    type(c, '-5 degrees');

    expect(c.document.toPlainText(), '-5 degrees\n');
    expect(lineAttributes(c, 0), isNull);
  });

  test('typing "- " inside a list item keeps the text', () {
    final c = controller();
    type(c, '- ');
    type(c, '- x');

    expect(c.document.toPlainText(), '- x\n');
    expect(lineAttributes(c, 0), {'list': 'bullet'});
  });

  test('off unless enabled', () {
    final c = createSelectionSafeQuillController();
    type(c, '- milk');

    expect(c.document.toPlainText(), '- milk\n');
  });

  group('Backspace right after an auto-bullet gives back a plain "- "', () {
    Future<QuillController> pumpEditor(
      WidgetTester tester,
      String initial,
    ) async {
      final c = controller(initial: initial);
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates:
              FlutterQuillLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Actions(
              actions: {
                DeleteCharacterIntent:
                    SelectionSafeDeleteAction<DeleteCharacterIntent>(c),
              },
              child: QuillEditor(
                controller: c,
                focusNode: focus,
                scrollController: scroll,
                config: QuillEditorConfig(
                  // ignore: experimental_member_use
                  onKeyPressed: (e, _) => handleSelectionSafeDeleteKey(c, e),
                ),
              ),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      return c;
    }

    for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
      for (final initial in ['', 'Shopping\n']) {
        final where = initial.isEmpty ? 'first line' : 'later line';
        testWidgets('${platform.name}, $where', (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          final c = await pumpEditor(tester, initial);

          type(c, '- ');
          await tester.pump();
          expect(lineAttributes(c, initial.isEmpty ? 0 : 1), {
            'list': 'bullet',
          });

          await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
          await tester.pump();

          expect(c.document.toPlainText(), '$initial- \n');
          expect(lineAttributes(c, initial.isEmpty ? 0 : 1), isNull);
          expect(c.selection.baseOffset, initial.length + 2);

          // Carrying on typing keeps the plain dash.
          type(c, 'milk');
          await tester.pump();
          expect(c.document.toPlainText(), '$initial- milk\n');
          debugDefaultTargetPlatformOverride = null;
        });
      }
    }

    test('restores a formatted previous line exactly', () async {
      final c = controller(initial: 'Shopping\n');
      c.formatText(0, 0, Attribute.h2);
      type(c, '- ');
      // The merge Backspace produces on a later line.
      c.compose(
        Delta()
          ..retain(8)
          ..delete(1)
          ..retain(1, {'list': null}),
        const TextSelection.collapsed(offset: 8),
        ChangeSource.local,
      );
      await Future<void>.delayed(Duration.zero);

      expect(c.document.toPlainText(), 'Shopping\n- \n');
      expect(lineAttributes(c, 0), {'header': 2});
      expect(lineAttributes(c, 1), isNull);
    });

    test('only the very next edit can undo it', () async {
      final c = controller();
      type(c, '- a');
      // Now remove the bullet style the way Backspace would.
      c.formatText(0, 0, Attribute.clone(Attribute.ul, null));
      await Future<void>.delayed(Duration.zero);

      expect(c.document.toPlainText(), 'a\n');
      expect(lineAttributes(c, 0), isNull);
    });

    test('moving the caret first does not cancel it', () async {
      final c = controller();
      type(c, '- ');
      c.updateSelection(
        const TextSelection.collapsed(offset: 0),
        ChangeSource.local,
      );
      c.formatText(0, 0, Attribute.clone(Attribute.ul, null));
      await Future<void>.delayed(Duration.zero);

      expect(c.document.toPlainText(), '- \n');
    });

    test('on-screen keyboard deletion route (text edit, not a key)', () async {
      final c = controller(initial: 'Shopping\n');
      type(c, '- ');
      // An IME Backspace at the start of the line arrives as a text edit
      // deleting the line break before the caret.
      c.replaceText(8, 1, '', const TextSelection.collapsed(offset: 8));
      await Future<void>.delayed(Duration.zero);

      expect(c.document.toPlainText(), 'Shopping\n- \n');
      expect(lineAttributes(c, 1), isNull);
      expect(c.selection.baseOffset, 11);
    });
  });
}
