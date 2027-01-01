# Getman Code Map

Start here to find anything. This is the master "where is X?" index for the
whole `lib/` tree.

Three sections:

- **[Directory map](#directory-map)** — every `lib/` directory with a one-line
  purpose (and 2-4 key files for the big ones).
- **[Where is…?](#where-is-concept-lookup)** — an alphabetical concept → file
  lookup.
- **[Cross-cutting flows](#cross-cutting-flows)** — nine end-to-end chains that
  span features.

Format note: every directory path is written as a literal string
(`lib/<path>`). The coverage test in `test/docs/codemap_coverage_test.dart`
requires every `lib/` directory that contains hand-written Dart files to appear
below verbatim, so a new feature can't silently escape the map. Each `.dart`
file also opens with a `//` header describing it — read the file's own header
for detail beyond the one-liners here.

Architecture at a glance: feature-first + clean architecture. Each feature is
`domain/` (pure Dart entities + abstract repositories + use cases), `data/`
(Hive models + data sources + repository impls), `presentation/` (BLoC +
widgets + screens). Shared cross-feature code lives under `lib/core/`. See
`CLAUDE.md` for the mandates.

---

## Directory map

### Root & core

| Path | Purpose | Key files |
|---|---|---|
| `lib` | App entry point. | `main.dart` (DI boot, MultiBlocProvider, global `Shortcuts` map, `MaterialApp.router`) |
| `lib/l10n` | English, Portuguese and Spanish ARB catalogs, system locale matching and English fallback. | `l10n.dart`, `app_en.arb`, `app_pt.arb`, `app_es.arb` |
| `lib/l10n/generated` | Flutter-generated delegates and typed messages. | `app_localizations.dart` |
| `lib/core/di` | GetIt bootstrap. | `injection_container.dart` (settings-only boot, then storage worker and DI alongside the first frame) |
| `lib/core/domain` | Cross-feature pure-domain helpers. | `auth_application.dart`, `persistence_limits.dart` |
| `lib/core/domain/entities` | Shared entities used by >1 feature. | `request_config_entity.dart`, `auth_config.dart`, `body_type.dart`, `multipart_field_entity.dart` |
| `lib/core/error` | Failure / Exception hierarchy. | `failures.dart`, `exceptions.dart`, `guard.dart` |
| `lib/core/git` | Abstract `git`/`gh` CLI gateways (+ io/stub impls). | `git_service.dart`, `git_service_io.dart`, `gh_service.dart`, `gh_output_parser.dart` |
| `lib/core/navigation` | Router + keyboard intents + shortcut labels. | `app_router.dart`, `intents.dart`, `url_focus_registry.dart`, `shortcut_catalog.dart`, `app_messenger.dart` (root ScaffoldMessenger key for coordinators above MaterialApp) |
| `lib/core/network` | Dio client, cookies, realtime, MCP transport. | `network_service.dart`, `redirect_chain.dart`, `response_reader.dart`, `inspect_hop.dart`, `realtime_service.dart`, `mcp_service.dart`, `cookie_interceptor.dart`, `web_socket_connector.dart` (io/stub: WS handshake headers on desktop), `auto_generated_headers.dart` (what the client adds at send), `default_user_agent.dart` (io/stub) |
| `lib/core/processing` | Shared document tasks via Rust desktop FFI or WebAssembly Worker, with Dart fallback. | `engine.dart`, `engine_io.dart`, `engine_web.dart`, `unicode_find.dart` |
| `lib/core/storage` | Persistent native storage owner and repository RPC; local web fallback. | `storage_connection.dart` (+ io/stub), `storage_backend.dart` (feature stores), `background_repositories.dart` (UI proxies), `hive_adapters.dart`, `hive_boxes.dart`, `hive_helpers.dart` |
| `lib/core/theme` | Theme registry + responsive tiers. | `theme_registry.dart`, `theme_ids.dart`, `responsive.dart`, `app_theme.dart` |
| `lib/core/theme/extensions` | The 8 `ThemeExtension`s + `context.app*` accessors. | `app_palette.dart`, `app_components.dart`, `component_parts.dart`, `app_theme_access.dart`, `app_layout.dart` |
| `lib/core/theme/motion` | Background clock, interaction pauses, reduced motion and window focus. | `ambient_motion.dart`, `motion_state.dart`, `ambient_signals.dart`, `workspace_pulse_controller.dart`, `theme_switch_transition.dart` |
| `lib/core/theme/themes/auris` | AURIS "sci-fi HUD" theme (composes `auris` pub kit). | `auris_theme.dart`, `auris_components.dart`, `auris_ambient.dart` |
| `lib/core/theme/themes/brutalist` | Brutalist ink-press theme. | `brutalist_theme.dart`, `brutalist_components.dart`, `brutalist_palette.dart` |
| `lib/core/theme/themes/axiom` | AXIOM 3D. Projected icosahedron, beveled panels, perspective menus and pointer parallax. | `axiom_theme.dart`, `axiom_block.dart`, `axiom_rotor.dart`, `axiom_scene.dart`, `axiom_motion.dart` |
| `lib/core/theme/themes/circuit_board` | CIRCUIT BOARD. Copper PCB traces with traveling pulses, solder pads and chips. | `circuit_board_theme.dart` |
| `lib/core/theme/themes/classic` | Classic calm/native default theme. | `classic_theme.dart`, `classic_palette.dart`, `classic_decorations.dart` |
| `lib/core/theme/themes/dracula` | Dracula neon dev-console theme. | `dracula_theme.dart`, `dracula_components.dart`, `dracula_palette.dart` |
| `lib/core/theme/themes/editorial` | Editorial print-magazine theme. | `editorial_theme.dart`, `editorial_components.dart`, `editorial_palette.dart` |
| `lib/core/theme/themes/glass` | [Liquid Glass](architecture/theming.md#liquid-glass). Floating navigation, optical shader and solid editors. | `glass_theme.dart`, `glass_components.dart`, `glass_material.dart`, `glass_decorations.dart`, `assets/liquid_glass.frag` |
| `lib/core/theme/themes/interstellar` | INTERSTELLAR. Lensed star field and rotating accretion disk. | `interstellar_theme.dart` |
| `lib/core/theme/themes/lofi` | LOFI. Rainy window, desk, coffee and a cat in a room lit by local time. | `lofi_theme.dart` |
| `lib/core/theme/themes/matrix` | Matrix terminal, falling glyphs and mint light mode. | `matrix_theme.dart`, `matrix_ambient.dart`, `matrix_components.dart` |
| `lib/core/theme/themes/ocean` | OCEAN. Sunlight shafts, ripples and drifting bubbles above the ocean floor. | `ocean_theme.dart` |
| `lib/core/theme/themes/outrun` | OUTRUN. Striped sunset, wireframe mountain ridges and scrolling perspective grid. | `outrun_theme.dart` |
| `lib/core/theme/themes/pip_boy` | PIP-BOY. Phosphor scope with CRT sweep, scanlines and a battery readout. | `pip_boy_theme.dart` |
| `lib/core/theme/themes/pixel_quest` | PIXEL QUEST. Pixel landscape, wandering sprites and a day and night cycle. | `pixel_quest_theme.dart` |
| `lib/core/theme/themes/rpg` | Arcane Quest RPG grimoire theme. | `rpg_theme.dart`, `rpg_components.dart`, `rpg_decorations.dart` |
| `lib/core/theme/themes/sakura` | SAKURA. Ink branches on rice paper and petals carried by the pointer. | `sakura_theme.dart` |
| `lib/core/theme/themes/shared` | Shared motion, illustrated backgrounds and activity indicators. | `scene_theme.dart`, `scene_art.dart`, `scene_components.dart`, `scene_background.dart`, `calm_motion.dart`, `subtle_press.dart` |
| `lib/core/theme/themes/vhs` | VHS. Tape transport, timecode, analog noise and tracking bands. | `vhs_theme.dart` |
| `lib/core/theme/themes/windows_95` | WINDOWS 95. Desktop teal, raised controls, blue title bars and a pixel hourglass. | `windows_95_theme.dart` |
| `lib/core/ui/widgets` | Cross-feature reusable atoms. | `workspace_surface.dart` (keep editors mounted across themes), `key_value_list_editor.dart`, `key_value_editor_row.dart`, `variable_highlight_controller.dart`, `branded_tab_bar.dart`, `response_data_row.dart` (headers and cookies), `hover_copy_row.dart`, `splitter.dart` |
| `lib/core/utils` | Conversion, search, JSON, cURL, environment, diff and media helpers. | `json_utils.dart`, `curl_utils.dart`, `curl_flags.dart`, `curl_tokenizer.dart`, `environment_resolver.dart`, `fuzzy_matcher.dart`, `request_conversion.dart`, `code_gen_service.dart` and its `code_gen_*.dart` generators |
| `lib/core/utils/apidoc` | Collection → OpenAPI/Markdown API-docs export. | `collection_to_api_doc.dart`, `openapi_serializer.dart`, `markdown_doc_serializer.dart` |
| `lib/core/utils/io` | File-byte reader (io/stub conditional export). | `file_reader.dart`, `file_reader_io.dart`, `file_reader_stub.dart` |
| `lib/core/utils/openapi` | OpenAPI 3.x / Swagger 2.0 import pipeline. | `spec_normalizer.dart`, `openapi_v3_normalizer.dart`, `collection_builder.dart`, `auth_mapper.dart` |
| `lib/core/utils/postman` | Postman v2.1 collection/environment mappers and v3 directory import. | `postman_collection_mapper.dart`, `postman_import.dart`, `postman_export.dart`, `postman_request.dart`, `postman_url.dart`, `postman_auth.dart`, `postman_body.dart`, `postman_environment_mapper.dart` |
| `lib/core/utils/workspace` | On-disk git-workspace (de)serialization + picker. | `workspace_collection_serializer.dart`, `workspace_picker.dart`, `workspace_bookmark.dart` |

### `collections` — tree of folders/requests, git workspace, imports

| Path | Purpose |
|---|---|
| `lib/features/collections/data/datasources` | Hive tree store + workspace-mirror data source (io/stub + factory). |
| `lib/features/collections/data/models` | `collection_node_model.dart` (typeId 3), `saved_example_model.dart` (10). |
| `lib/features/collections/data/repositories` | `collections_repository_impl.dart` (per-root diff on save). |
| `lib/features/collections/data/services` | Git integration: `workspace_sync_service.dart`, `git_branch_service.dart`, `git_conflict_service.dart`, `gh_pull_request_service.dart`, `workspace_review_service.dart`. |
| `lib/features/collections/domain` | Abstract git gateways: `branch_service.dart`, `conflict_service.dart`, `pull_request_service.dart`, `review_service.dart`. |
| `lib/features/collections/domain/entities` | `collection_node_entity.dart`, `saved_example_entity.dart`, `branch_status.dart`, `pull_request.dart`, `file_conflict.dart`, `review_entry.dart`. |
| `lib/features/collections/domain/logic` | `collections_tree_helper.dart` (pure tree ops), `semantic_diff.dart`, `three_way_merge.dart`. |
| `lib/features/collections/domain/repositories` | `collections_repository.dart` (abstract). |
| `lib/features/collections/domain/usecases` | `collections_usecases.dart`. |
| `lib/features/collections/presentation/bloc` | `collections_bloc.dart` + git blocs (`git_sync_bloc.dart`, `review_bloc.dart`, `pull_requests_bloc.dart`, `conflict_bloc.dart`). |
| `lib/features/collections/presentation/widgets` | Tree UI + git UI: `collections_list.dart`, `collection_filter.dart`, `collection_toolbar.dart`, `collection_node_row.dart`, `node_drag_data.dart`, `branch_chip.dart`, `workspace_settings_tile.dart` and `workspace_target.dart` (local folder preview), `review_changes_dialog.dart`, `conflict_resolution_dialog.dart`, `spec_import_dialog.dart`. |

### `command_palette` — Cmd/Ctrl+K fuzzy jump

| Path | Purpose |
|---|---|
| `lib/features/command_palette/presentation/widgets` | `command_palette.dart` and `command_catalog.dart` (fuzzy jump to requests, open tabs, history, environments and themes, plus > action mode). |

### `cookies` — Hive-backed cookie jar (infra-only, no domain/data split)

| Path | Purpose |
|---|---|
| `lib/features/cookies/data` | `hive_cookie_persistence.dart` (durable backing for the core `CookieStore`). |
| `lib/features/cookies/data/models` | `stored_cookie_model.dart` (typeId 6). |
| `lib/features/cookies/presentation/widgets` | `cookie_manager_dialog.dart` (Settings → NETWORK → COOKIES → MANAGE, filter by name/domain/path and reveal individual values). |

### `developer_toolbox` — local conversions and generators

| Directory | Responsibility |
| --- | --- |
| `lib/features/developer_toolbox/domain` | Tool catalog, modes and RunDeveloperTool. |
| `lib/features/developer_toolbox/data` | Local conversions, decoding, digests and UUID generation. |
| `lib/features/developer_toolbox/presentation` | Responsive toolbox dialog shared by the sidebar and palette. |

### `environments` — flat list of `{{var}}` variable sets

| Path | Purpose |
|---|---|
| `lib/features/environments/data/datasources` | `environments_local_data_source.dart` (sorted by name on read). |
| `lib/features/environments/data/models` | `environment_model.dart` (typeId 4). |
| `lib/features/environments/data/repositories` | `environments_repository_impl.dart`. |
| `lib/features/environments/domain/entities` | `environment_entity.dart` (variables map + secretKeys). |
| `lib/features/environments/domain/logic` | `active_environment_helper.dart` (resolve active env + its vars by id). |
| `lib/features/environments/domain/repositories` | `environments_repository.dart` (abstract). |
| `lib/features/environments/domain/usecases` | `environments_usecases.dart`. |
| `lib/features/environments/presentation/bloc` | `environments_bloc.dart` / `environments_event.dart` / `environments_state.dart`. |
| `lib/features/environments/presentation/widgets` | `environments_dialog.dart`, `environment_editor.dart`, `environment_selector.dart`, `quick_env_switcher.dart` (Cmd/Ctrl+E), shared reveal behavior in `core/ui/widgets/suggestion_menu.dart`. |

### `history` — read-only request history (writes only via send)

| Path | Purpose |
|---|---|
| `lib/features/history/data/datasources` | `history_local_data_source.dart` (dedup by signature, trim, `Box.watch()`). |
| `lib/features/history/data/models` | `request_config_model.dart` (typeId 1; `==` excludes id). |
| `lib/features/history/data/repositories` | `history_repository_impl.dart` (debounced newest-first watch). |
| `lib/features/history/domain/logic` | `history_search.dart` (combine method, URL and status terms) and `history_day_grouper.dart` (TODAY / YESTERDAY / weekday day-group headers for the HISTORY tab). |
| `lib/features/history/domain/repositories` | `history_repository.dart` (abstract). |
| `lib/features/history/domain/usecases` | `history_usecases.dart`. |
| `lib/features/history/presentation/bloc` | `history_bloc.dart` (no load event; subscribes on construct). |
| `lib/features/history/presentation/widgets` | `history_list.dart` (side-menu HISTORY tab). |

### `home` — app shell + dirty tracking

| Path | Purpose |
|---|---|
| `lib/features/home/domain/usecases` | `tab_dirty_checker.dart` (unsaved-changes detection). |
| `lib/features/home/presentation/screens` | `main_screen.dart` (workspace layout and navigation). |
| `lib/features/home/presentation/widgets` | `side_menu.dart`, `main_screen_actions.dart`, `tab_strip.dart`, `request_tab_menu.dart`, `request_tab_chip.dart`, `tab_content_stack.dart`, `tab_chip.dart`, `add_tab_button.dart`, `tab_strip_double_click.dart`, `empty_tabs_placeholder.dart`, `startup_gate.dart` (saved-theme first frame during feature initialization), `exit_flush_guard.dart` (flush debounced saves on app exit/hide), `tab_close_teardown_listener.dart` (close realtime/MCP sessions when their tab closes). |

### `mcp` — Model Context Protocol client and desktop server

| Path | Purpose |
|---|---|
| `lib/features/mcp/data` | `agent_server_io.dart` loopback HTTP listener and `agent_server_stub.dart` for web. |
| `lib/features/mcp/domain` | `agent_protocol.dart`, `agent_server.dart`, `agent_diagnostics.dart` for scoped tools. `agent_commands.dart`, `agent_edits.dart` for full access. `mcp_argument_resolver.dart` (`{{var}}` substitution in tool-call args). |
| `lib/features/mcp/domain/entities` | `mcp_session.dart`, `mcp_tool.dart`, `mcp_tool_result.dart`. |
| `lib/features/mcp/presentation/bloc` | `agent_server_cubit.dart` owns sharing and approvals. `mcp_bloc.dart` / `mcp_event.dart` / `mcp_state.dart` (per-tab session map). |
| `lib/features/mcp/presentation/widgets` | `agent_server_dialog.dart`, `agent_workspace.dart` bridge the server to the editor. `agent_desktop.dart` dispatches workspace commands to `agent_*_commands.dart`. `agent_window.dart` handles Flutter screenshots and input. `mcp_connect_button.dart`, `mcp_panel.dart` (tool picker + CALL + log). |

### `realtime` — WebSocket + SSE (bloc-over-service)

| Path | Purpose |
|---|---|
| `lib/features/realtime/presentation/bloc` | `realtime_bloc.dart` / `realtime_event.dart` / `realtime_state.dart` (per-tab connection + frame log). |
| `lib/features/realtime/presentation/widgets` | `realtime_panel.dart` (live WS/SSE view; composer WS-only). |

### `scripting` — bounded JavaScript request automation

| Path | Purpose |
|---|---|
| `lib/features/scripting/domain/entities` | Immutable script inputs, outputs, patches, errors and resource limits. |
| `lib/features/scripting/domain/logic` | Cancellation and execution validation without infrastructure. |
| `lib/features/scripting/domain/repositories` | Runtime execution and local content-trust contracts. |
| `lib/features/scripting/data/repositories` | Lazy runtime and installation-local content trust. |
| `lib/features/scripting/data/runtime` | Native isolate and web Worker adapters; JSON-only protocol. |
| `lib/features/scripting/presentation/widgets` | SCRIPTS editor, bounded API help (`script_help_dialog.dart`), trust review, test results and console. |

### `settings` — single app-wide settings record

| Path | Purpose |
|---|---|
| `lib/features/settings/data/datasources` | `settings_local_data_source.dart` (box `settings`, key `current`). |
| `lib/features/settings/data/models` | `settings_model.dart` (typeId 0). |
| `lib/features/settings/data/repositories` | `settings_repository_impl.dart`. |
| `lib/features/settings/domain/entities` | `settings_entity.dart` (limits, appearance, network/mTLS, workspace, updates, git identity). |
| `lib/features/settings/domain/repositories` | `settings_repository.dart` (abstract). |
| `lib/features/settings/domain/usecases` | `settings_usecases.dart`. |
| `lib/features/settings/presentation/bloc` | `settings_bloc.dart` (one handler per `Update*`; no load event). |
| `lib/features/settings/presentation/widgets` | `settings_dialog.dart` (5 tabs), `settings_tabs.dart`, `appearance_preview.dart` (live theme preview), `settings_network_tab.dart`, `settings_controls.dart`, `network_settings_listener.dart`, `client_certificate_tile.dart`, `git_identity_settings_tile.dart`, `settings_shortcuts_tab.dart`. |

### `tabs` — request/response editor (most complex feature)

| Path | Purpose |
|---|---|
| `lib/features/tabs/data` | `request_serializer.dart` (wire-level auth + body serialization), `text_body_serializer.dart` (large raw/GraphQL preparation worker). |
| `lib/features/tabs/data/datasources` | `tabs_local_data_source.dart` (tabs + panels + meta boxes). |
| `lib/features/tabs/data/models` | `request_tab_model.dart` (typeId 2), `panel_model.dart` (12), `stored_response_model.dart` (11), `multipart_field_model.dart` (5). |
| `lib/features/tabs/data/repositories` | `tabs_repository_impl.dart` (composes persistence + send; env substitution), `hive_tabs_persistence.dart` (mapping/caps in storage owner), `body_field_dictionary_repository_impl.dart` (local learned JSON names/counts). |
| `lib/features/tabs/domain/entities` | `request_tab_entity.dart`, `panel_entity.dart`, `response_history_entry.dart`, `body_field_entry.dart`. |
| `lib/features/tabs/domain/logic` | `response_history.dart`, `tab_close_plan.dart`, `body_completion.dart` (caret context/replacement ranges), `json_field_extractor.dart` (incomplete JSON key counts), `body_field_dictionary_limits.dart` (name eligibility), `json_body_validation.dart` (template syntax diagnostics). |
| `lib/features/tabs/domain/repositories` | `tabs_repository.dart`, `tabs_persistence.dart` (storage contract without HTTP), `body_field_dictionary_repository.dart` (abstract). |
| `lib/features/tabs/domain/usecases` | `send_request_use_case.dart` (couples send + history write). |
| `lib/features/tabs/presentation/bloc` | `tabs_bloc.dart` (panel-aware), `panel_events.dart`, `tab_lifecycle.dart`, `tab_closing.dart`, `tab_moves.dart`, `tab_playground.dart`, `tabs_event.dart`, `tabs_state.dart`, `request_manager.dart`, `tab_request_run.dart`, `tab_writes.dart`, `body_field_dictionary_cubit.dart` (shared learned names). |
| `lib/features/tabs/presentation/screens` | `request_view.dart` (per-tab request/response screen; owns code controllers + split). |
| `lib/features/tabs/presentation/widgets` | Editor tabs + URL bar + panels: `url_bar.dart`, `url_field.dart`, `http_send_button.dart`, `request_editor_pages.dart` (shared pages across widths), `request_rows.dart`, `params_tab_view.dart`, `headers_tab_view.dart`, `auto_generated_headers_section.dart`, `body_tab_view.dart`, `body_code_editor.dart` (caret autocomplete), `body_json_validation.dart` (syntax advisory), `auth_tab_view.dart`, `panel_selector.dart`, `json_code_editor.dart`, `response_section.dart`. |
| `lib/features/tabs/presentation/widgets/response` | Response pane tab bodies: `response_body_view.dart`, `response_headers_view.dart`, `response_cookies_view.dart`, `response_tests_view.dart`, `json_tree_view.dart`, `json_tree_filter.dart`, `response_history_timeline.dart`. |
| `lib/features/tabs/presentation/widgets/response/viewers` | Media/binary response viewers: `response_media_panel.dart`, `image_response_view.dart`, `pdf_response_view.dart`, `media_response_view.dart`, `csv_response_view.dart`, `html_response_view.dart`, `binary_response_view.dart`. |

### `updates` — GitHub-release auto-updater

| Path | Purpose |
|---|---|
| `lib/features/updates/data/datasources` | `github_release_data_source.dart` (compatibility), `desktop_update_io.dart` (signed installers), `portable_profile_io.dart` (launcher profile). |
| `lib/features/updates/data/repositories` | `update_repository_impl.dart` (fetch failure → `null`). |
| `lib/features/updates/domain/entities` | `release_info.dart` (`ReleaseInfo` + `UpdatePlatform`). |
| `lib/features/updates/domain/repositories` | `update_repository.dart` and `signed_update_session.dart`. |
| `lib/features/updates/presentation` | Web-safety gate + logic: `update_gate.dart` (conditional export), `update_gate_io.dart`, `signed_update_gate_io.dart`, `update_gate_stub.dart`, `update_decision.dart`, `update_controller.dart`, `update_phase.dart`. |
| `lib/features/updates/presentation/widgets` | `update_dialog.dart`, `update_download_dialog.dart` (blocking in-app download progress), `update_settings_section.dart`. |

---

## Where is…? (concept lookup)

Alphabetical. Each concept points at its primary file(s); read the file's own
`//` header for detail.

| Concept | File(s) |
|---|---|
| File saves, cancelled destinations and browser downloads | `lib/core/utils/json_file_io.dart` (`FileSaveResult`, `saveFileBytes`), `lib/features/collections/presentation/widgets/export_api_docs_dialog.dart` |
| API docs export (OpenAPI/Markdown) | `lib/core/utils/apidoc/collection_to_api_doc.dart`, `lib/features/collections/presentation/widgets/export_api_docs_dialog.dart` |
| Client certificates by host and port | `lib/core/domain/entities/client_certificate.dart`, `lib/core/network/dio_adapter_config_io.dart` |
| Credential review for sharing, including query and form fields | `lib/features/collections/domain/logic/credential_review.dart`, `lib/features/collections/presentation/widgets/credential_review_dialog.dart` |
| GraphQL suggestions and field diagnostics | `lib/features/tabs/domain/logic/graphql_completion.dart`, `lib/features/tabs/presentation/bloc/graph_editor_cubit.dart` |
| Import previews, source changes and local save confirmation | `lib/core/utils/json_file_io.dart`, `lib/features/collections/presentation/widgets/collection_import.dart`, `lib/features/collections/presentation/widgets/spec_import_dialog.dart`, `lib/core/utils/openapi/spec_loader.dart` |
| Import Bruno, Insomnia and Postman with review | `lib/core/utils/postman/migration_preview.dart`, `lib/features/collections/presentation/widgets/migration_dialog.dart` |
| JSONPath projection | `lib/core/utils/json_path.dart`, `lib/core/processing/projection_session.dart`, `lib/features/tabs/presentation/widgets/response/json_projection_dialog.dart`, `tool/performance/json_projection_worker.dart` |
| Restricted secrets by HTTPS origin | `lib/core/domain/entities/restricted_secret.dart`, `lib/features/environments/presentation/widgets/secret_destinations.dart`, `lib/features/tabs/domain/logic/private_inputs.dart`, `lib/core/network/redirect_chain.dart` |
| Local storage inspector | `lib/features/settings/domain/repositories/storage_inspector.dart`, `lib/features/settings/data/repositories/storage_inspector_impl.dart`, `lib/features/settings/presentation/widgets/storage_inspector_dialog.dart`, `lib/core/storage/storage_backend.dart` |
| .env file import and variable transformations | `lib/features/environments/presentation/widgets/env_file_import.dart`, `lib/core/utils/smart_paste.dart`, `lib/core/utils/environment_resolver.dart`, `lib/core/utils/variable_suggestions.dart` |
| Postman v3 HTTP directory preview | `lib/core/utils/postman/postman_v3.dart`, `lib/core/utils/postman/bruno_directory_io.dart`, `lib/features/collections/presentation/widgets/migration_dialog.dart` |
| Local vault | `lib/features/settings/data/repositories/local_vault.dart`, `lib/core/storage/vault_boxes.dart`, `lib/features/home/presentation/widgets/startup_gate.dart` |
| One-time input | `lib/features/tabs/domain/logic/one_time_input.dart`, `lib/features/tabs/domain/usecases/send_request_use_case.dart` |
| OpenAPI attachment, diagnostics, drift, selective sync and composed contract checks | `lib/core/utils/openapi/public_spec.dart`, `lib/core/utils/openapi/operation_sync.dart`, `lib/core/utils/openapi/response_contract.dart`, `lib/features/collections/presentation/widgets/openapi_sync_dialog.dart` |
| Folder defaults, inherited auth, headers and both script stages | `lib/core/domain/entities/folder_chain.dart`, `lib/features/collections/presentation/widgets/folder_defaults_dialog.dart`, `lib/features/tabs/domain/usecases/execute_request_use_case.dart` |
| OAuth 2.0, client credentials, PKCE and refresh | `lib/core/domain/entities/oauth2_config.dart`, `lib/features/tabs/domain/usecases/acquire_oauth2_token.dart`, `lib/features/tabs/data/repositories/oauth2_repository_impl.dart`, `lib/core/network/oauth_callback_io.dart` |
| Auth (bearer/basic/api-key/OAuth 2.0) | `lib/core/domain/entities/auth_config.dart`, `lib/core/domain/auth_application.dart`, `lib/features/tabs/presentation/widgets/auth_tab_view.dart` |
| Auto-update | `lib/features/updates/presentation/update_gate.dart`, `lib/features/updates/presentation/update_decision.dart` |
| Autocomplete (`{{var}}`) | `lib/core/utils/variable_autocomplete_query.dart`, `lib/core/ui/widgets/variable_autocomplete.dart`, `lib/core/utils/variable_suggestions.dart`, `lib/features/tabs/presentation/widgets/body_code_editor.dart` (request-body caret menu) |
| Autocomplete (learned JSON property names) | `lib/features/tabs/presentation/widgets/body_code_editor.dart`, `lib/features/tabs/domain/logic/body_completion.dart`, `lib/features/tabs/presentation/bloc/body_field_dictionary_cubit.dart`, `lib/features/tabs/data/repositories/body_field_dictionary_repository_impl.dart` |
| Beautify / prettify JSON | `lib/core/utils/json_utils.dart` |
| Body types (raw/urlencoded/multipart/binary/graphql) | `lib/features/tabs/presentation/widgets/request_mode_button.dart`, `lib/core/domain/entities/body_type.dart`, `lib/features/tabs/presentation/widgets/body_tab_view.dart` |
| Keep running on close (`--keep-running`) and startup timing | `macos/Runner/MainFlutterWindow.swift`, `windows/runner/flutter_window.cpp`, `linux/runner/my_application.cc` |
| Boot / dependency injection | `lib/main.dart`, `lib/core/di/injection_container.dart` |
| Bug report (COPY AS BUG REPORT) | `lib/core/utils/bug_report_composer.dart`, `lib/features/tabs/presentation/widgets/response/response_body_controls.dart` |
| Bulk edit (key/value) | `lib/core/ui/widgets/bulk_kv_editor.dart`, `lib/core/utils/bulk_kv_codec.dart`, `lib/features/tabs/presentation/widgets/bulk_mode_toggle.dart` |
| Byte size / response size | `lib/core/utils/byte_format.dart` |
| Cancel request | `lib/core/network/cancel_handle.dart`, `lib/features/tabs/presentation/bloc/request_manager.dart` |
| Backup and restore (including cancellation at exit or update) | `lib/features/settings/presentation/widgets/backup_settings_tile.dart`, `lib/features/home/presentation/widgets/exit_flush_guard.dart`, `lib/features/settings/data/repositories/backup_repository_impl.dart`, `lib/core/storage/backup_codec.dart` |
| Hidden request layouts and response lifetime | `lib/features/home/presentation/widgets/tab_content_stack.dart`, `lib/features/tabs/presentation/widgets/live_tabs_builder.dart` |
| Pinned tabs and resizable split view | `lib/features/tabs/presentation/bloc/tabs_bloc.dart`, `lib/features/home/presentation/widgets/tab_content_stack.dart`, `lib/features/home/presentation/widgets/request_tab_chip.dart` |
| Recent parameter and header values | `lib/features/tabs/domain/recent_values.dart`, `lib/core/ui/widgets/key_value_list_editor.dart` |
| Timing waterfall | `lib/core/network/network_service.dart`, `lib/features/tabs/presentation/widgets/response/timing_waterfall.dart` |
| Closed-tab reopen stack | `lib/features/tabs/presentation/bloc/tabs_bloc.dart` (in-memory LIFO, max 10, never persisted), `lib/core/navigation/intents.dart` (`ReopenClosedTabIntent`) |
| Code generation (cURL/JS/Python/Go/Java) | `lib/core/utils/code_gen_service.dart`, `lib/features/tabs/presentation/widgets/code_export_dialog.dart` |
| Collection-scoped variables | `lib/core/utils/request_variable_resolver.dart`, `lib/features/collections/presentation/widgets/collection_variables_dialog.dart` |
| Collections tree | `lib/features/collections/presentation/widgets/collections_list.dart`, `collection_position.dart` (visible rows and focus), `lib/features/collections/domain/logic/collections_tree_helper.dart` |
| Developer Toolbox, JWT, Base64, URL encoding, JSON formatting, Unix time, UUID, hashes and HMAC | `lib/features/developer_toolbox/domain/developer_tool.dart`, `lib/features/developer_toolbox/data/local_toolbox_repository.dart`, `lib/features/developer_toolbox/presentation/developer_toolbox_dialog.dart` |
| Contextual Developer Toolbox, editor selection menus | `lib/features/developer_toolbox/presentation/contextual_toolbox.dart` |
| Request Inspector, redacted cURL, redirect hops | `lib/core/network/request_inspection.dart`, `lib/features/tabs/presentation/widgets/response/request_inspector.dart` |
| Request Playground, apply or discard a temporary tab | `lib/features/tabs/presentation/widgets/playground_bar.dart`, `TabsBloc` |
| Request Time Machine, checkpoints | `lib/features/tabs/presentation/widgets/request_time_machine.dart`, `lib/features/tabs/domain/repositories/request_journal.dart` |
| Response baselines, JSON field changes | `lib/features/tabs/domain/usecases/compare_baseline.dart`, `lib/features/tabs/presentation/widgets/response/response_tools.dart`, `lib/features/tabs/data/repositories/request_journal_impl.dart` |
| Request tools sidebar menu and palette actions | `lib/features/tabs/presentation/widgets/request_tools_menu.dart` |
| Tab groups, Ctrl+Tab quick switcher and Zen mode | `lib/features/tabs/presentation/widgets/tab_groups.dart`, `lib/features/tabs/presentation/bloc/editor_library_cubit.dart`, `lib/features/home/presentation/screens/main_screen.dart` |
| Snippet library and tab group storage | `lib/features/tabs/domain/repositories/editor_library.dart`, `lib/features/tabs/data/repositories/editor_library_impl.dart`, `lib/features/tabs/presentation/widgets/snippet_library.dart`, `lib/features/tabs/presentation/widgets/editor_library_retry.dart` |
| Rolling WebSocket and SSE logs | `lib/core/ui/widgets/rolling_log_list.dart` keeps the viewport with surviving frames. `LogPayload` in `lib/core/theme/extensions/component_parts.dart` splits long lines for selection and layout. |
| Live session lifetime and unsent drafts | `lib/features/home/presentation/widgets/tab_close_teardown_listener.dart` tracks closes and protocol changes. The realtime and MCP blocs own connection identity. `realtime_panel.dart` and `mcp_panel.dart` retain only session drafts. |
| One-time inputs and draft ownership | `lib/features/tabs/presentation/widgets/request_input.dart` (`promptForRequest`), `lib/features/tabs/domain/logic/one_time_input.dart`, `TabsState.activeDraft` in `lib/features/tabs/presentation/bloc/tabs_state.dart`. |
| Variable explorer and request preflight | `lib/features/tabs/presentation/widgets/variable_explorer.dart`, `lib/features/tabs/presentation/widgets/request_preflight.dart`, `lib/features/tabs/domain/logic/request_edits.dart` |
| Playground merge and Time Machine timeline | `lib/features/tabs/domain/logic/request_edits.dart`, `lib/features/tabs/presentation/widgets/request_time_machine.dart` |
| HAR import and HTTP file support (.http, .rest) | `lib/features/tabs/domain/logic/request_files.dart`, `lib/features/tabs/domain/logic/http_file_form.dart`, `lib/features/tabs/presentation/widgets/request_file_dialog.dart` |
| GraphQL explorer, schema introspection and autocomplete | `lib/features/tabs/domain/logic/graphql_schema.dart`, `lib/features/tabs/presentation/widgets/graphql_explorer.dart` |
| Response insights and pagination navigator | `lib/features/tabs/domain/logic/response_analysis.dart`, `lib/features/tabs/presentation/widgets/response/insights_and_pages.dart` |
| Command palette | `lib/features/command_palette/presentation/widgets/command_palette.dart`, `lib/core/utils/fuzzy_matcher.dart` |
| Compare / diff responses | `lib/core/utils/response_diff_builder.dart`, `lib/core/ui/widgets/response_diff_view.dart`, `lib/core/utils/line_diff.dart` |
| Confirm dialog | `lib/core/ui/widgets/confirm_dialog.dart` |
| Conflict resolution (git rebase) | `lib/features/collections/domain/logic/three_way_merge.dart`, `lib/features/collections/presentation/widgets/conflict_resolution_dialog.dart` |
| Content-Type per body type (HEADERS row sync, import defaults, wire rule) | `lib/core/utils/body_type_utils.dart`, `lib/core/domain/entities/request_config_entity.dart` (`withBodyType`) |
| Auto-generated headers (Host / Content-Length / User-Agent / Accept-Encoding / AUTH) | `lib/core/network/auto_generated_headers.dart`, `lib/core/network/default_user_agent.dart`, `lib/features/tabs/presentation/widgets/auto_generated_headers_section.dart` |
| Cookie parsing (Set-Cookie) | `lib/core/utils/cookie_parser.dart`, `lib/core/network/network_cookie.dart` |
| Cookies (jar + interceptor) | `lib/core/network/cookie_interceptor.dart`, `lib/core/network/in_memory_cookie_store.dart`, `lib/features/cookies/data/hive_cookie_persistence.dart`, `lib/features/cookies/presentation/widgets/cookie_manager_dialog.dart` |
| Code editor Cut, Copy, Paste and pending sends | `lib/features/tabs/presentation/widgets/code_clipboard.dart`, `code_edit_redo.dart`, `smart_paste_action.dart`, `http_send_button.dart` and `request_preflight.dart` |
| Smart Paste (URL bar and command palette) | `lib/core/utils/smart_paste.dart`, `lib/features/tabs/presentation/widgets/smart_paste_action.dart` |
| HTTP scheme inference | `lib/core/utils/http_url.dart`, `lib/features/tabs/data/repositories/tabs_repository_impl.dart`, `lib/core/utils/code_gen_service.dart` |
| cURL parse / paste | `lib/core/utils/curl_utils.dart`, `lib/features/tabs/presentation/widgets/url_field.dart` |
| Debounce | `lib/core/utils/debouncer.dart` |
| Delete-with-undo (collections tree + examples) | `lib/features/collections/presentation/widgets/delete_node_with_undo.dart`, `lib/features/collections/presentation/bloc/collections_event.dart` (`RestoreNodeSubtree`/`RestoreExample`) |
| Dirty tracking | `lib/features/home/domain/usecases/tab_dirty_checker.dart` |
| Drag-and-drop (tree/tabs) | `lib/features/collections/presentation/widgets/node_drag_data.dart`, `lib/features/collections/presentation/widgets/collection_node_row.dart`, `lib/features/tabs/presentation/widgets/tab_drag_data.dart` |
| Dynamic variables (`{{$guid}}`…) | `lib/core/utils/environment_resolver.dart` |
| Environments | `lib/features/environments/presentation/bloc/environments_bloc.dart`, `lib/features/environments/presentation/bloc/environment_writes.dart`, `lib/features/environments/domain/logic/environment_edit.dart`, `lib/core/utils/environment_resolver.dart` |
| Error model (Failure/Exception) | `lib/core/error/failures.dart`, `lib/core/error/exceptions.dart`, `lib/core/error/guard.dart` |
| Examples (saved) | `lib/features/collections/domain/entities/saved_example_entity.dart`, `lib/features/collections/presentation/widgets/example_row.dart` |
| Find in response (find-everywhere) | `lib/features/tabs/presentation/widgets/find_bar.dart`, `lib/core/utils/plain_text_find.dart`, `lib/features/tabs/presentation/widgets/response/large_body_find_view.dart`, `lib/features/tabs/presentation/widgets/response/json_tree_filter.dart`, `lib/features/tabs/presentation/widgets/response/response_row_filter_bar.dart` |
| Drawer and sidebar session | `lib/features/home/presentation/widgets/side_menu.dart`, `lib/core/ui/widgets/sidebar_search_field.dart`, `lib/features/home/presentation/screens/main_screen.dart` |
| Form data / multipart | `lib/features/tabs/presentation/widgets/request_file_picker.dart`, `lib/features/tabs/presentation/widgets/form_data_editor.dart`, `lib/core/domain/entities/multipart_field_entity.dart` |
| Fuzzy matching | `lib/core/utils/fuzzy_matcher.dart` |
| Git — branches / stash / sync | `lib/core/git/git_service.dart`, `lib/features/collections/data/services/git_branch_service.dart` |
| Git — conflicts | `lib/features/collections/data/services/git_conflict_service.dart`, `lib/features/collections/domain/logic/three_way_merge.dart` |
| Git — pull requests | `lib/core/git/gh_service.dart`, `lib/features/collections/data/services/gh_pull_request_service.dart`, `lib/features/collections/presentation/widgets/pull_requests_dialog.dart` |
| Git — review changes | `lib/features/collections/data/services/workspace_review_service.dart`, `lib/features/collections/presentation/widgets/review_changes_dialog.dart` |
| GraphQL | `lib/core/domain/entities/body_type.dart`, `lib/features/tabs/data/request_serializer.dart`, `lib/features/tabs/presentation/widgets/body_tab_view.dart` |
| Open a saved response without sending it | `HistoryList`, `CommandCatalog`, `AddTab.fromHistory`, `HttpRequestTabEntity.viewingHistorySnapshot`, `response_origin.dart` |
| History + dedup and recovery | `lib/features/history/data/datasources/history_local_data_source.dart`, `lib/features/history/presentation/bloc/history_bloc.dart` |
| Response comparison picker, status badges and scrollable diff | `lib/core/ui/widgets/compare_target_picker.dart`, `comparison_status_badge.dart`, `response_diff_view.dart` |
| Sidebar search, clear and Escape | `lib/core/ui/widgets/sidebar_search_field.dart`, `lib/features/history/domain/logic/history_search.dart`, `lib/features/collections/presentation/widgets/collection_filter.dart` |
| History day grouping (TODAY/YESTERDAY headers) | `lib/features/history/domain/logic/history_day_grouper.dart`, `lib/features/history/presentation/widgets/history_list.dart` |
| Hive boxes / storage | `lib/core/storage/storage_connection.dart`, `lib/core/storage/storage_backend.dart`, `lib/core/storage/background_repositories.dart`, `lib/core/storage/hive_boxes.dart`, `lib/core/storage/hive_helpers.dart` |
| Copy feedback, hover copy (data rows) | `lib/core/ui/widgets/copy_feedback.dart`, `hover_copy_row.dart` |
| HTTP methods list | `lib/core/network/http_methods.dart` |
| HTTP send / network client | `lib/core/network/network_service.dart` |
| JSONPath | `lib/core/utils/json_path.dart`, `lib/core/utils/json_path_builder.dart` |
| JSON body syntax validation | `lib/features/tabs/domain/logic/json_body_validation.dart`, `lib/features/tabs/domain/logic/json_error_offset.dart` (decoder fallback), `lib/features/tabs/presentation/widgets/body_json_validation.dart` (debounced advisory + jump to error) |
| Keyboard shortcuts | `lib/main.dart`, `lib/core/navigation/intents.dart`, `lib/core/navigation/shortcut_catalog.dart` (single-source labels/hints), `lib/core/ui/widgets/shortcut_reference_table.dart`, `lib/features/home/presentation/widgets/shortcuts_help_dialog.dart`, `lib/features/settings/presentation/widgets/settings_shortcuts_tab.dart` |
| Language (localization, i18n) | `lib/l10n/l10n.dart`, `lib/features/settings/presentation/widgets/settings_dialog.dart`, `l10n.yaml` |
| Mobile editor focus, input and cursor | `json_code_editor.dart`, [local re_editor package and upgrade checks](../packages/re_editor/GETMAN.md) |
| Large request and response editors, loading and find | `lib/features/tabs/presentation/widgets/code_text_loader.dart` (async line preparation and stale-result guards), `lib/features/tabs/presentation/widgets/json_code_editor.dart` (syntax/layout budgets), `lib/features/tabs/presentation/widgets/indexed_code_find_controller.dart` (editable search and visible highlights), `lib/features/tabs/presentation/widgets/code_find_index.dart` (UTF-16 offsets), `lib/features/tabs/presentation/widgets/large_line_find_guard.dart` (windowed find on oversized lines) |
| Large responses | `lib/core/utils/large_response_text.dart`, `lib/features/tabs/presentation/widgets/response/large_response_text_view.dart`, `lib/core/domain/persistence_limits.dart`, `lib/features/tabs/presentation/widgets/response/response_large_body_view.dart` |
| Local HTTP failure diagnostics | `lib/core/error/failures.dart`, `lib/core/network/transport_failure_io.dart`, `lib/core/network/transport_failure_web.dart`, `lib/l10n/network_failure_copy.dart`, `lib/features/tabs/presentation/widgets/response/response_failure_view.dart` |
| Agent pairing, scope and auto-start | `agent_server_io.dart`, `agent_server_dialog.dart`, `agent_server_cubit.dart` |
| MCP events, agent cursor and semantic UI control | `agent_events.dart`, `agent_workspace.dart`, `agent_cursor.dart`, `agent_semantics.dart` |
| Universal search, private and Git-shared collection tags, smart collections and trash | `features/collections/domain/logic/workspace_search.dart`, `collection_library.dart`, `collection_library_impl.dart`, `collection_library_dialog.dart`, [Collections](architecture/collections.md) |
| MCP full access / desktop control | `lib/features/mcp/domain/agent_commands.dart`, `lib/features/mcp/presentation/widgets/agent_desktop.dart`, `lib/features/mcp/presentation/widgets/agent_window.dart` |
| MCP server / local AI agent | `lib/features/mcp/presentation/bloc/agent_server_cubit.dart`, `tool/getman_mcp.py`, [MCP architecture](architecture/mcp.md) |
| MCP (Model Context Protocol) | `lib/core/network/mcp_service.dart`, `lib/features/mcp/presentation/bloc/mcp_bloc.dart` |
| Media / binary response viewers | `lib/features/tabs/presentation/widgets/response/viewers/response_media_panel.dart` |
| Method colors / badge | `lib/core/theme/extensions/app_palette.dart`, `lib/core/ui/widgets/method_badge.dart` |
| mTLS / client certificates | `lib/core/network/dio_adapter_config_io.dart`, `lib/features/settings/presentation/widgets/client_certificate_tile.dart` |
| Name prompt dialog | `lib/core/ui/widgets/name_prompt_dialog.dart` |
| Reordering tabs and panels | `lib/features/tabs/presentation/widgets/workspace_reorderable_list.dart`, `TabOrder` and `PanelOrder` in `lib/features/tabs/presentation/bloc/tabs_event.dart` |
| Tab buttons and menu targets | `TabActionOrigin` in `lib/features/tabs/presentation/bloc/tabs_state.dart`, `lib/features/home/presentation/widgets/request_tab_chip.dart`, `lib/features/home/presentation/widgets/request_tab_menu.dart`, `lib/features/tabs/presentation/widgets/tab_switcher_sheet.dart` |
| Open-tabs dropdown (desktop) | `lib/features/tabs/presentation/widgets/open_tabs_dropdown.dart`, `lib/features/tabs/presentation/widgets/open_tab_groups.dart` |
| OpenAPI / Swagger import | `lib/core/utils/openapi/spec_normalizer.dart`, `lib/core/utils/openapi/collection_builder.dart`, `lib/features/collections/presentation/widgets/spec_import_dialog.dart` |
| Performance and long desktop sessions | [Measurements](PERFORMANCE.md), [native runner](../tool/performance/README.md), `tool/performance/session.dart`, `tool/performance/session_report.py`, `integration_test/flows/workspace_continuity_test.dart` |
| Saving and closing a group of requests | `lib/features/tabs/presentation/widgets/save_request_coordinator.dart`, `lib/features/tabs/presentation/widgets/save_all_coordinator.dart`, `lib/features/tabs/presentation/widgets/tab_close_review.dart`, `lib/features/tabs/domain/logic/tab_close_plan.dart` |
| Panels (virtual desktops) | `lib/features/tabs/data/models/panel_model.dart`, `lib/features/tabs/presentation/widgets/panel_selector.dart`, `lib/features/tabs/presentation/widgets/panel_rename_coordinator.dart`, `lib/features/tabs/presentation/widgets/panel_close_coordinator.dart`, `lib/features/tabs/presentation/widgets/tab_menu_anchor.dart`, `lib/features/tabs/presentation/widgets/tab_switcher_sheet.dart`, `lib/features/tabs/presentation/bloc/tabs_bloc.dart` |
| Rapid request edits, row actions and controller echoes | `lib/features/tabs/presentation/bloc/tabs_event.dart` (`EditTabInput`), `lib/features/tabs/presentation/bloc/tab_row_edits.dart`, `lib/features/tabs/presentation/bloc/tabs_bloc.dart` (`_onEditTabInput`) |
| Undo a deleted parameter, header, variable or folder default | `lib/features/tabs/domain/logic/request_row_deletion.dart`, `lib/features/tabs/presentation/widgets/request_rows.dart`, `lib/core/ui/widgets/key_value_list_editor.dart`, `lib/core/ui/widgets/bulk_kv_editor.dart` |
| Per-row enable/disable (params/headers) | `lib/core/domain/entities/parked_param_entity.dart`, `lib/features/tabs/data/models/parked_param_model.dart`, `lib/core/utils/param_row_composer.dart`, `lib/features/tabs/presentation/widgets/params_tab_view.dart`, `lib/features/tabs/presentation/widgets/headers_tab_view.dart` |
| Postman import / export | `lib/core/utils/postman/postman_collection_mapper.dart`, `lib/core/utils/postman/postman_environment_mapper.dart`, `lib/core/utils/json_file_io.dart` |
| Proxy | `lib/core/network/dio_adapter_config_io.dart`, `lib/core/network/network_config.dart` |
| Redirects (manual loop) | `lib/core/network/network_service.dart` |
| Request config entity | `lib/core/domain/entities/request_config_entity.dart` |
| CSV response preview | `lib/core/utils/csv_preview.dart` (streamed parsing with a bounded retained preview), `lib/features/tabs/presentation/widgets/response/viewers/csv_response_view.dart` (cached background load). |
| Response time-travel | `lib/features/tabs/domain/entities/response_history_entry.dart`, `lib/features/tabs/presentation/widgets/response/response_history_timeline.dart` |
| Responsive layout tiers | `lib/core/theme/responsive.dart` |
| Revert changes (dirty tab) | `lib/features/tabs/presentation/widgets/revert_tab_button.dart`, `lib/features/tabs/presentation/bloc/tabs_event.dart` (`RevertTab`) |
| Routing | `lib/core/navigation/app_router.dart` |
| Save all tabs | `lib/features/tabs/presentation/widgets/save_all_coordinator.dart` |
| Secret variables | `lib/core/ui/widgets/key_value_list_editor.dart`, `lib/features/environments/domain/entities/environment_entity.dart` |
| Settings | `lib/features/settings/presentation/bloc/settings_bloc.dart`, `lib/features/settings/domain/entities/settings_entity.dart`, `lib/features/settings/presentation/widgets/settings_dialog.dart` |
| Snackbars | `lib/core/ui/widgets/app_snack_bar.dart` |
| Splitters (pane dividers) | `lib/core/ui/widgets/splitter.dart` |
| SSE (Server-Sent Events) | `lib/core/network/sse_parser.dart`, `lib/core/network/realtime_service.dart` |
| Tab strip / chips | `lib/features/home/presentation/widgets/tab_strip.dart`, `lib/features/home/presentation/widgets/request_tab_chip.dart`, `lib/features/home/presentation/widgets/tab_strip_double_click.dart` |
| Tabs (request editor) | `lib/features/tabs/presentation/bloc/tabs_bloc.dart`, `lib/features/tabs/domain/entities/request_tab_entity.dart` |
| Theme accessors (`context.app*`) | `lib/core/theme/extensions/app_theme_access.dart`, `lib/core/theme/app_theme.dart` |
| Themes + component slots | `lib/core/theme/theme_registry.dart`, `lib/core/theme/extensions/app_components.dart` |
| Tree view (JSON TREE mode) | `lib/features/tabs/presentation/widgets/response/json_tree_view.dart`, `lib/features/tabs/presentation/widgets/response/json_tree_filter.dart`, `lib/core/utils/json_path_builder.dart` |
| Unresolved-variable warning (pre-send chip) | `lib/core/utils/unresolved_variable_collector.dart`, `lib/features/tabs/presentation/widgets/unresolved_vars_chip.dart` |
| URL query parsing | `lib/core/utils/url_query_utils.dart` |
| URL suggestions (history + collections autocomplete) | `lib/core/utils/url_suggestion_source.dart`, `lib/core/ui/widgets/variable_autocomplete.dart` |
| Variable highlighting | `lib/core/ui/widgets/variable_highlight_controller.dart` |
| Variable hover popover | `lib/core/ui/widgets/variable_hover_popover.dart` |
| WebSocket | `lib/core/network/realtime_service.dart`, `lib/features/realtime/presentation/bloc/realtime_bloc.dart`, `lib/features/realtime/presentation/widgets/realtime_panel.dart` |
| Restoring workspace access on macOS | `_resumeWorkspaceAccess` in `lib/main.dart`, `lib/core/utils/workspace/workspace_bookmark.dart`, `WorkspaceAccessResolved` in `lib/features/settings/presentation/bloc/settings_event.dart`, `lib/features/collections/presentation/widgets/workspace_read_message.dart` |
| Workspace mirror (git-friendly) | `lib/features/collections/data/services/workspace_sync_service.dart`, `lib/features/collections/data/datasources/workspace_collections_data_source.dart` |

---

## Cross-cutting flows

Each numbered chain is a step-by-step `file — role`. These span multiple
features; follow them to trace an end-to-end behavior.

### 1. Send an HTTP request

1. `lib/features/tabs/presentation/widgets/request_preflight.dart` — `dispatchPreflight` reads live variables and history settings for SEND, Enter and the shortcut in `main_screen_actions.dart`.
2. `lib/features/tabs/presentation/bloc/tabs_bloc.dart` — `_onSendRequest` delegates the send, progress and cancellation checks to `TabRequestRun` in `tab_request_run.dart`. The approved draft is checked before the send. `ExecuteRequestUseCase` binds the one-time prompt before pre-request scripts and publishes the HTTP response before post-response scripts.
3. `lib/features/tabs/domain/usecases/send_request_use_case.dart` — couples the network send with best-effort history recording.
4. `lib/features/tabs/data/repositories/tabs_repository_impl.dart` — resolves `{{var}}` in URL/params/headers/body directly via `EnvironmentResolver`; `lib/features/tabs/data/request_serializer.dart` handles auth injection + body building (also resolving vars in auth/body values), then the repository calls the network service.
5. `lib/core/network/network_service.dart` — performs the send with the manual redirect loop; the cookie interceptor (`cookie_interceptor.dart`) runs per hop.
6. `lib/features/tabs/domain/logic/response_history.dart` — `recordResponse` stores the response and trims time-travel history. `TabRequestRun` applies results to the live tab.
7. `lib/features/tabs/presentation/widgets/response_section.dart` (+ `response/` tab bodies) — renders the response.
   - Side branch: `lib/core/storage/background_repositories.dart` → `lib/features/history/data/datasources/history_local_data_source.dart` — the use case writes the templated (unresolved) config to history through the storage owner.

### 2. Cookie round-trip

1. `lib/core/network/cookie_interceptor.dart` — attaches the `Cookie` header on request, captures `Set-Cookie` on response.
2. `lib/core/network/cookie_store.dart` / `lib/core/network/in_memory_cookie_store.dart` — the abstract jar + runtime impl (matching, expiry, ordering).
3. `lib/core/storage/background_repositories.dart` → `lib/features/cookies/data/hive_cookie_persistence.dart` — sends each mutation to the storage owner for the `cookies` Hive box.
4. `lib/features/cookies/presentation/widgets/cookie_manager_dialog.dart` — Settings → COOKIES → MANAGE view over `CookieStore.all()` / `remove()`.

### 3. Environment / variable resolution

1. `lib/core/utils/environment_resolver.dart` — resolves `{{name}}` (and `{{$dynamic}}`) tokens in strings/maps.
2. `lib/features/environments/domain/logic/active_environment_helper.dart` — picks the active environment's variables by id (`SettingsEntity.activeEnvironmentId`).
3. `lib/features/tabs/presentation/widgets/request_preflight.dart` — `RequestVariableResolver.snapshotFor` combines the active environment with collection variables for `SendRequest.variables`.
4. `lib/core/ui/widgets/variable_highlight_controller.dart` — colors `{{var}}` tokens resolved vs unresolved in the URL/field editors.

### 4. Dirty tracking

1. `lib/features/home/domain/usecases/tab_dirty_checker.dart` — compares a tab's config against its saved node (or a pristine default).
2. Consumed by the tab close/save flows: `lib/features/home/presentation/widgets/request_tab_chip.dart` (close/close-others confirms), `lib/features/tabs/presentation/widgets/panel_close_coordinator.dart` (close-panel save prompt), `lib/features/tabs/presentation/screens/request_view.dart` (SAVE-to-collection).

### 5. Theme resolution

1. `lib/features/settings/domain/entities/settings_entity.dart` — `themeId` (+ `isDarkMode` / `isCompactMode`).
2. `lib/core/theme/theme_registry.dart` — `resolveTheme(themeId)` returns the builder; `resolveThemeData` caches the built `ThemeData`.
3. The theme builder (e.g. `lib/core/theme/themes/classic/classic_theme.dart`) — attaches the 8 `ThemeExtension`s.
4. `lib/core/theme/extensions/app_components.dart` (+ the other extensions in `lib/core/theme/extensions`) — per-theme widget slots + sizes/colors/shapes.
5. Widgets read them via `lib/core/theme/extensions/app_theme_access.dart` (`context.appPalette`, `context.appComponents`, …).

### 6. Panel / tab lifecycle

1. `lib/features/tabs/presentation/bloc/tabs_bloc.dart` — panel events (`AddPanel`/`RemovePanel`/`MoveTabToPanel`/`SetActivePanel`…) mutate the panel-aware state.
2. `lib/features/tabs/data/models/panel_model.dart` — persists panels (ids only) to the `panels` box; order/active in `tabs_meta`.
3. `lib/features/tabs/presentation/widgets/panel_selector.dart` — panel dropdown in the tab strip; `lib/features/home/presentation/widgets/tab_strip.dart` + `lib/features/home/presentation/widgets/request_tab_chip.dart` render the strip; `lib/features/tabs/presentation/widgets/tab_switcher_sheet.dart` is the compact-phone stand-in.

### 7. JavaScript scripts and confirmed variable captures

1. SEND captures the environment identity and layered variables in `script_variable_snapshot.dart`.
2. `features/tabs/domain/usecases/execute_request_use_case.dart` checks trust and orchestrates pre-script, HTTP, post-script and confirmed patches.
3. `features/scripting/data/repositories/script_runtime_repository_impl.dart` lazily loads `assets/scripting/gm_bootstrap.js` and selects the native isolate or web Worker runtime.
4. `features/scripting/domain/logic/script_output_validator.dart` validates guest output before effects.
5. `features/environments/data/repositories/environments_repository_impl.dart` serializes patches against live state; its watcher refreshes the editor.
6. Scripts, TESTS and CONSOLE UI lives in `features/scripting/presentation/widgets`.

### 8. Postman import / export

1. `lib/core/utils/json_file_io.dart` — file picker + snackbar plumbing (`saveJsonFileWithFeedback` / `importJsonFilesWithFeedback`).
2. `lib/core/utils/postman/postman_collection_mapper.dart` / `lib/core/utils/postman/postman_environment_mapper.dart` — map Getman entities ↔ Postman v2.1 JSON.
3. `lib/features/collections/presentation/widgets/collection_import.dart` — coordinate acceptance, storage results and recovery feedback.
4. `lib/features/collections/presentation/bloc/collections_bloc.dart` / `lib/features/environments/presentation/bloc/environments_bloc.dart` — apply the imported tree and environments, report local writes independently.

### 9. Auto-update

1. `lib/main.dart` provides `UpdateController` above `MaterialApp` via `ChangeNotifierProvider`; the startup check itself runs in `lib/features/updates/presentation/update_gate.dart` (conditional export; native = `update_gate_io.dart`, web = `update_gate_stub.dart`), rendered as a `Stack` overlay by `lib/features/home/presentation/screens/main_screen.dart`.
2. `lib/features/updates/data/datasources/github_release_data_source.dart` — fetches the latest GitHub release and selects the matching installer. On macOS, `update_gate_io.dart` supplies the running ABI and `tool/package_macos.sh` produces the arm64 and x86_64 DMGs.
3. `lib/features/updates/presentation/update_decision.dart` — `isNewerVersion` + `shouldPromptForUpdate`.
4. `lib/features/updates/presentation/update_controller.dart` — drives dialog state (a `ChangeNotifier`).
5. `lib/features/updates/presentation/widgets/update_dialog.dart` — Update now / Skip this version / Later (UPDATE NOW: macOS opens the browser; Windows/Linux confirm, download in-app, launch the installer, and quit).

[Signed Windows and Linux builds](architecture/settings-history-updates.md#signed-windows-and-linux-updates) use `SignedUpdateGate` and `DesktopUpdate` instead of the compatibility source. `desktop_config.dart` sets the public build inputs and `sign_desktop.dart` publishes the manifest pair for the installed channel. `verify_assets.py` reads back all public release assets. `install_candidate.py` exercises the native installer handoff on disposable runners. [Portable builds](architecture/settings-history-updates.md#offline-portable-getman) enter through `GetmanLauncher` with a private profile and use offline staging.

On macOS, stable releases use `tool/update_pilot/macos_release.py` to configure
Sparkle, package a universal ZIP and sign its HTTPS appcast with a dedicated
publisher key. `verify_assets.py` reads both back after publication. The native
gate handles manual and startup checks. Beta, preview and ordinary development
builds retain browser delivery. `distribution.py` also supports a separately
configured distribution feed.

The [isolated macOS update pilot](architecture/settings-history-updates.md#isolated-flutter-update-kit-pilot-macos) lives in `tool/update_pilot/`. Run `python3 tool/update_pilot/run.py` for the signed widget flow, or add `--native` to install an AOT delta, restore the edited tab after relaunch and test whole-app rollback with the external launcher. Use `--native-quit` for install on normal exit, `--native-fallback` to test recovery from a missing delta, `--release` to check offline rollback between AOT processes or `--delta` for an archive comparison. Run `--aot` separately for code-only trials and offline recovery in the original macOS executable (`aot.py`, `aot.dart.in`).



Script API, quotas and execution semantics: [scripting.md](architecture/scripting.md).
