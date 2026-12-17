// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'multipart_field_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class MultipartFieldModelAdapter extends TypeAdapter<MultipartFieldModel> {
  @override
  final typeId = 5;

  @override
  MultipartFieldModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    dynamic field0, field1, field2, field3, field4;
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
        default:
          reader.read();
      }
    }
    return MultipartFieldModel(
      name: field0 as String,
      value: field1 == null ? '' : field1 as String,
      isFile: field2 == null ? false : field2 as bool,
      filePath: field3 as String?,
      contentType: field4 as String?,
    );
  }

  @override
  void write(BinaryWriter writer, MultipartFieldModel obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.name)
      ..writeByte(1)
      ..write(obj.value)
      ..writeByte(2)
      ..write(obj.isFile)
      ..writeByte(3)
      ..write(obj.filePath)
      ..writeByte(4)
      ..write(obj.contentType);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MultipartFieldModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
