// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'collection_node_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class CollectionNodeAdapter extends TypeAdapter<CollectionNode> {
  @override
  final typeId = 3;

  @override
  CollectionNode read(BinaryReader reader) {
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
        field11;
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
        default:
          reader.read();
      }
    }
    return CollectionNode(
      name: field1 as String,
      id: field0 as String?,
      isFolder: field2 == null ? true : field2 as bool,
      children: (field3 as List?)?.cast<CollectionNode>(),
      config: field4 as HttpRequestConfig?,
      isFavorite: field5 == null ? false : field5 as bool,
      description: field6 as String?,
      examples: (field7 as List?)?.cast<SavedExampleModel>(),
      variables: (field8 as Map?)?.cast<String, String>(),
      secretKeys: (field9 as List?)?.cast<String>(),
      defaultsJson: field10 as String?,
      sharedTags: (field11 as List?)?.cast<String>(),
    );
  }

  @override
  void write(BinaryWriter writer, CollectionNode obj) {
    writer
      ..writeByte(12)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.name)
      ..writeByte(2)
      ..write(obj.isFolder)
      ..writeByte(3)
      ..write(obj.children)
      ..writeByte(4)
      ..write(obj.config)
      ..writeByte(5)
      ..write(obj.isFavorite)
      ..writeByte(6)
      ..write(obj.description)
      ..writeByte(7)
      ..write(obj.examples)
      ..writeByte(8)
      ..write(obj.variables)
      ..writeByte(9)
      ..write(obj.secretKeys)
      ..writeByte(10)
      ..write(obj.defaultsJson)
      ..writeByte(11)
      ..write(obj.sharedTags);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CollectionNodeAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
