import 'package:freezed_annotation/freezed_annotation.dart';

import '../utils/note_tags.dart';
import 'note_format.dart';

part 'note.freezed.dart';
part 'note.g.dart';

DateTime _dateFromJson(dynamic value) => DateTime.parse(value as String);
String _dateToJson(DateTime dt) => dt.toIso8601String();

DateTime? _dateFromJsonNullable(dynamic value) =>
    value == null ? null : DateTime.parse(value as String);
String? _dateToJsonNullable(DateTime? dt) => dt?.toIso8601String();

List<String> _tagsFromJson(dynamic value) => decodeTags(value);
String _tagsToJson(List<String> tags) => encodeTags(tags);

@freezed
abstract class Note with _$Note {
  const factory Note({
    required String id,
    @JsonKey(name: 'user_id') required String userId,
    @Default('') String title,
    @Default('') String content,
    @JsonKey(fromJson: NoteFormat.fromDb, toJson: NoteFormat.toDb)
    @Default(NoteFormat.rich)
    NoteFormat format,
    @JsonKey(fromJson: _tagsFromJson, toJson: _tagsToJson)
    @Default(<String>[])
    List<String> tags,
    @Default(false) bool pinned,
    @JsonKey(
      name: 'deleted_at',
      fromJson: _dateFromJsonNullable,
      toJson: _dateToJsonNullable,
    )
    @Default(null)
    DateTime? deletedAt,
    @JsonKey(name: 'created_at', fromJson: _dateFromJson, toJson: _dateToJson)
    required DateTime createdAt,
    @JsonKey(name: 'updated_at', fromJson: _dateFromJson, toJson: _dateToJson)
    required DateTime updatedAt,
    @JsonKey(name: 'sync_status') @Default('synced') String syncStatus,
    @JsonKey(
      name: 'last_synced_at',
      fromJson: _dateFromJsonNullable,
      toJson: _dateToJsonNullable,
    )
    @Default(null)
    DateTime? lastSyncedAt,
  }) = _Note;

  factory Note.fromJson(Map<String, dynamic> json) => _$NoteFromJson(json);
}
