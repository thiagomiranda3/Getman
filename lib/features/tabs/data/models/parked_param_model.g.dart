// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'parked_param_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class ParkedParamModelAdapter extends TypeAdapter<ParkedParamModel> {
  @override
  final typeId = 13;

  @override
  ParkedParamModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    dynamic field0, field1, field2;
    for (var i = 0; i < numOfFields; i++) {
      switch (reader.readByte()) {
        case 0:
          field0 = reader.read();
        case 1:
          field1 = reader.read();
        case 2:
          field2 = reader.read();
        default:
          reader.read();
      }
    }
    return ParkedParamModel(
      key: field0 as String,
      value: field1 == null ? '' : field1 as String,
      rowIndex: field2 == null ? 0 : (field2 as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, ParkedParamModel obj) {
    writer
      ..writeByte(3)
      ..writeByte(0)
      ..write(obj.key)
      ..writeByte(1)
      ..write(obj.value)
      ..writeByte(2)
      ..write(obj.rowIndex);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ParkedParamModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
