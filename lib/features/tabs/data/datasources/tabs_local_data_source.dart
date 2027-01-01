// Hive-backed persistence for request tabs (box: HiveBoxes.tabs) and panels
// (box: HiveBoxes.panels), plus tab/panel order + active-panel id in the
// tabsMeta box. One-time migration from legacy int-keyed tabs to tabId keys,
// preserving insertion order as the initial tab order.
import 'package:getman/core/error/exceptions.dart';
import 'package:getman/core/storage/hive_boxes.dart';
import 'package:getman/core/storage/vault_boxes.dart';
import 'package:getman/features/tabs/data/models/panel_model.dart';
import 'package:getman/features/tabs/data/models/request_tab_model.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';

abstract class TabsLocalDataSource {
  Future<List<HttpRequestTabModel>> getTabs();
  Future<void> saveTabs(List<HttpRequestTabModel> tabs);
  Future<void> putTab(HttpRequestTabModel tab);
  Future<void> deleteTabs(Iterable<String> tabIds);
  Future<void> saveOrder(List<String> orderedTabIds);
  Future<List<PanelModel>> getPanels();
  Future<String?> getActivePanelId();
  Future<void> putPanel(PanelModel panel);
  Future<void> putPanels(List<PanelModel> panels);
  Future<void> deletePanels(Iterable<String> panelIds);
  Future<void> savePanelMeta(List<String> panelOrder, String activePanelId);
}

class TabsLocalDataSourceImpl implements TabsLocalDataSource {
  /// Key inside the meta box holding the ordered list of tabIds.
  static const String orderKey = 'order';

  Box<HttpRequestTabModel> _box() =>
      Hive.box<HttpRequestTabModel>(HiveBoxes.tabs);
  Box<dynamic> _metaBox() => localBox(HiveBoxes.tabsMeta);

  @override
  Future<List<HttpRequestTabModel>> getTabs() async {
    try {
      final box = _box();
      await _migrateLegacyIntKeysIfNeeded(box);

      // Reconcile the stored order with the box contents: drop ids that no
      // longer exist, append entries the order list doesn't know about.
      final stored = _metaBox().get(orderKey);
      final order = stored is List ? stored.cast<String>() : const <String>[];
      final byId = {for (final m in box.values) m.tabId: m};

      final result = <HttpRequestTabModel>[];
      for (final id in order) {
        final model = byId.remove(id);
        if (model != null) result.add(model);
      }
      result.addAll(byId.values);
      return result;
    } catch (e) {
      throw PersistenceException('Failed to read tabs', cause: e);
    }
  }

  /// One-time migration from the legacy auto-increment layout: int keys
  /// iterate in insertion order, which *was* the tab order, so capture it
  /// before re-keying every entry by tabId.
  Future<void> _migrateLegacyIntKeysIfNeeded(
    Box<HttpRequestTabModel> box,
  ) async {
    if (!box.keys.any((k) => k is int)) return;
    final models = box.values.toList();
    await box.clear();
    await box.putAll({for (final m in models) m.tabId: m});
    await _metaBox().put(orderKey, models.map((m) => m.tabId).toList());
  }

  @override
  Future<void> saveTabs(List<HttpRequestTabModel> tabs) async {
    try {
      final box = _box();
      await box.clear();
      await box.putAll({for (final t in tabs) t.tabId: t});
      await _metaBox().put(orderKey, tabs.map((t) => t.tabId).toList());
    } catch (e) {
      throw PersistenceException('Failed to save tabs', cause: e);
    }
  }

  @override
  Future<void> putTab(HttpRequestTabModel tab) async {
    try {
      await _box().put(tab.tabId, tab);
    } catch (e) {
      throw PersistenceException('Failed to save tab', cause: e);
    }
  }

  @override
  Future<void> deleteTabs(Iterable<String> tabIds) async {
    try {
      await _box().deleteAll(tabIds);
    } catch (e) {
      throw PersistenceException('Failed to delete tabs', cause: e);
    }
  }

  @override
  Future<void> saveOrder(List<String> orderedTabIds) async {
    try {
      await _metaBox().put(orderKey, orderedTabIds);
    } catch (e) {
      throw PersistenceException('Failed to save tab order', cause: e);
    }
  }

  static const String panelOrderKey = 'panelOrder';
  static const String activePanelKey = 'activePanelId';

  Box<PanelModel> _panelsBox() => Hive.box<PanelModel>(HiveBoxes.panels);

  @override
  Future<List<PanelModel>> getPanels() async {
    try {
      final box = _panelsBox();
      final stored = _metaBox().get(panelOrderKey);
      final order = stored is List ? stored.cast<String>() : const <String>[];
      final byId = {for (final p in box.values) p.id: p};
      final result = <PanelModel>[];
      for (final id in order) {
        final p = byId.remove(id);
        if (p != null) result.add(p);
      }
      result.addAll(byId.values);
      return result;
    } catch (e) {
      throw PersistenceException('Failed to read panels', cause: e);
    }
  }

  @override
  Future<String?> getActivePanelId() async {
    try {
      final v = _metaBox().get(activePanelKey);
      return v is String ? v : null;
    } catch (e) {
      throw PersistenceException('Failed to read active panel id', cause: e);
    }
  }

  @override
  Future<void> putPanel(PanelModel panel) => putPanels([panel]);

  @override
  Future<void> putPanels(List<PanelModel> panels) async {
    try {
      final box = _panelsBox();
      final writes = {for (final panel in panels) panel.id: panel};
      // putAll rolls back a rejected batch. A process interrupted mid-append
      // can still leave complete earlier frames on disk, so destinations
      // precede sources. Opposing moves in one retry may form a cycle.
      final finish = <String, PanelModel>{};
      if (panels.length > 1) {
        final later = <String>{};
        for (final panel in panels.reversed) {
          final old = box.get(panel.id);
          final keep = old?.orderedTabIds.where(later.contains).toList();
          if (keep != null && keep.isNotEmpty) {
            // Retain outgoing ids until their later destinations are durable.
            writes[panel.id] = PanelModel(
              id: panel.id,
              name: panel.name,
              activeTabId: panel.activeTabId,
              orderedTabIds: [...panel.orderedTabIds, ...keep],
            );
            finish[panel.id] = panel;
          }
          later.addAll(panel.orderedTabIds);
        }
      }
      await box.putAll(writes);
      if (finish.isNotEmpty) await box.putAll(finish);
    } catch (e) {
      throw PersistenceException('Failed to save panel', cause: e);
    }
  }

  @override
  Future<void> deletePanels(Iterable<String> panelIds) async {
    try {
      await _panelsBox().deleteAll(panelIds);
    } catch (e) {
      throw PersistenceException('Failed to delete panels', cause: e);
    }
  }

  @override
  Future<void> savePanelMeta(
    List<String> panelOrder,
    String activePanelId,
  ) async {
    try {
      await _metaBox().put(panelOrderKey, panelOrder);
      await _metaBox().put(activePanelKey, activePanelId);
    } catch (e) {
      throw PersistenceException('Failed to save panel meta', cause: e);
    }
  }
}
