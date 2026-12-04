import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slate/utils/markdown_conversion.dart';

List<Map<String, dynamic>> ops(String markdown) =>
    markdownToDelta(markdown).toJson().cast<Map<String, dynamic>>();

String roundTrip(String markdown) => documentToMarkdown(
  Document.fromDelta(markdownToDelta(markdown)),
  forConversion: true,
);

void main() {
  group('markdownToDelta', () {
    test('empty source is an empty document', () {
      expect(ops(''), [
        {'insert': '\n'},
      ]);
    });

    test('headings and inline styles', () {
      final result = ops('# Title\n\nSome **bold**, *it*, ~~gone~~ and `x`.');
      expect(result, [
        {'insert': 'Title'},
        {
          'insert': '\n',
          'attributes': {'header': 1},
        },
        {'insert': '\nSome '},
        {
          'insert': 'bold',
          'attributes': {'bold': true},
        },
        {'insert': ', '},
        {
          'insert': 'it',
          'attributes': {'italic': true},
        },
        {'insert': ', '},
        {
          'insert': 'gone',
          'attributes': {'strike': true},
        },
        {'insert': ' and '},
        {
          'insert': 'x',
          'attributes': {'code': true},
        },
        {'insert': '.\n'},
      ]);
    });

    test('links', () {
      expect(ops('[site](https://example.com)').first, {
        'insert': 'site',
        'attributes': {'link': 'https://example.com'},
      });
    });

    test('nested, ordered and task lists', () {
      final doc = Document.fromDelta(
        markdownToDelta('- a\n    - b\n1. one\n\n- [x] done\n- [ ] todo'),
      );
      final lines = doc.toDelta().toJson().where(
        (op) => (op['insert'] as String).contains('\n'),
      );
      final attrs = lines.map((op) => op['attributes']).toList();
      expect(
        attrs,
        containsAllInOrder([
          {'list': 'bullet'},
          {'list': 'bullet', 'indent': 1},
          {'list': 'ordered'},
          {'list': 'checked'},
          {'list': 'unchecked'},
        ]),
      );
    });

    test('quotes and fenced code', () {
      final result = ops('> quoted\n\n```\nline 1\nline 2\n```');
      expect(
        result,
        containsAllInOrder([
          {
            'insert': '\n',
            'attributes': {'blockquote': true},
          },
          {'insert': '\nline 1'},
          {
            'insert': '\n',
            'attributes': {'code-block': true},
          },
          {'insert': 'line 2'},
          {
            'insert': '\n',
            'attributes': {'code-block': true},
          },
        ]),
      );
    });

    test('tables, images and HTML stay literal', () {
      const table = '| a | b |\n|---|---|\n| 1 | 2 |';
      final text = Document.fromDelta(
        markdownToDelta('$table\n\n![cat](cat.png)\n\n<div>hi</div>'),
      ).toPlainText();
      expect(text, contains(table));
      expect(text, contains('![cat](cat.png)'));
      expect(text, contains('<div>hi</div>'));
    });

    test('a table inside a fenced code block is left alone', () {
      final result = ops('```\n| a | b |\n|---|---|\n```');
      expect(
        result.where((op) => op['attributes']?['code-block'] == true).length,
        2,
      );
    });

    test('Markdown that happens to be JSON is kept as text', () {
      const json = '[{"insert":"hello\\n"}]';
      expect(
        Document.fromDelta(markdownToDelta(json)).toPlainText(),
        contains('[{"insert":"hello\\n"}]'),
      );
    });
  });

  group('round trip (Markdown → rich → Markdown)', () {
    for (final source in [
      '# Heading\n',
      '## Sub\n\nParagraph with **bold** and *italic*.\n',
      '- one\n- two\n    - nested\n',
      '1. first\n2. second\n',
      '- [x] done\n- [ ] todo\n',
      '> a quote\n',
      '```\ncode line\n  indented\n```\n',
      'A [link](https://example.com) here.\n',
      '| a | b |\n|---|---|\n| 1 | 2 |\n',
      'Before\n\n| a_b | c |\n|:--|--:|\n| x | y |\n\nAfter\n',
      '![cat](cat.png)\n',
      '<div>hi</div>\n',
    ]) {
      test(source.split('\n').first, () {
        expect(roundTrip(source), source);
      });
    }
  });

  group('documentToMarkdown forConversion', () {
    test('drops underline instead of writing HTML', () {
      final doc = Document.fromJson([
        {
          'insert': 'under',
          'attributes': {'underline': true},
        },
        {'insert': '\n'},
      ]);
      expect(documentToMarkdown(doc), '<u>under</u>\n');
      expect(documentToMarkdown(doc, forConversion: true), 'under\n');
    });
  });

  group('markdownToPlainText', () {
    test('strips syntax', () {
      final text = markdownToPlainText('# Title\n\n- **item** [link](x)');
      expect(text, contains('Title'));
      expect(text, contains('item link'));
      expect(text, isNot(contains('#')));
      expect(text, isNot(contains('**')));
    });

    test('empty source', () => expect(markdownToPlainText('  '), ''));
  });
}
