import 'package:freezed_annotation/freezed_annotation.dart';

import 'note_format.dart';

part 'note_version.freezed.dart';
part 'note_version.g.dart';

DateTime _dateFromJson(dynamic value) => DateTime.parse(value as String);
String _dateToJson(DateTime dt) => dt.toIso8601String();

/// An earlier title/content state of a note, from the server-only
/// `note_versions` table (fetched on demand, never synced locally).
@freezed
abstract class NoteVersion with _$NoteVersion {
  const factory NoteVersion({
    required String id,
    @JsonKey(name: 'note_id') required String noteId,
    @Default('') String title,
    @Default('') String content,
    @JsonKey(fromJson: NoteFormat.fromDb, toJson: NoteFormat.toDb)
    @Default(NoteFormat.rich)
    NoteFormat format,

    /// 'auto' (saved as the note was edited), 'restore' (saved just before a
    /// restore) or 'conversion' (the note just before its format changed).
    @Default('auto') String kind,

    /// When this text was last edited — the version's date shown to the user.
    @JsonKey(name: 'edited_at', fromJson: _dateFromJson, toJson: _dateToJson)
    required DateTime editedAt,
  }) = _NoteVersion;

  factory NoteVersion.fromJson(Map<String, dynamic> json) =>
      _$NoteVersionFromJson(json);
}
