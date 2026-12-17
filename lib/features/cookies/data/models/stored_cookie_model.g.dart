// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'stored_cookie_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class StoredCookieModelAdapter extends TypeAdapter<StoredCookieModel> {
  @override
  final typeId = 6;

  @override
  StoredCookieModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    dynamic field0, field1, field2, field3, field4, field5, field6, field7;
    for (var i = 0; i < numOfFields; i++) {
      switch (reader.readByte()) {
        case 0:
          field0 = reader.read();
        case 1:
          field1 = reader.read();
        case 2:
          field2 = reader.read();
        case 3:
          field3 = reader.read();
        case 4:
          field4 = reader.read();
        case 5:
          field5 = reader.read();
        case 6:
          field6 = reader.read();
        case 7:
          field7 = reader.read();
        default:
          reader.read();
      }
    }
    return StoredCookieModel(
      name: field0 as String,
      value: field1 as String,
      domain: field2 as String,
      path: field3 == null ? '/' : field3 as String,
      secure: field4 == null ? false : field4 as bool,
      httpOnly: field5 == null ? false : field5 as bool,
      expiresEpochMs: (field6 as num?)?.toInt(),
      hostOnly: field7 == null ? false : field7 as bool,
    );
  }

  @override
  void write(BinaryWriter writer, StoredCookieModel obj) {
    writer
      ..writeByte(8)
      ..writeByte(0)
      ..write(obj.name)
      ..writeByte(1)
      ..write(obj.value)
      ..writeByte(2)
      ..write(obj.domain)
      ..writeByte(3)
      ..write(obj.path)
      ..writeByte(4)
      ..write(obj.secure)
      ..writeByte(5)
      ..write(obj.httpOnly)
      ..writeByte(6)
      ..write(obj.expiresEpochMs)
      ..writeByte(7)
      ..write(obj.hostOnly);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StoredCookieModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
