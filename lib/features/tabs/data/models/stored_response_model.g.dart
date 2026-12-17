// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'stored_response_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class StoredResponseModelAdapter extends TypeAdapter<StoredResponseModel> {
  @override
  final typeId = 11;

  @override
  StoredResponseModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    dynamic field0, field1, field2, field3, field4, field5, field6;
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
        default:
          reader.read();
      }
    }
    return StoredResponseModel(
      id: field0 as String,
      statusCode: (field1 as num).toInt(),
      body: field2 as String,
      headers: (field3 as Map).cast<String, String>(),
      durationMs: (field4 as num).toInt(),
      capturedAt: (field5 as num).toInt(),
      timingUs: (field6 as List?)?.cast<int>(),
    );
  }

  @override
  void write(BinaryWriter writer, StoredResponseModel obj) {
    writer
      ..writeByte(7)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.statusCode)
      ..writeByte(2)
      ..write(obj.body)
      ..writeByte(3)
      ..write(obj.headers)
      ..writeByte(4)
      ..write(obj.durationMs)
      ..writeByte(5)
      ..write(obj.capturedAt)
      ..writeByte(6)
      ..write(obj.timingUs);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StoredResponseModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
