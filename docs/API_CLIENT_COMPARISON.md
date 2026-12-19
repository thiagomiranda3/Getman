# Getman compared with Bruno, Postman and Insomnia

Reviewed 2026-12-19 against Getman [9f70e3f3](https://github.com/thiagomiranda3/Getman/tree/9f70e3f3)
and the product guides linked below. This is a review of code and documented
workflows. It does not measure speed, adoption or reliability. Insomnia means
Kong's API client. Priorities are proposals for maintainers.

## Delivered on dev

| Original priority | Features | Where to use them |
|---|---|---|
| P1 | H5 · DW7 · LW6 · UX5 | Folder defaults, optional Postman migration report, credential review and JSONPath projection |
| P2 | LW1 · H6 · UX12 · DW8 · DW9 · DW4 | Local vault, inherited headers, one-time inputs, Bruno and Insomnia import and OpenAPI change preview |
| P3 | UX9 · UX8 · UX13 · H7 · DW10 · DW11 | Selective spec updates, contract diagnostics, GraphQL suggestions, certificate bindings, README import links and inherited pre-request scripts |

[CODEMAP](CODEMAP.md) links to the implementation. The comparison below records
the **pre-implementation** state. See the [wiki](https://github.com/thiagomiranda3/Getman/wiki)
for current usage and limitations.

## Original priorities

Try moving a Postman collection with a shared bearer token and one scripted
request into a Git workspace. Today a single nonempty Postman hook can stop
the whole import. Removing that hook still leaves parent credentials behind.
Pasting a literal token into each request then puts that value in the files
that teammates review. Each step has a separate fix.

1. **H5** resolves authentication from a folder and shows where it came from.
2. **DW7** lets the user inspect migration losses and import the usable parts.
3. **LW6** catches literal credentials before writing shared files.
4. **UX5** gives daily users a smaller, independent improvement. Extract
   `$.orders[*].id` from the response without a script or a trip to another tool.

All four workflows should work offline without a Getman account or a hosted service.

## What each client does well

| Workflow | Evidence from the other clients | Getman before this pass | Decision |
|---|---|---|---|
| Start from a public repository | Bruno uses [readable YAML](https://docs.usebruno.com/introduction/getting-started), the [OpenCollection format](https://www.opencollection.com/) and a [Fetch in Bruno button](https://docs.usebruno.com/git-integration/embed-bruno-collection) for Git or OpenAPI links. | The [Git workspace](architecture/git-sync.md) mirrors JSON per request. The [spec importer](../lib/features/collections/presentation/widgets/spec_import_source.dart) accepts a file, pasted text or URL. | Read OpenCollection without changing the native workspace format (DW8). Start a confirmed OpenAPI import from a README link (DW10). |
| Supply a one-time value | [Bruno prompt variables](https://docs.usebruno.com/variables/prompt-variables) live for one send. [Insomnia template tags](https://developer.konghq.com/insomnia/template-tags/) include prompts and transformations. | [Dynamic variables](../lib/core/utils/environment_resolver.dart) generate values. An operator still has to type a one-time code into an editable field. | Prompt once per send (UX12). Keep the placeholder in saved requests. |
| Move a real collection | Insomnia documents [Postman script migration](https://developer.konghq.com/insomnia/scripts/) and [JSON v4 and YAML v5 interchange](https://developer.konghq.com/insomnia/import-export/). | Getman reads [Postman v2.1](../lib/core/utils/postman/postman_collection_mapper.dart), [HAR and HTTP files](../lib/features/tabs/domain/logic/request_files.dart). The [Postman importer](../lib/core/utils/postman/postman_import.dart) rejects nonempty external hooks recursively. | Preview unsupported behavior first (DW7). Reuse that report for DW8 and Insomnia v5 (DW9). Full compatibility with foreign runtimes would be costly. |
| Configure a folder once | Postman supports [inherited auth](https://learning.postman.com/docs/use/send-requests/authorization/specifying-authorization-details/) and [shared scripts](https://learning.postman.com/docs/tests-and-scripts/write-scripts/intro-to-scripts/). Insomnia documents [auth and header precedence](https://developer.konghq.com/insomnia/request-authentication/). | [Folders](../lib/features/collections/domain/entities/collection_node_entity.dart) own variables. [Inherit](../lib/core/domain/auth_application.dart) currently contributes no credentials. [QuickJS trust](architecture/scripting.md) applies to individual requests. | Fix H5 first. Add headers (H6) and consider shared scripts (DW11) only with review of every inherited source. |
| Keep credentials local | Postman offers a [local vault with allowed domains](https://learning.postman.com/docs/use/postman-vault/manage-vault-secrets) and [secret detection](https://learning.postman.com/latest-v-12/docs/administration/managing-your-team/secret-scanner/how-secret-scanner-works). | [Environment values](../lib/features/environments/data/models/environment_model.dart) are stored alongside secret flags in [ordinary Hive boxes](../lib/core/storage/storage_backend.dart). [Workspace serialization](../lib/core/utils/workspace/workspace_collection_serializer.dart) blanks marked folder values but copies request headers and auth maps. Password-protected backups cover a separate artifact. | Prevent accidental sharing (LW6) and protect stored values (LW1). A local rule for known credential fields needs no hosted scanner. |
| Use several client certificates | [Postman](https://learning.postman.com/docs/use/send-requests/authorization/certificates) selects by host and port. [Insomnia](https://developer.konghq.com/insomnia/authentication-authorization/) associates a certificate with a domain. | The [native adapter](../lib/core/network/dio_adapter_config_io.dart) configures a single certificate for HTTP and WebSocket clients. | Select a desktop identity per destination (H7). The browser controls web certificates. |
| Investigate a response | Postman offers [JSONPath projection with suggestions](https://learning.postman.com/docs/use/send-requests/response-data/responses/). | Getman has [tree text search](../lib/features/tabs/presentation/widgets/response/json_tree_filter.dart), path copying and [single-value lookup](../lib/core/utils/json_path.dart). | Project multiple results (UX5) while keeping the original available for history, diff and export. |
| Edit GraphQL with feedback | [Insomnia](https://developer.konghq.com/insomnia/graphql/) uses introspection for contextual completion and linting. | Getman already [loads schemas on demand](../lib/features/tabs/presentation/widgets/graphql_explorer.dart) and [builds queries](../lib/features/tabs/domain/logic/graphql_schema.dart). | Reuse the loaded schema in the editor (UX13). Keep introspection opt-in. |
| Maintain an API over time | Insomnia [previews and lints specs](https://developer.konghq.com/insomnia/design/). Postman [syncs collections and specifications](https://learning.postman.com/docs/design-apis/sync-specifications-reference/) and [checks response schemas in scripts](https://learning.postman.com/docs/tests-and-scripts/write-scripts/postman-sandbox-reference/pm-response). | Getman [normalizes operations](../lib/core/utils/openapi/normalized_api.dart) and [exports documentation](../lib/core/utils/apidoc/collection_to_api_doc.dart). The normalized operation lacks a response schema and durable source link. | Track the original operation, show drift (DW4), then support selective updates (UX9) and response checks (UX8). |

## What to preserve

- Git support is common ground. [Postman Native Git](https://learning.postman.com/docs/use/native-git/develop-locally)
  edits v3 YAML and [Insomnia Git Sync](https://developer.konghq.com/insomnia/git-sync/)
  works with a user's repository. Getman's desktop review, field-level conflict
  resolution and PR workflow are worth retaining. Postman v3 and Bruno YAML
  are distinct formats. Importing one gives no guarantee about the other.
- Keep [Playground, Time Machine, response baselines, OAuth 2.0 with PKCE,
  HAR import and timing waterfalls](../CHANGELOG.md#1130---2026-12-17).
  These are already useful parts of a local debugging session.
- Favor direct imports, public formats and opt-in local processing. Exclude
  billing, seat administration, hosted team control planes and paid service
  dependencies. Preserve the [owner's exclusions](BACKLOG.md#excluded-from-future-suggestions)
  and the deferred items below them.

## How to check the first release

Use a synthetic collection with two nested folders, an inherited bearer
variable, an explicit public request, a nonempty Postman hook and a literal
dummy token in a separate request. Confirm the import preview identifies the
hook by path. Cancel once and verify no writes. Accept the supported subset,
review the effective auth on each request and replace the literal before
mirroring. A second checkout should contain only placeholders and no script
approvals. Test UX5 separately with missing keys, JSON nulls and large arrays.
These are proposed checks. No customer collection or telemetry is required.
