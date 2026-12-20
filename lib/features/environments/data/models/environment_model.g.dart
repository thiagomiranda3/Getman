// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'environment_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class EnvironmentModelAdapter extends TypeAdapter<EnvironmentModel> {
  @override
  final typeId = 4;

  @override
  EnvironmentModel read(BinaryReader reader) {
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
    return EnvironmentModel(
      name: field1 as String,
      id: field0 as String?,
      variables: (field2 as Map?)?.cast<String, String>(),
      secretKeys: field3 == null ? [] : (field3 as List?)?.cast<String>(),
      restrictedJson: field4 as String?,
    );
  }

  @override
  void write(BinaryWriter writer, EnvironmentModel obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.name)
      ..writeByte(2)
      ..write(obj.variables)
      ..writeByte(3)
      ..write(obj.secretKeys)
      ..writeByte(4)
      ..write(obj.restrictedJson);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EnvironmentModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
