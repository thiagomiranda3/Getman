# Getman compared with Bruno, Postman and Insomnia

Reviewed on 2026-12-19 against [Getman dev at 0f9d5963](https://github.com/thiagomiranda3/Getman/tree/0f9d5963).
This review compares code paths with the official product guides linked below.
It covers the development branch. We did not benchmark the four apps or test
every importer against a live installation. Priorities reflect engineering
judgment, without usage or market-share data.

## Second delivery on dev

Thirteen of the fourteen proposals below now ship on the development branch.
[DW15](BACKLOG.md#dw15--export-an-opencollection-http-directory), exporting
Bruno OpenCollection directories, remains outside this delivery. The existing
desktop OpenCollection **import** is unchanged.

| Priority | Shipped | Where to start |
|---|---|---|
| P1 | LW7, DW12, UX14, LW4, DW2 | Review URL and form credentials before sharing, link existing requests to OpenAPI, complete JSONPath keys, inspect local storage and import selected .env keys. |
| P2 | DW13, UX15, UX16, DW14, LW8 | Preview Postman v3 HTTP directories, diagnose OpenAPI definitions, check composed schemas, inherit post-response scripts and restrict individual environment secrets by HTTPS origin. |
| P3 | DW16, DW17, UX17 | Encode variable values, share selected tags through Git and complete GraphQL arguments and variables. |

See the [wiki](https://github.com/thiagomiranda3/Getman/wiki) for usage and
[CODEMAP](CODEMAP.md) for implementation details. The tables below preserve
the evidence and rationale at the reviewed revision, before this delivery.
The project continues to prioritize local processing and the
[owner's exclusions](BACKLOG.md#excluded-from-future-suggestions).

## Bruno — sharing a repository

| Workflow | Bruno | Getman at 0f9d5963 | Proposed change at review time |
|---|---|---|---|
| Move a collection between clients | [OpenCollection](https://www.opencollection.com/) uses readable YAML. Bruno also offers a [README button](https://docs.usebruno.com/git-integration/embed-bruno-collection) for Git or OpenAPI sources. | [Desktop import](../lib/core/utils/postman/migration_preview.dart) reads OpenCollection 0.1 directories and reports skipped legacy `.bru` files. Getman Web can prefill a public HTTPS OpenAPI import for confirmation. [Git workspaces](architecture/git-sync.md) use per-request JSON. | Export a portable HTTP subset with an explicit loss report (DW15). Keep the native Git format stable. |
| Share labels with a team | [Folder tags](https://docs.usebruno.com/get-started/bruno-basics/create-a-folder) inherit through nested folders and travel with the repository. | [Workspace search](../lib/features/collections/domain/logic/workspace_search.dart) understands inherited tags. Labels live in the local [collection library](../lib/features/collections/domain/entities/collection_library.dart), outside the [Git serializer](../lib/core/utils/workspace/workspace_collection_serializer.dart). | Let authors publish selected labels and keep personal tags local (DW17). |
| Supply a local variable | Bruno reads a [collection .env](https://docs.usebruno.com/secrets-management/dotenv-file) and supports [one-time prompts](https://docs.usebruno.com/variables/prompt-variables). | [Smart Paste](../lib/core/utils/smart_paste.dart) recognizes pasted assignments. [Prompt inputs](../lib/features/tabs/domain/logic/one_time_input.dart) support `{{$prompt:OTP}}` on HTTP send. The [directory reader](../lib/core/utils/postman/bruno_directory_io.dart) skips dotfiles. | Let the user pick a file, review collisions and import selected keys (DW2). Keep repository import separate from access to local secrets. |

## Postman — migration, credentials and repeated work

| Workflow | Postman | Getman at 0f9d5963 | Proposed change at review time |
|---|---|---|---|
| Bring a collection from disk | [Collection schema 3.0](https://learning.postman.com/docs/use/use-collections/collections-schemas) uses multiple YAML files. [Collection download](https://learning.postman.com/latest-v-12/docs/getting-started/importing-and-exporting/exporting-data) still offers v2.1 JSON. | [Postman v2.1](../lib/core/utils/postman/postman_collection_mapper.dart) supports strict import, export and a separate [reviewed import](../lib/core/utils/postman/migration_preview.dart) that lists omitted hooks. Bruno YAML has a different schema. | Support a v3 directory preview (DW13). Use v2.1 download as the current migration path. Never execute imported code. |
| Share without exposing credentials | Postman [checks collection exports](https://learning.postman.com/latest-v-12/docs/getting-started/importing-and-exporting/exporting-data) and supports [allowed domains per vault secret](https://learning.postman.com/latest-v-12/docs/use/postman-vault/manage-vault-secrets). | [Credential review](../lib/features/collections/domain/logic/credential_review.dart) checks auth and known headers. The [workspace writer](../lib/core/utils/workspace/workspace_collection_serializer.dart) also serializes URL, disabled parameters and form fields. [mTLS bindings](architecture/network-and-cookies.md) select certificates by host and port. They do not restrict variable substitution. | Check structured query and form credentials first (LW7). Later let users restrict individual secrets by destination (LW8). |
| Understand local protection | [Postman Local Vault](https://learning.postman.com/docs/use/postman-vault/postman-vault-secrets/) stores secrets separately. | Getman's [optional vault](architecture/persistence-hive.md#optional-local-vault) protects collections, environments, editor metadata and pending restores after activation at restart. Tab contents, history, cookies, settings, journals and external Git files remain outside that scope. | Show actual coverage, counts and safe cleanup options in Settings (LW4). |
| Reuse behavior across a folder | [Shared scripts](https://learning.postman.com/docs/tests-and-scripts/write-scripts/intro-to-scripts) run before requests and after responses. | Getman inherits auth, headers and [pre-request hooks](architecture/scripting.md#folder-pre-request-and-post-response-hooks) with local approval. Post-response scripts belong to the request. | Share a post-response check across a folder and label its results by source (DW14). |
| Find fields in a response | [JSONPath suggestions](https://learning.postman.com/docs/use/send-requests/response-data/responses/) come from response keys. | [Projection](../lib/core/utils/json_path.dart) supports quoted keys, indices and wildcards. The [dialog](../lib/features/tabs/presentation/widgets/response/json_projection_dialog.dart) expects a typed expression. | Suggest keys while typing `$.orders[*].` and insert valid escaping (UX14). |

## Insomnia — working with an API contract

| Workflow | Insomnia | Getman at 0f9d5963 | Proposed change at review time |
|---|---|---|---|
| Connect requests to a spec | An [API collection](https://developer.konghq.com/insomnia/collections/) can hold an OpenAPI spec. Postman also documents [collection and specification sync](https://learning.postman.com/docs/design-apis/sync-specifications-reference/). | [Operation links](architecture/collections.md#migration-previews-and-openapi-links) are local to new imports and backups. [Selective sync](../lib/core/utils/openapi/operation_sync.dart) keeps local edits and detaches removed operations. Older collections and fresh Git checkouts lack those links. | Attach a local spec to an existing collection after reviewing matches (DW12). Preserve request IDs and edits. |
| Diagnose an invalid definition or response | [Insomnia](https://developer.konghq.com/insomnia/api-specs/) provides spec linting. This checks the definition itself. | [Import warnings](../lib/core/utils/openapi/collection_builder.dart) cover conversion problems. Separately, [response checks](../lib/core/utils/openapi/response_contract.dart) use status, media type and a bounded JSON Schema subset. Composition keywords remain unchecked. | Point to duplicate operation IDs and missing local references before import (UX15). Check composed JSON responses separately (UX16). |
| Work with GraphQL | [Insomnia](https://developer.konghq.com/insomnia/graphql/) uses introspection for completion, documentation and diagnostics. | Getman [loads a schema on demand](../lib/features/tabs/domain/logic/graphql_schema.dart). The [editor](../lib/features/tabs/domain/logic/graphql_completion.dart) suggests nested fields and warns about unknown fields but skips arguments and fragment spreads. | Suggest argument names and required variables using the loaded schema (UX17). Keep network access explicit. |
| Reuse dynamic values | [Template tags](https://developer.konghq.com/insomnia/template-tags/) include prompts, encoding and data extraction. [Import formats](https://developer.konghq.com/insomnia/import-export/) include JSON v4 and YAML v5. | Getman imports Insomnia YAML v5, converts simple references and reports unsupported tags. [Built-ins](../lib/core/utils/environment_resolver.dart) cover random values, dates and prompts. | Offer explicit local transformations for common values (DW16). Keep complex plugin tags visible in the migration report. |

## What to retain and how to verify the priorities

Keep [Git review and field-level conflict resolution](architecture/git-sync.md),
[Playground, Time Machine and response comparisons](architecture/tabs-and-panels.md),
and opt-in introspection. These let a developer review changes, try a request
and recover an earlier version locally. Additional hosted infrastructure is
unnecessary for these workflows.

Use these scenarios to evaluate the first three changes before release.
They are proposed acceptance checks, not results of the current test run.

1. **Share a collection.** Put a dummy token in a repeated query parameter,
   a disabled row and a text form field. Review both a Git mirror and a
   Postman export. Neither artifact nor the report should contain the literal.
2. **Join an existing project.** Clone a workspace with a locally edited
   request, attach the team's spec and change one upstream response schema.
   Verify the contract becomes available without creating a second request
   or overwriting the local edit.
3. **Explore a large response.** Use an array with missing properties, JSON
   nulls and keys containing dots. Complete a projection, copy the result
   and reopen the original response. Verify limits and the original body.

## Delivered in the first comparison

All 16 items landed in [0f9d5963](https://github.com/thiagomiranda3/Getman/commit/0f9d596330070b677da8e1a998f29d3d283c3f59).
Their IDs stay reserved.

| Area | Delivered items |
|---|---|
| Folder behavior | H5 auth, H6 headers, DW11 pre-request scripts |
| Migration | DW7 Postman preview, DW8 Bruno OpenCollection import, DW9 Insomnia YAML v5 import |
| Privacy | LW1 local vault, LW6 credential review, UX12 prompted inputs, H7 per-host client certificates |
| OpenAPI | DW4 drift preview, UX9 selective updates, UX8 response checks, DW10 README links |
| Editors | UX5 JSONPath projection, UX13 GraphQL suggestions and diagnostics |
