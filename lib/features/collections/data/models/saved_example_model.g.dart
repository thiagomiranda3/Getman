// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'saved_example_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class SavedExampleModelAdapter extends TypeAdapter<SavedExampleModel> {
  @override
  final typeId = 10;

  @override
  SavedExampleModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    dynamic field0, field1, field2, field3;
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
        default:
          reader.read();
      }
    }
    return SavedExampleModel(
      name: field1 as String,
      capturedAtMs: (field2 as num).toInt(),
      config: field3 as HttpRequestConfig,
      id: field0 as String?,
    );
  }

  @override
  void write(BinaryWriter writer, SavedExampleModel obj) {
    writer
      ..writeByte(4)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.name)
      ..writeByte(2)
      ..write(obj.capturedAtMs)
      ..writeByte(3)
      ..write(obj.config);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SavedExampleModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
