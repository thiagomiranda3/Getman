// Composes tab/panel persistence with HTTP request assembly and sending.
// Production injects worker persistence; tests can inject a local data source.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:getman/core/domain/entities/auth_config.dart';
import 'package:getman/core/domain/entities/request_config_entity.dart';
import 'package:getman/core/error/exceptions.dart';
import 'package:getman/core/error/failures.dart';
import 'package:getman/core/network/http_response.dart';
import 'package:getman/core/network/network_service.dart';
import 'package:getman/core/network/request_inspection.dart';
import 'package:getman/core/utils/environment_resolver.dart';
import 'package:getman/core/utils/header_utils.dart';
import 'package:getman/core/utils/http_url.dart';
import 'package:getman/core/utils/url_query_utils.dart';
import 'package:getman/features/tabs/data/datasources/tabs_local_data_source.dart';
import 'package:getman/features/tabs/data/repositories/hive_tabs_persistence.dart';
import 'package:getman/features/tabs/data/request_serializer.dart';
import 'package:getman/features/tabs/domain/entities/panel_entity.dart';
import 'package:getman/features/tabs/domain/entities/request_tab_entity.dart';
import 'package:getman/features/tabs/domain/logic/request_edits.dart'
    show requestStrings;
import 'package:getman/features/tabs/domain/repositories/oauth2_repository.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_persistence.dart';
import 'package:getman/features/tabs/domain/repositories/tabs_repository.dart';
import 'package:getman/features/tabs/domain/usecases/acquire_oauth2_token.dart';

class TabsRepositoryImpl implements TabsRepository {
  new({
    required this.networkService,
    this.oauth,
    TabsLocalDataSource? localDataSource,
    TabsPersistence? persistence,
  }) : assert(
         localDataSource != null || persistence != null,
         'Provide localDataSource or persistence',
       ),
       persistence = persistence ?? HiveTabsPersistence(localDataSource!);
  final TabsPersistence persistence;
  final NetworkService networkService;
  final OAuth2Repository? oauth;

  @override
  Future<List<HttpRequestTabEntity>> getTabs() => persistence.getTabs();
  @override
  Future<void> saveTabs(List<HttpRequestTabEntity> tabs) =>
      persistence.saveTabs(tabs);
  @override
  Future<void> putTab(HttpRequestTabEntity tab) => persistence.putTab(tab);
  @override
  Future<void> deleteTabs(List<String> ids) => persistence.deleteTabs(ids);
  @override
  Future<void> saveTabOrder(List<String> ids) => persistence.saveTabOrder(ids);
  @override
  Future<List<PanelEntity>> getPanels() => persistence.getPanels();
  @override
  Future<String?> getActivePanelId() => persistence.getActivePanelId();
  @override
  Future<void> putPanel(PanelEntity panel) => persistence.putPanel(panel);
  @override
  Future<void> putPanels(List<PanelEntity> panels) =>
      persistence.putPanels(panels);
  @override
  Future<void> deletePanels(List<String> ids) => persistence.deletePanels(ids);
  @override
  Future<void> savePanelMeta(List<String> order, String activeId) =>
      persistence.savePanelMeta(order, activeId);

  @override
  Future<HttpResponseEntity> sendRequest(
    HttpRequestConfigEntity config, {
    Map<String, String> envVars = const {},
    NetworkCancelHandle? cancelHandle,
  }) async {
    void checkActive() {
      if (cancelHandle?.isCancelled ?? false) {
        throw NetworkFailure.fromType(NetworkFailureType.cancelled);
      }
    }

    checkActive();
    // Web compute runs on the UI thread. Keep one snapshot for URL, headers
    // and body and let queued input cancel large expansions before starting.
    final variables = kIsWeb && envVars.isNotEmpty ? Map.of(envVars) : envVars;
    if (kIsWeb &&
        EnvironmentResolver.reachesTextBudget(
          requestStrings(config, active: true),
          variables,
          limit: 64 * 1024,
        )) {
      await Future<void>.delayed(Duration.zero);
      checkActive();
    }

    // Wire-level trim only — the stored config text stays untouched. A pasted
    // trailing space would ship as %20 (silent 404) and a LEADING space makes
    // Uri.parse throw an opaque FormatException inside Dio.
    final parts = UrlQueryUtils.parse(config.url.trim());
    final resolvedBase = withHttpScheme(
      EnvironmentResolver.resolve(parts.base, variables),
    );

    // Duplicate keys ride through as list values — Dio (with ListFormat.multi)
    // serializes `[1, 2]` as `?key=1&key=2`. Param KEYS resolve too, matching
    // code-gen (which resolves the whole URL) and the urlencoded/multipart
    // form-field names — otherwise `{{k}}=1` ships as %7B%7Bk%7D%7D=1 even
    // when `k` is defined. Header keys stay unresolved by design (the
    // unresolved-vars chip flags those; see environments-and-chaining.md).
    final queryMap = <String, List<String>>{};
    for (final p in parts.params) {
      queryMap
          .putIfAbsent(
            EnvironmentResolver.resolve(p.key, variables),
            () => <String>[],
          )
          .add(EnvironmentResolver.resolve(p.value, variables));
    }

    // Mutable copy: resolveMap can return the original (const) map verbatim
    // when there are no variables, which auth injection must not mutate.
    // enabledHeaders drops user-disabled rows (B1) before anything else sees
    // the map — including injectAuth's skip-if-set check.
    final headers = Map<String, String>.of(
      EnvironmentResolver.resolveMap(config.enabledHeaders, variables),
    );
    final auth = config.authConfig;
    if (auth.type == AuthType.oauth2) {
      if (!HeaderUtils.hasHeader(headers, 'authorization')) {
        final repository = oauth;
        if (repository == null) {
          throw NetworkFailure.fromType(NetworkFailureType.oauth);
        }
        final token = await AcquireOAuth2Token(repository)(
          config,
          variables,
          cancelHandle: cancelHandle,
          resolvedUrl: resolvedBase,
        );
        checkActive();
        headers['Authorization'] = 'Bearer $token';
      }
    } else {
      RequestSerializer.injectAuth(
        auth: auth,
        headers: headers,
        query: queryMap,
        envVars: variables,
      );
    }

    final dynamic data;
    try {
      data = await RequestSerializer.buildBody(
        config: config,
        headers: headers,
        envVars: variables,
      );
    } on FileBodyException {
      checkActive();
      // Paths and parser input can both contain private request values.
      throw NetworkFailure.fromType(NetworkFailureType.fileRead, statusCode: 0);
    } on GraphqlVariablesException {
      checkActive();
      throw NetworkFailure.fromType(
        NetworkFailureType.graphqlVariables,
        statusCode: 0,
      );
    }

    // A cancellation can arrive while a native worker prepares the body.
    checkActive();
    if (cancelHandle != null && !cancelHandle.transientInput) {
      cancelHandle.inspection = RequestInspection(
        apiKey: EnvironmentResolver.resolve(auth.apiKeyName, variables),
        oauth: auth.type == AuthType.oauth2,
      );
    }
    return await networkService.request(
      url: resolvedBase,
      method: config.method,
      queryParameters: queryMap,
      data: data,
      headers: headers,
      cancelHandle: cancelHandle,
    );
  }
}
