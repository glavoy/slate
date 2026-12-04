/// How a note's `content` is stored: a Quill Delta as JSON (rich text), or
/// raw Markdown source. Content and format always change together.
enum NoteFormat {
  rich('rich'),
  markdown('markdown');

  const NoteFormat(this.db);

  /// The value stored in the `format` column (local and Supabase).
  final String db;

  /// Unknown or missing values read as rich text, the original format.
  static NoteFormat fromDb(Object? value) =>
      value == 'markdown' ? NoteFormat.markdown : NoteFormat.rich;

  static String toDb(NoteFormat format) => format.db;

  NoteFormat get other =>
      this == NoteFormat.rich ? NoteFormat.markdown : NoteFormat.rich;
}

/// Which side of a Markdown note's Write / Preview switch is showing.
enum NoteView { write, preview }

/// True for a note body with nothing in it, in either format (an empty
/// Quill document serializes to a lone newline).
bool isBlankNoteContent(String content) =>
    content.trim().isEmpty || content == '[{"insert":"\\n"}]';
