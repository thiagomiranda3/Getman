// Hive model for a tab-panel "workspace" (box: 'panels', typeId 12). Stores
// only ordered tabIds + activeTabId; tab entities themselves stay in the
// 'tabs' box. toEntity() rebuilds by mapping ids through a tabsById lookup,
// dropping ids with no live tab (so a panel may rebuild empty).
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:hive_ce/hive.dart';
import 'package:uuid/uuid.dart';

part 'panel_model.g.dart';

@HiveType(typeId: 12)
class PanelModel extends HiveObject {
  new({
    required this.name,
    required this.orderedTabIds,
    required this.activeTabId,
    String? id,
  }) : id = id ?? const Uuid().v4();

  factory fromEntity(PanelEntity entity) => PanelModel(
    id: entity.id,
    name: entity.name,
    orderedTabIds: entity.tabs.map((t) => t.tabId).toList(),
    activeTabId: entity.activeTabId,
  );

  @HiveField(0)
  String id;

  @HiveField(1)
  String name;

  @HiveField(2)
  List<String> orderedTabIds;

  @HiveField(3)
  String activeTabId;

  /// Rebuilds the entity by mapping [orderedTabIds] through [tabsById].
  /// Ids with no live tab are skipped; the panel may rebuild empty (the bloc
  /// no longer re-seeds — an empty panel shows the "NO OPEN TABS" placeholder).
  PanelEntity toEntity(Map<String, HttpRequestTabEntity> tabsById) {
    final tabs = <HttpRequestTabEntity>[];
    for (final id in orderedTabIds) {
      final tab = tabsById[id];
      if (tab != null) tabs.add(tab);
    }
    return PanelEntity(
      id: id,
      name: name,
      tabs: tabs,
      activeTabId:
          tabs.byId(activeTabId)?.tabId ?? tabs.firstOrNull?.tabId ?? '',
    );
  }
}
