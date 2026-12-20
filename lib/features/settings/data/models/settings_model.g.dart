// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'settings_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class SettingsModelAdapter extends TypeAdapter<SettingsModel> {
  @override
  final typeId = 0;

  @override
  SettingsModel read(BinaryReader reader) {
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
        field19,
        field20,
        field21,
        field23,
        field24,
        field25,
        field26,
        field28,
        field29,
        field30,
        field31,
        field32;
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
        case 20:
          field20 = reader.read();
        case 21:
          field21 = reader.read();
        case 23:
          field23 = reader.read();
        case 24:
          field24 = reader.read();
        case 25:
          field25 = reader.read();
        case 26:
          field26 = reader.read();
        case 28:
          field28 = reader.read();
        case 29:
          field29 = reader.read();
        case 30:
          field30 = reader.read();
        case 31:
          field31 = reader.read();
        case 32:
          field32 = reader.read();
        default:
          reader.read();
      }
    }
    return SettingsModel(
      historyLimit: field0 == null ? 100 : (field0 as num).toInt(),
      saveResponseInHistory: field1 == null ? false : field1 as bool,
      alwaysPrettifyLargeResponses: field17 == null ? false : field17 as bool,
      isDarkMode: field2 == null ? false : field2 as bool,
      isCompactMode: field3 == null ? false : field3 as bool,
      isVerticalLayout: field4 == null ? false : field4 as bool,
      splitRatio: field5 == null ? 0.5 : (field5 as num).toDouble(),
      tabSplitRatio: field31 == null ? 0.5 : (field31 as num).toDouble(),
      sideMenuWidth: field6 == null ? 300.0 : (field6 as num).toDouble(),
      themeId: field7 == null ? 'classic' : field7 as String,
      activeEnvironmentId: field8 as String?,
      connectTimeoutMs: field9 == null ? 30000 : (field9 as num).toInt(),
      sendTimeoutMs: field10 == null ? 30000 : (field10 as num).toInt(),
      receiveTimeoutMs: field11 == null ? 60000 : (field11 as num).toInt(),
      followRedirects: field12 == null ? true : field12 as bool,
      maxRedirects: field18 == null ? 5 : (field18 as num).toInt(),
      verifySsl: field13 == null ? true : field13 as bool,
      proxyUrl: field14 as String?,
      clientCertificates: field32 == null
          ? []
          : (field32 as List).cast<String>(),
      clientCertPath: field19 as String?,
      clientKeyPath: field20 as String?,
      clientCertPassphrase: field21 as String?,
      workspacePath: field15 as String?,
      workspaceBookmark: field16 as String?,
      responseHistoryLimit: field23 == null ? 5 : (field23 as num).toInt(),
      saveLargeResponsesInHistory: field24 == null ? true : field24 as bool,
      checkForUpdatesOnStartup: field25 == null ? true : field25 as bool,
      skippedUpdateVersion: field26 as String?,
      gitUserName: field28 as String?,
      gitUserEmail: field29 as String?,
      languageCode: field30 as String?,
    );
  }

  @override
  void write(BinaryWriter writer, SettingsModel obj) {
    writer
      ..writeByte(31)
      ..writeByte(0)
      ..write(obj.historyLimit)
      ..writeByte(1)
      ..write(obj.saveResponseInHistory)
      ..writeByte(2)
      ..write(obj.isDarkMode)
      ..writeByte(3)
      ..write(obj.isCompactMode)
      ..writeByte(4)
      ..write(obj.isVerticalLayout)
      ..writeByte(5)
      ..write(obj.splitRatio)
      ..writeByte(6)
      ..write(obj.sideMenuWidth)
      ..writeByte(7)
      ..write(obj.themeId)
      ..writeByte(8)
      ..write(obj.activeEnvironmentId)
      ..writeByte(9)
      ..write(obj.connectTimeoutMs)
      ..writeByte(10)
      ..write(obj.sendTimeoutMs)
      ..writeByte(11)
      ..write(obj.receiveTimeoutMs)
      ..writeByte(12)
      ..write(obj.followRedirects)
      ..writeByte(13)
      ..write(obj.verifySsl)
      ..writeByte(14)
      ..write(obj.proxyUrl)
      ..writeByte(15)
      ..write(obj.workspacePath)
      ..writeByte(16)
      ..write(obj.workspaceBookmark)
      ..writeByte(17)
      ..write(obj.alwaysPrettifyLargeResponses)
      ..writeByte(18)
      ..write(obj.maxRedirects)
      ..writeByte(19)
      ..write(obj.clientCertPath)
      ..writeByte(20)
      ..write(obj.clientKeyPath)
      ..writeByte(21)
      ..write(obj.clientCertPassphrase)
      ..writeByte(23)
      ..write(obj.responseHistoryLimit)
      ..writeByte(24)
      ..write(obj.saveLargeResponsesInHistory)
      ..writeByte(25)
      ..write(obj.checkForUpdatesOnStartup)
      ..writeByte(26)
      ..write(obj.skippedUpdateVersion)
      ..writeByte(28)
      ..write(obj.gitUserName)
      ..writeByte(29)
      ..write(obj.gitUserEmail)
      ..writeByte(30)
      ..write(obj.languageCode)
      ..writeByte(31)
      ..write(obj.tabSplitRatio)
      ..writeByte(32)
      ..write(obj.clientCertificates);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SettingsModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
