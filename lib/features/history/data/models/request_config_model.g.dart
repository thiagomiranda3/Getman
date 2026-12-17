// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'request_config_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class HttpRequestConfigAdapter extends TypeAdapter<HttpRequestConfig> {
  @override
  final typeId = 1;

  @override
  HttpRequestConfig read(BinaryReader reader) {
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
        field12,
        field13,
        field14,
        field15,
        field16,
        field17,
        field18,
        field19;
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
        case 13:
          field13 = reader.read();
        case 14:
          field14 = reader.read();
        case 15:
          field15 = reader.read();
        case 16:
          field16 = reader.read();
        case 17:
          field17 = reader.read();
        case 18:
          field18 = reader.read();
        case 19:
          field19 = reader.read();
        default:
          reader.read();
      }
    }
    return HttpRequestConfig(
      id: field0 as String?,
      method: field1 == null ? 'GET' : field1 as String,
      url: field2 == null ? '' : field2 as String,
      headers: (field3 as Map?)?.cast<String, String>(),
      params: (field4 as Map?)?.cast<String, String>(),
      body: field5 == null ? '' : field5 as String,
      auth: (field6 as Map?)?.cast<String, String>(),
      bodyType: field11 == null ? 'raw' : field11 as String,
      formFields: (field12 as List?)?.cast<MultipartFieldModel>(),
      bodyFilePath: field13 as String?,
      graphqlVariables: field15 == null ? '' : field15 as String,
      kind: field14 == null ? 0 : (field14 as num).toInt(),
      responseBody: field7 as String?,
      responseHeaders: (field8 as Map?)?.cast<String, String>(),
      statusCode: (field9 as num?)?.toInt(),
      durationMs: (field10 as num?)?.toInt(),
      sentAt: field18 as DateTime?,
      disabledParams: field16 == null
          ? []
          : (field16 as List?)?.cast<ParkedParamModel>(),
      disabledHeaderKeys: field17 == null
          ? []
          : (field17 as List?)?.cast<String>(),
      scripts: (field19 as Map?)?.cast<String, dynamic>(),
    );
  }

  @override
  void write(BinaryWriter writer, HttpRequestConfig obj) {
    writer
      ..writeByte(20)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.method)
      ..writeByte(2)
      ..write(obj.url)
      ..writeByte(3)
      ..write(obj.headers)
      ..writeByte(4)
      ..write(obj.params)
      ..writeByte(5)
      ..write(obj.body)
      ..writeByte(6)
      ..write(obj.auth)
      ..writeByte(7)
      ..write(obj.responseBody)
      ..writeByte(8)
      ..write(obj.responseHeaders)
      ..writeByte(9)
      ..write(obj.statusCode)
      ..writeByte(10)
      ..write(obj.durationMs)
      ..writeByte(11)
      ..write(obj.bodyType)
      ..writeByte(12)
      ..write(obj.formFields)
      ..writeByte(13)
      ..write(obj.bodyFilePath)
      ..writeByte(14)
      ..write(obj.kind)
      ..writeByte(15)
      ..write(obj.graphqlVariables)
      ..writeByte(16)
      ..write(obj.disabledParams)
      ..writeByte(17)
      ..write(obj.disabledHeaderKeys)
      ..writeByte(18)
      ..write(obj.sentAt)
      ..writeByte(19)
      ..write(obj.scripts);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HttpRequestConfigAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
