// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'request_tab_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class HttpRequestTabModelAdapter extends TypeAdapter<HttpRequestTabModel> {
  @override
  final typeId = 2;

  @override
  HttpRequestTabModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    dynamic field0,
        field1,
        field2,
        field3,
        field4,
        field5,
        field6,
        field7,
        field8,
        field9,
        field10,
        field11,
        field12;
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
        case 8:
          field8 = reader.read();
        case 9:
          field9 = reader.read();
        case 10:
          field10 = reader.read();
        case 11:
          field11 = reader.read();
        case 12:
          field12 = reader.read();
        default:
          reader.read();
      }
    }
    return HttpRequestTabModel(
      config: field0 as HttpRequestConfig,
      responseBody: field1 as String?,
      responseHeaders: (field2 as Map?)?.cast<String, String>(),
      statusCode: (field3 as num?)?.toInt(),
      durationMs: (field4 as num?)?.toInt(),
      isSending: field5 == null ? false : field5 as bool,
      isPinned: field10 == null ? false : field10 as bool,
      timingUs: (field11 as List?)?.cast<int>(),
      hasSampleBaseline: field12 == null ? false : field12 as bool,
      collectionNodeId: field6 as String?,
      collectionName: field7 as String?,
      tabId: field8 as String?,
      responseHistory: (field9 as List?)?.cast<StoredResponseModel>(),
    );
  }

  @override
  void write(BinaryWriter writer, HttpRequestTabModel obj) {
    writer
      ..writeByte(13)
      ..writeByte(0)
      ..write(obj.config)
      ..writeByte(1)
      ..write(obj.responseBody)
      ..writeByte(2)
      ..write(obj.responseHeaders)
      ..writeByte(3)
      ..write(obj.statusCode)
      ..writeByte(4)
      ..write(obj.durationMs)
      ..writeByte(5)
      ..write(obj.isSending)
      ..writeByte(6)
      ..write(obj.collectionNodeId)
      ..writeByte(7)
      ..write(obj.collectionName)
      ..writeByte(8)
      ..write(obj.tabId)
      ..writeByte(9)
      ..write(obj.responseHistory)
      ..writeByte(10)
      ..write(obj.isPinned)
      ..writeByte(11)
      ..write(obj.timingUs)
      ..writeByte(12)
      ..write(obj.hasSampleBaseline);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HttpRequestTabModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
