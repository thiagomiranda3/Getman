// TabsBloc state: all panels plus a derived view (tabs/activeIndex) of the
// active panel, recomputed on every emit so existing widgets keep reading
// state.tabs/state.activeIndex unchanged regardless of panel structure.
import 'package:equatable/equatable.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';

class TabsState extends Equatable {
  const TabsState({
    this.panels = const [],
    this.activePanelId = '',
    this.tabs = const [],
    this.activeIndex = 0,
    this.isLoading = false,
    this.splitLeftId,
    this.splitRightId,
  });

  /// All panels, in display order. Invariant: non-empty once loaded.
  final List<PanelEntity> panels;

  /// Id of the active panel (its tabs are surfaced as [tabs]/[activeIndex]).
  final String activePanelId;

  /// The ACTIVE panel's tabs — recomputed on every emit so existing widgets
  /// (and their buildWhen selectors) keep reading `state.tabs` unchanged.
  final List<HttpRequestTabEntity> tabs;

  /// Index of the active panel's active tab within [tabs].
  final int activeIndex;

  final bool isLoading;
  final String? splitLeftId;
  final String? splitRightId;
  bool get isSplit => splitRightId != null;

  PanelEntity? get activePanel => panels.byId(activePanelId);

  @override
  List<Object?> get props => [
    panels,
    activePanelId,
    tabs,
    activeIndex,
    isLoading,
    splitLeftId,
    splitRightId,
  ];

  TabsState copyWith({
    List<PanelEntity>? panels,
    String? activePanelId,
    List<HttpRequestTabEntity>? tabs,
    int? activeIndex,
    bool? isLoading,
    String? splitLeftId,
    String? splitRightId,
    bool clearSplit = false,
  }) {
    return TabsState(
      splitLeftId: clearSplit ? null : splitLeftId ?? this.splitLeftId,
      splitRightId: clearSplit ? null : splitRightId ?? this.splitRightId,
      panels: panels ?? this.panels,
      activePanelId: activePanelId ?? this.activePanelId,
      tabs: tabs ?? this.tabs,
      activeIndex: activeIndex ?? this.activeIndex,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}
