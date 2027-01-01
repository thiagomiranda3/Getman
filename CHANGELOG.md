# Changelog

All notable changes to **Getman** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.42.0] - 2027-01-01

### Fixed

- Leaving an editor, selecting text or opening Find on a touch screen
  no longer leaves a blinking insertion point behind. Quick typing
  still makes the cursor visible.
- On iOS, moving the cursor to the edge follows the scrolling document.
  Releasing without moving keeps the original position. A second drag,
  closing the keyboard or switching tabs ends any earlier gesture and
  preserves the next typed character.
- With a physical keyboard on Android or iOS, **Ctrl+Enter** reaches Send.
  Backspace and Enter leave read-only responses alone. The input method
  keeps control of character conversion.

## [1.41.0] - 2027-01-01

### Fixed

- **PARAMS** and **HEADERS** remember a value typed before its key
  when you change panels, open many tabs, resize the window or save a
  new request for the first time. The unfinished input stays local.
- **Bulk edit** keeps the selected text and unfinished lines when the
  underlying entries still match. Typing a value without a key no
  longer rewrites the URL or overwrites a pending header change.

## [1.40.0] - 2027-01-01

### Fixed

- Clicking outside **FOLDER DEFAULTS**, **VARIABLES** or **EDIT DESCRIPTION**,
  using Back or pressing **Esc** asks before discarding a changed draft.
  **KEEP EDITING** has focus. Unchanged dialogs and an explicit **CANCEL**
  close directly.
- Saving a different folder setting keeps the original line endings of
  an unchanged script.

## [1.39.0] - 2027-01-01

### Changed

- Screen readers can read the visible text in the **PRETTY** and **RAW**
  editors on demand. Scrolling updates the excerpt. Folding a section
  hides its contents.
- The URL, request name, sidebar, command palette and open tab search
  fields keep their accessible names while you type. Sending and a failed
  copy each have one status announcement.
- In a short cookie manager, the retry notice and filter scroll separately
  from the results. **Shift+Tab** from the filter reaches **Retry** even
  after scrolling. Retrying keeps your filter, selection and list position.

## [1.38.0] - 2027-01-01

### Fixed

- Closing a tab leaves the keyboard in the search box, another editor
  or an open dialog if you have already moved there. Switching tabs
  deliberately still restores the selected editor.
- Quickly switching back to a visible tab stops the previous scroll.
  Scrolling or dragging the strip keeps control of its position.
- After **CHECK FOR UPDATES**, an optional result waits in Settings if
  you return to work. Active checks show errors and up-to-date messages
  beside the button. Required signed updates still ask for consent.
  In Sparkle builds, repeated clicks during native startup open only
  one interactive check.

- **Bulk edit** preserves saved fields without a name, even if you
  clear every visible line. Use **Edit as rows** to see or delete those
  entries. Changes to disabled parameters leave the original URL intact.

## [1.37.0] - 2027-01-01

### Changed

- Close the original GET sample without a warning or skip it in **Save
  all**. Editing it still protects your work. The original can still be
  saved to a collection on its own. A copy, a manually entered address
  or an existing tab from an older version keeps the usual checks.
- An empty response pane asks for an address before suggesting Send.
  Empty panels keep **NEW REQUEST** and available recovery actions
  reachable with large text. On the web and in phone layouts the New Tab
  controls no longer advertise a desktop shortcut.
- The command palette keeps the search box in place as results change.
  Empty searches suggest what to try in the palette, collections or
  history. If Getman cannot verify an empty collection list, it explains
  the problem and makes Retry available in the drawer.

### Fixed

- Editing a neighboring field keeps imported headers and disabled
  parameters that have no name. Entering a value before its name still
  keeps the draft local until you give it a name.

## [1.36.0] - 2027-01-01

### Fixed

- Duplicate, move and delete target the selected row even after an
  imported header or a disabled parameter with an empty name. **UNDO**
  can restore that original nameless entry.
- If you edit a row while holding a button, releasing it leaves
  the new text and its visibility alone. Choosing **Recent values**
  from an earlier edit also keeps the newer value.

- Keep the highlighted URL or variable in view when navigating, changing
  the filter, increasing text size or scrolling near a window edge.
- If you scroll the highlight completely out of view, the first acceptance
  key reveals it. A separate press accepts it. Clicking a visible row works
  directly. A click on a replaced suggestion cannot select the new row.
- **SWITCH ENVIRONMENT** shows your active choice when it opens.
  If a choice changes or disappears, review the updated list before
  switching. **Tab** reaches **CLOSE** and **Esc** cancels.

## [1.35.0] - 2027-01-01

### Fixed

- Pressing Escape in Find returns to the code editor. A dialog around
  the editor stays open. While composing text, the input method gets
  Escape first.
- In a split request, Tab moves across the section tabs before visiting
  body types or script controls. The editor keeps your caret when you
  move back to a control.
- Right-click actions in code editors work even when you pause before
  releasing the mouse. Press Escape to dismiss the menu and keep your
  selection. Replacing the document cancels a pending menu click.

## [1.34.1] - 2027-01-01

- On macOS, Getman follows a moved workspace folder when the system
  can still identify it. If access fails, work locally and choose the
  folder again in **Settings**. Reusing the old path for another folder
  can no longer redirect a workspace import, mirror or Git operation.
- A failed preference write after a move leaves the editor available.
  Choose **Retry** to save the new location.
- A missing or unreadable workspace and invalid JSON now have separate
  recovery instructions. Both leave the local copy intact.
- Switching folders or choosing **DISCONNECT** stops using the old
  folder immediately. If saving preferences fails, Getman protects local
  edits and imports from the old folder on restart. Choose **Retry**
  to finish saving the change.

## [1.34.0] - 2027-01-01

- Delete a parameter or header and choose **UNDO** within five seconds.
  Getman remembers the row, its position and its checkbox, including
  repeated parameters. Switching tabs or opening **Bulk edit** keeps
  the action tied to the original request. A newer replacement wins.
- Environment and collection variables and folder headers have local
  **UNDO** actions. A recovered secret stays masked. Changing the window
  width preserves the current draft, focus and pending action.
- Duplicate variable names stay editable with a message beside the key.
  Saving waits for distinct names. Folder defaults validate header names
  before saving and keep edits when you move between sections.
- Clearing an environment variable name during an edit keeps the saved
  row. Leaving with an unfinished name lets you choose **KEEP EDITING**
  or **DISCARD**. Deleting a row remains a separate action.

## [1.33.0] - 2027-01-01

- Change a method, body type or authentication setting immediately after
  typing. Each edit preserves changes to other parts of the request and
  the current collection link.
- Form and authentication fields keep the caret, selection and composed
  text during rapid edits. Restoring a request still replaces changed fields.
- Checking, moving or duplicating a query parameter or header uses the
  latest row values. Repeated parameters can have independent checkboxes.
- An old close confirmation can no longer close a tab you reopened or
  edited, even if you undo that edit while a save or animation finishes.
- If you cancel a scheduled backup restore, Getman waits for cancellation
  before quitting or updating, even after you leave Settings. If it cannot
  confirm the cancellation, the update stops and you can stay to retry.

## [1.32.0] - 2027-01-01

### Fixed

- **Cut** in a code editor waits for the clipboard to accept the text.
  With the caret on a folded line, it removes just that line. The hidden
  lines stay in the document. **Undo** restores the fold in one step.
- A delayed **Paste** or **Cut** leaves a new selection, edit or tab alone.
  Pressing **SEND** during a pending edit cannot send the previous contents.
  Check the draft and press **SEND** again when ready.

### Changed

- Moving the caret, selecting text, using Find or folding code keeps
  **Redo** available. A new edit starts a new history from that point.
- Typing after a caret move or replacing selected text now has its own
  **Undo** step. Consecutive typing on a line and input method composition
  stay grouped.
- Holding **Backspace** or **Delete** on one line creates a single
  **Undo** step. Separate presses, deleting a selection and joining
  lines have their own steps.

## [1.31.0] - 2027-01-01

- Reopening Settings during a backup check shows that check in progress.
  A second restore can no longer overtake it. If cancellation fails,
  Getman tells you the restore is still scheduled and leaves **Cancel
  pending restore** available.
- Import confirmation waits for local saves. If part of an import only
  made it into this session, choose **Retry** to finish saving it. Skipped
  files are still reported. Git synchronization is tracked separately.
- Changing the source discards an outdated preview. A cancelled picker
  stays quiet and a repeated click cannot submit the same preview twice.
- Import, attachment and OpenAPI sync cannot write to a workspace or
  branch loaded after the review started. A rejected OpenAPI import
  keeps your preview available so you can recover pasted text.
- OpenAPI import, attachment and sync now explain invalid YAML in your
  language, with a line and column when available. The notice leaves out
  source lines and private details from the file picker.

## [1.30.5] - 2027-01-01

### Fixed

- Disconnecting an MCP request, closing its tab or changing protocols
  stops outstanding local reads. An error while releasing a stream no
  longer replaces an answer that arrived successfully. The server may
  still finish work it already received.
- Closing Getman releases live connections together and prevents a
  queued reconnect from opening another session during shutdown.
- Getman stops reading an SSE response after a rejected request or a
  disconnect. A stray message or a second close can no longer hide the
  reason a WebSocket or SSE session ended.

### Performance

- Long lines in SSE events and streaming MCP replies no longer require
  scanning the same text again with every incoming chunk.
- WebSocket and SSE logs keep the newest 500 entries even during a
  burst, without holding every message until the next screen update.

## [1.30.4] - 2027-01-01

### Fixed

- A failed library read no longer allows the next tab group or snippet
  change to overwrite the saved library. Choose **Retry** while keeping
  the rest of the workspace open.
- A failed save keeps the latest group and snippet edits available.
  Quitting, updating and creating a backup wait for those edits.
  A late error from an older save no longer reports a newer save as lost.
- **Edit snippet** keeps your draft if someone updated the saved text
  while you were typing. Save it under another name to keep both.
  **UNDO** stays in **Snippet library** and protects a newer snippet
  with the same name.

## [1.30.3] - 2027-01-01

### Fixed

- A click held through a response change no longer copies or saves the
  new result. Reopen **More actions** to act on the current response.
  This also protects a response selected in the timeline and a tab
  reopened with the same name.
- **Compare response** no longer opens over another request if you
  switch tabs while the comparison runs.
- In **HEADERS** and **COOKIES**, releasing a copy button after filtering
  no longer copies a different row. A refresh with the same result keeps
  keyboard focus and scroll position.
- The **ARCANE QUEST** theme lets a response measurement move below
  its label when enlarged text needs the space.

## [1.30.2] - 2027-01-01

### Fixed

- **Delete permanently**, **CLEAR ALL**, **Restore** and **UNDO** act on
  the items you reviewed in Trash. If a selected item is restored and
  deleted again during confirmation, review the list before trying again.
  Items added later stay in Trash.
- Deleting a request again saves its latest copy before updating the
  collection on disk. Removing another copy from Trash keeps the tags
  and ordering of items still in the collection or in Trash.
- Saving an older smart collection no longer replaces a newer query
  silently. Keep your edits and choose another name when prompted.
  **UNDO** stays inside the dialog and respects a new filter using
  the same name.

## [1.30.1] - 2027-01-01

### Fixed

- An action you started in another workspace can no longer open, move,
  delete or mark a collection item with the same ID in the current one.
  This includes a drag in progress, a phone menu, a search result and
  saved examples. The command palette keeps your query and asks you to
  choose again when the workspace changes.
- **Save as example** keeps the response you chose while you name it.
  If the original tab closes or its linked request disappears, the name
  stays in the dialog and you no longer see a false success message.
- If you change workspaces while naming a folder, editing tags, renaming
  an item or changing folder defaults, variables or a description, the
  draft stays in the dialog. A missing parent no longer turns a new
  subfolder into a top-level folder.

## [1.30.0] - 2027-01-01

### Changed

- Open supported URL-encoded .http and .rest bodies as editable Form rows.
  Repeated names, empty values, literal plus signs and template references
  survive export and import. Keep other encodings as raw body text.

### Fixed

- Keep repeated form fields and empty values in generated code. Ignore
  unfilled file slots and insert a query API key before the URL fragment.
- Pasting generated cURL keeps literal multipart text and raw bodies that
  start with an at sign. It also recognizes the script omission comment.
- Preserve line endings in inline HTTP bodies. Reject ambiguous export
  lines that would split a request or silently change its headers.

## [1.29.0] - 2027-01-01

### Changed

- Reopening the sidebar or resizing the window keeps the chosen section,
  filter, text selection, expanded folders and reading position for this
  session. Reopening the drawer leaves the keyboard closed.

### Fixed

- History actions such as Undo and Retry stay accessible above the open
  drawer and after closing it. Full-screen confirmations keep other actions
  behind the dialog.
- A failed cookie removal now distinguishes the live session from the saved
  copy. Retry in the manager or Network settings without removing cookies
  received in the meantime. A changed selection asks for review.

## [1.28.0] - 2027-01-01

### Changed

- A JavaScript line longer than 2,048 UTF-16 units stays editable
  without syntax coloring. Shorter lines keep their highlighting.
- Large JSON pastes give the browser time to handle input while Getman
  learns field names. Changing one count updates just that record.
- Tab through the body types, **Bulk edit** and **Edit as rows**. A visible
  outline marks keyboard focus. Enter or Space activates a choice once.
- Switching from Multipart to Form keeps attachments for the return trip.
  Form shows text rows only. Deleting a field offers Undo for five seconds.

### Fixed

- Editing an address or changing environments rechecks unresolved names
  without repeatedly scanning an unchanged large request body. Restoring
  a medium-sized document with no variables in the browser skips an
  unnecessary background check.
- Completing a variable inside an existing name keeps its braces and the
  rest of the URL. Returning from a dialog or another tab preserves the
  selection in request fields.
- A delayed file selection can no longer replace an attachment after an
  edit, deletion or tab switch. Cancellation keeps the original choice.
- Form warnings, variable prompts and exports now follow the visible rows.
  MCP suggestions wait for the end of a variable name when accepting one
  in the middle would leave part of the old name behind.

## [1.27.0] - 2027-01-01

### Changed

- In small MCP panels, scroll horizontally through tools and vertically
  through the form. Resizing preserves the selection and draft.
- Use **F6** to leave a code editor or **Shift+F6** to move back. Tab
  still indents editable code. Read-only text supports plain Tab.
- Moving a connected tab or switching panels keeps its connection,
  unsent WebSocket message and MCP argument drafts. Each MCP tool keeps
  its own text and selection in memory for the current session.
- An MCP tab runs one tool call at a time. Other tabs remain independent.
  A failed call leaves a previous result clearly labeled.

### Fixed

- Changing workspaces or reloading collections retires the previous
  deletion notice. An old **UNDO**, folder confirmation or pending save
  cannot change a replacement collection, even if it contains identical
  requests. Explicit restores from **Trash** remain available.
- Saving checks the open tab and collection again. Closing and reopening
  a tab during a save keeps the new draft separate. If a copy was
  saved but could no longer be linked, Getman tells you where it went.
  Cmd/Ctrl+S includes the latest typing before checking for changes.
- Applying or merging a Playground copy and restoring a version
  preserve newer edits on the affected tabs. **DISCARD** checks the
  copy you reviewed. A delayed close leaves your next tab selected.
- **CLEAR** in Request Time Machine keeps all versions if the list
  or request changed. Check the refreshed list before trying again.
- Switching away from a focused read-only response on Android or iOS
  leaves no pending cursor blink. You can still select the text.
- For a live text response without a usable Content-Length, **SIZE**
  uses the bytes received by the decoder. This avoids a second copy of
  a large body and keeps Latin-1 and malformed input sizes accurate.
- WebSocket waits for the handshake before allowing messages. Cancel a
  pending attempt without losing the previous log or unsent message.
  Holding an activation key or releasing after a connection changed
  cannot reconnect a session by accident.
- Closing a tab or changing its protocol retires the old connection.
  Reopening cannot restore a socket, handshake, stream or tool result
  from the previous session.
- Disconnect disables sending immediately, even when the connection
  takes time to close. A rejected WebSocket send keeps the text.
  Changing tools while a call runs cannot put its result under another
  tool's arguments.

## [1.26.0] - 2027-01-01

### Changed

- Follow the outlined command selection with the keyboard, with large
  text or on a narrow screen. The selection is available to screen readers.
  Resizing keeps the active search. Pressing the arrow keys and Enter
  during a large search follows your choice as soon as the results arrive.
- Refining a collection search reuses unchanged rows. Renaming a request,
  updating tags and reordering imported folders refresh the results.

### Fixed

- **REVERT CHANGES** leaves a newer draft or a changed saved request
  alone if either changed during confirmation. Closing and reopening
  a tab invalidates the old choice.
- Duplicating a Request Playground keeps the new tab temporary and
  preserves the original folder variables. Earlier versions made a
  regular tab. Review existing copies, sends and backups separately.
- Saving a description, folder defaults or variables checks what changed
  since you opened the dialog. If the same settings changed elsewhere
  or the item disappeared, your draft stays open. A rename or unrelated
  edit can still go through.
- Opening a saved request from the command palette uses its current copy.
  When a destination disappears, the palette refreshes the results and
  keeps your search open. Choose again to open a replacement. Commands
  tied to a different draft or split stop safely.
- Holding Enter, pressing both Enter keys or clicking during dismissal
  can no longer run a command twice. Confirming text with an input method
  leaves the command palette open.

## [1.25.0] - 2027-01-01

### Changed

- Read a response as soon as it arrives, even while a post-response script
  is running. Stop ends the script and keeps the HTTP status, body and
  timeline entry. A stopped script is labeled separately from a cancelled
  request.

### Fixed

- Repeated sends keep the response controls and reading position steady
  as the time and size grow, including with wide fonts and larger text.
- Ctrl+Tab keeps edits and commands out of the previous tab until you
  choose where to go. Starting the preview dismisses pending decisions
  about a paste or a send, even if you cancel the preview with Esc.
- Pasting multiline headers or JSON into the HTTP address in a browser
  opens the usual Smart Paste review. Ordinary addresses still use native
  paste. Focusing a different editor cancels a delayed paste even if you
  return to the original field.
- A delayed paste respects new edits, the URL selection and tab changes.
  Sending while the clipboard is still loading leaves the request unsent.
  Review the result and send when ready.
- Preflight and one-time input prompts leave a different editor or dialog
  alone. If a required input could not open, the original tab says
  Not sent. The last HTTP response remains available.
- JSON syntax feedback uses the editor language. The web editor and
  preflight now point to the bad token even when the browser omits its
  location. The advisory leaves request fragments out of error messages.

## [1.24.0] - 2027-01-01

### Changed

- Open an entry in History or the command palette to read its saved
  response without sending the request again. An unlinked tab marks the
  preview and tells you when response capture was off.
- See an HTTP result while Getman finishes recording it. If the local
  write cannot be confirmed, History shows a dismissible notice.
- Switching between Pretty, Tree and Raw reuses the work for the current
  response. Closing Find in a large expanded body keeps your reading position.

### Fixed

- If only response metadata was saved, the viewer explains why the body
  is unavailable and disables actions that need it. The summary, timeline
  and Insights show a dash if the size is unknown. Status, headers and
  timings remain available.
- A late formatting result or selection from an old preview can no longer
  replace the current response. Read-only loads clear the editor's Undo
  history. Request editing still supports Undo and Redo.
- Copy and Save in Raw preserve original line endings. A preview stops
  before a split character or CRLF.
- Empty responses show zero bytes even if a HEAD or 304 header describes
  a larger file. Unavailable bodies explain the cause. The MCP server
  also distinguishes missing data from a genuinely empty response.
- Editing a URL after a send no longer changes the response preview
  or file extension. Hiding an audio or video preview pauses playback.
- Closing a PDF or switching to Raw releases its native document. When
  inline rendering is unavailable, including on Windows, use Save to file.
- The large response banner keeps the same byte count as the summary.
  It says ORIGINAL TEXT when formatting leaves the virtualized text
  unchanged. Select All followed by Copy in Chrome's context menu covers
  the whole preview, including lines outside the viewport.
- JSON formatting preserves number spelling, escapes and repeated keys.
  Deep or excessively large output leaves the original text available.
- Long lines in body, response and script editors keep emoji intact at
  the display limit. Typing next to the ellipsis leaves hidden text intact.
- Switching to another window while typing a history limit keeps the draft.
  An incoming result uses the confirmed limit.

## [1.23.0] - 2027-01-01

### Changed

- Review the local folder, branch and remote names before importing or
  writing collections. A change during review asks you to check again.
- Automatic Git checks wait while the window or Collections view is
  inactive. They ask Git and supported credential helpers to avoid
  interactive sign-in. Manual Fetch keeps your regular sign-in flow.
- When the web app takes a moment to open, it shows a short message.
  A loading failure offers **Try again**. The installed app supports both
  portrait and landscape.
- Matrix keeps its rain moving at the same pace while skipping invisible
  glyphs and unnecessary screen updates when the pointer is still.

### Fixed

- The web app can start from a local web server when access to the
  external CanvasKit and Roboto servers is blocked. The bundled shortcut
  symbols also work before the theme fonts finish loading.
- Quitting while Getman reads a connected folder no longer loses a local
  edit made during that read. An edit at the exact moment the import
  arrives is protected too. Sync pauses until you review the two copies.
- Changing branches while STASHES is open stops a pending POP. Check the
  branch and reopen STASHES to apply your changes there.
- Closing Settings or opening another screen during a folder check
  discards that choice. The preview cannot reopen over your next task.
- When an action waits behind a background check, Getman verifies its
  destination again. A stale menu or a failed check leaves the operation
  for you to retry. Resuming checks local status before fetching.
- A late Git result from a previous workspace can no longer open an
  unrelated error or reload another folder. Reopening the sidebar keeps
  the five-minute wait between fetches.

## [1.22.0] - 2027-01-01

### Changed

- Save all includes your latest keystrokes and counts requests after
  the local write succeeds. If open copies disagree, the other requests
  still save. Use Save in the tab you want to keep.
- Selecting an already visible request keeps the collection tree still.
  Partially hidden rows move just enough to come into view.

### Fixed

- Opening a saved request looks for an exact match across panels. If
  only an edited version is open, you return to that draft.
- Closing a panel or a group waits for local storage even when another
  tab has the same edits waiting to be written.
- Each audio or video preview uses a separate temporary file. A slow
  preview can no longer replace a newer one. Closing a player releases
  it before cleanup and leaves other active players' files alone.
- An MCP request to close a tab checks that the request is still saved
  and the tab still belongs to the same panel. Changes made while waiting
  keep the draft open.
- If the saved request changes during review or while a save waits,
  the editor stays open and the newer version is preserved. Other
  requests in Save all can still finish.
- Cancelling a new name keeps the old link available for Undo. Confirming
  a separate copy gives it independent revisions and script approvals.
- Closing tabs or a panel checks that the choices you reviewed still apply.
  If saving fails, your draft stays open. Close saved tabs also keeps
  newly opened tabs and edits made while waiting for a save.
  Reopening restores the positions of the closed tabs around the ones left
  open and activates a matching draft if one already exists.
- Moving to a folder that disappeared leaves the original request in place.
  The command palette ignores clicks and keystrokes aimed at stale results
  while the search changes.

## [1.21.0] - 2027-01-01

### Changed

- Keep the latest settings and environment edits available after a local
  save fails. Retry from the warning. Backups, updates and quitting also
  check pending edits. Retrying a save never runs a script again.
- If the history stream stops, keep the current list and filter visible
  while you reconnect. Failed removals and restores explain what to do.

### Fixed

- The history sidebar respects your current response settings even if a
  preference could not be saved. Turning response capture off during a send
  also applies to that send. Turning it on takes effect on the next send.
- Undo restores the environment that was actually removed, including script
  changes made during confirmation. It respects a later selection.
- Clearing history keeps later sends. A failed replacement keeps the
  previous record, and trimming accounts for the original send time of
  restored entries.
- Recover tabs after an interrupted move between panels. Each tab reopens
  in one panel even when only part of a move reached storage.
- If you edit or paste a different request while holding Send, releasing
  the button no longer sends the changed request.
- Keep local edits made during a workspace read, even when you close
  Settings. Prevent a first export or later sync from overwriting a
  separate workspace inside the selected folder.
- Check that Pop and Drop still refer to the selected stash after a list
  refresh. If the entry has changed, review the list and try again.
  Both actions remain reachable in narrow windows with enlarged text.

## [1.20.0] - 2027-01-01

### Changed

- Search long requests and responses while keeping the full match count.
  The editor highlights the visible matches. If more than 512 fit on the
  screen, it highlights just the current match. All results stay reachable.
- Keep typing in large JSON requests while suggestions and search results
  update. Jumping to a result inside a folded block reveals that result.

- On narrow panes, Find moves the navigation buttons below the query if
  there is room. Screen readers can identify the controls and the current
  match count.

### Fixed

- A revealed variable on a hover card disappears when you switch tabs,
  change the value, open another dialog or leave the window. Press Esc
  in the field to dismiss the card without losing your selection.
- Searching a long response brings the highlighted text into view. A
  manual fold stays closed until you navigate to a hidden result. An
  automatic search refresh keeps Redo available after Undo.
- The editor's search and replace shortcuts both focus the visible Find
  field, keeping your next keystrokes out of the selected body.
- When a response switches between the editor and the large-text preview,
  Find keeps your query and selection. It leaves the focus in the field
  you are editing and stays closed if you dismissed it. Unicode text keeps
  the same highlights across both views. Switching to the JSON tree and
  back also resumes a search you just typed.
- Rapid edits to the URL, GraphQL query and variables preserve each other.
  A late formatting result cannot overwrite newer edits. Formatting an
  unchanged body preserves the cursor and undo history. Undoing an edit
  while formatting is still running leaves Redo available.

## [1.19.4] - 2027-01-01

### Fixed

- A press that starts on CANCEL cannot turn into a second POST if the
  response arrives before you release the button. The keyboard focus stays
  on the button. Holding Enter, keypad Enter or Space activates it once.
- Holding the send or close shortcut performs the action once. Release and
  press again to repeat it. Tab and panel cycling still accept held keys.
  A held Enter after choosing an address leaves the URL ready to edit.
- Reopening History through the sidebar, command palette, Universal search
  or MCP keeps the old response out of the new request, its duplicates and
  collection saves. A response preview stays in memory for this session.
  Clearing History leaves open tabs readable. Existing copies created by
  older versions remain in their tabs, collections or backups.

## [1.19.3] - 2027-01-01

### Fixed

- Saving a linked request or editing a collection while Git changes the
  workspace keeps your edit in Getman. Sync pauses before an automatic
  reload could overwrite it. The files in the folder stay separate until
  you choose which copy to keep.
- If Git is rewriting the workspace, Getman asks you to try choosing or
  reloading a folder again later. Switching branches during an import
  also leaves the folder and import untouched.

## [1.19.2] - 2026-12-31

### Fixed

- Export as API docs checks the current collection and environment before
  preparing the file and again before opening the save panel. If a variable
  became secret while the dialog was open, its old value stays out of
  environment substitution. Review literal values and response examples
  before sharing.
- Cancelling that save panel keeps your choices. A failed save leaves
  the dialog open with a localized message. The browser reports a download
  request. Save errors and warnings omit raw file and platform details.
- Closing the environment editor while choosing a .env file discards
  the pending selection. A change to a selected value, lock or restriction
  during review requires another look before any variables are replaced.

### Changed

- Generate code explains that copies can contain resolved values and
  credentials. Scroll a long preview with **COPY** and **CLOSE** in reach,
  including with larger text. A failed conversion clears the previous copy.

## [1.19.1] - 2026-12-31

### Fixed

- A secret variable keeps its lock when you rename it in an environment
  or collection, even through a blank or temporarily duplicated name.
  Renaming hides a revealed value again. Two quick lock clicks on
  different rows now apply to both.
- A replacement typed into a masked field stays masked if a script
  removes the old value during editing. Reopening the workspace and
  exporting to Postman respect the updated lock.

### Check previously renamed variables

- Earlier edits may have cleared a lock without deleting the value.
  This update cannot infer which variables previously had a lock.
  Review the flags before sharing exports and mark those variables
  secret again if needed.

## [1.19.0] - 2026-12-31

### Changed

- Resize panes with the arrow keys, cancel a drag with Escape and scroll
  long tab strips with a trackpad. Hover hints leave the way clear for
  clicks, scrolling and text selection.
- Response headers and cookies keep their values readable in narrow panes
  and at larger text sizes. Improved contrast for controls, status labels
  and selected items across all 19 themes.
- Animated backgrounds pause while you type, select text or scroll. They
  ease back in after two quiet seconds. Switching away pauses the artwork
  and waiting indicators while requests continue.

### Fixed

- Switching themes keeps unfinished parameter values, JSON tree searches
  and text selections. Returning from a menu preserves the selected part of
  a search query.
- Edits to adjacent rows and window resizing keep the active input and
  composition intact. Pressing Enter immediately after editing the URL
  sends the latest text.
- A pending tab close follows the tab across panels and keeps it open if
  you edit it before the close animation finishes.
- Switching panels preserves URL selections, body cursors and scroll
  positions. Reopening a tab closed during a send shows the last result
  without restarting the request.
- Disabled headers stay attached to the right key while editing nearby
  rows or restoring an earlier revision.

## [1.18.0] - 2026-12-31

### Changed

- Connection failures explain what happened in your language and include a
  diagnostic code you can copy. HTTP error responses keep their bodies,
  headers and inspection tools.
- Preflight warnings identify the affected request section. Select one to
  return to that editor. Changing requests while a check runs invalidates
  the pending approval.
- The response header indicates when you edited the request, switched
  environments or cancelled a later send. The timeline shows the environment
  used for each send in the current session.

### Fixed

- A draft row without a key can no longer hide a completed response or
  make a cancelled request look active again.
- Viewing an older result no longer mixes it with the latest script output
  or changes which response opens after a restart.
- Failed saves keep your latest tab and collection edits available to retry.
  If the local and shared copies diverge, Getman pauses folder sync so you
  can review them. A failed read no longer looks like an empty workspace.
- When saving fails, you can stay in Getman instead of quitting. Updates
  wait for your work to be saved before closing the editor.

## [1.17.0] - 2026-12-31

### Changed

- Repeated sends keep the previous response readable and label it while
  waiting. Quick first requests skip the loading animation. On phones,
  editing during a send keeps the current section open.
- Copy buttons confirm success in place. Routine actions leave fewer messages
  behind, while errors and time-sensitive Undo actions stay accessible.
- Optional updates appear in Settings until you choose to review them.
  Manual checks and required updates still prompt you.
- Focus returns to editing after menus and dialogs. Cmd/Ctrl+L selects the
  URL. Switching between many open tabs preserves editor positions.
- The JSON tree keeps matching branches, filters and reading position across
  sends. Large response searches follow the new text and keep the match
  number where possible.

## [1.16.0] - 2026-12-20

### Added

- Try Axiom 3D, the nineteenth theme. Preview your appearance settings
  with a local example that never sends a request.
- Combine method, URL and status terms in history search. Filter cookies
  by name, domain or path and reveal one value at a time.
- Close panels from the compact tab switcher, with a prompt for unsaved work.

### Changed

- Improved contrast, menus and settings layouts across themes and window
  sizes. Resizing keeps active editors and tab search in place.
- Response comparisons show clearer status indicators. Header and cookie
  filters stay with their own tabs, and Copy All keeps the full table.
- Cookie deletion now shows the path. Clear All is disabled while filtering.

## [1.15.0] - 2026-12-20

### Added

- Windows and Linux x64 verify signed updates, reuse matching installer
  data and check the release again before installation. The download
  dialog shows progress, average speed, estimated time and data saved.
- Numbered beta installations follow a separate signed beta feed.
  Stable installations stay on the stable channel.
- A separate offline portable build supports startup recovery with a
  private profile. It requires its own launcher and signing setup.

### Security

- Install the first trusted copy from the official release. Versions
  before 1.15.0 cannot authenticate this first transition. In-app
  verification is independent of Windows and macOS publisher checks.
- If verification fails, Getman keeps the editor open and explains
  how to retry. Standard macOS downloads still open in the browser.

## [1.14.0] - 2026-12-20

### Added

- Choose from 18 themes. Matrix joins Outrun, Sakura, Pixel Quest,
  Interstellar, Pip-Boy, Windows 95, VHS, Ocean, Lofi and Circuit Board.
  Liquid Glass now keeps request and response editors on solid backgrounds.
- Review imports and shared credentials, limit where secrets are sent,
  and inspect local storage. Use a local vault and per-host client certificates.
- Attach OpenAPI specifications, review changes and check responses against
  contracts. Use completion for GraphQL and JSONPath expressions.

### Changed

- Large documents and variable searches move more work off the UI thread.
  Getman reuses unchanged editor pages and restores workspace data earlier.
- macOS installers now come in separate Apple Silicon and Intel downloads.
  Choose `-macos-arm64.dmg` for Apple Silicon or `-macos-x86_64.dmg` for Intel.
  If upgrading from an older universal build on Intel, download the Intel
  installer manually this time. Subsequent update checks select the matching
  build. Standard macOS releases still open downloads in the browser.

## [1.13.1] - 2026-12-17

### Fixed

- Desktop update checks now use the public GitHub release page when the API
  is unavailable or rate limited. If both sources fail at startup, Getman
  silently retries once after five minutes. Your update preferences still apply.

## [1.13.0] - 2026-12-17

Getman now speaks English, Portuguese and Spanish. You can work on two
requests side by side, inspect a call, compare responses and let a trusted
local agent help diagnose a problem.

### Added

- On first launch, Getman follows the system language and falls back to
  English. Choose a language in Settings or switch back to the system default.
- Pin, group and reopen tabs, resize a split view, switch across panels
  with the Quick switcher or hide navigation in Zen mode.
- Search requests and responses with Universal search. Tag requests, save
  filters as Smart collections and recover deleted requests and folders
  from Trash.
- Smart Paste previews changes from copied input. Reuse recent values and
  snippets, trace variable references and run Developer Toolbox actions on
  selected text.
- OAuth 2.0 supports client credentials and, on desktop, authorization
  code with PKCE. Request preflight checks URLs, headers, variables and
  body inputs before sending.
- Explore GraphQL schemas, import requests from HAR archives and import
  or export HTTP requests in `.http` and `.rest` files.
- Inspect requests and timing waterfalls, follow pagination, chart
  response metrics and compare results against saved baselines.
- Browse earlier request versions in Time Machine. Try changes in a
  Playground tab and merge selected edits back into the original request.
- Create and restore password-protected workspace backups, including
  collections, environments, secrets, history and editor data.
- The desktop MCP server lets you share diagnostics for selected tabs,
  approve individual sends or pair a trusted agent across launches.
  Sharing is off by default. **Full access** includes secrets and allows
  workspace edits and sends without individual approval.

### Changed

- HTTP requests accept URLs without a scheme. Getman selects HTTP for
  local destinations and HTTPS for most public hosts. An explicit scheme
  always takes precedence.
- The command palette now offers actions for the active request and panel.
  Open it from either sidebar tab or press Cmd/Ctrl + K.
- Updated the request toolbar, sidebar and response controls across
  themes, compact windows and dark mode. Find **Compare response**,
  **Save as example** and **Copy as bug report** under **More actions**.
- Updated to Flutter 3.50.3 and migrated macOS plugins to Swift Package
  Manager. Expanded desktop and browser test coverage.

### Fixed

- Connection failures now show **No HTTP response** with the diagnostic
  message instead of reporting status zero and misleading HTTP metrics.
- Improved focus visibility and selected-row contrast. The Send button
  stays in place when it changes to Cancel.

## [1.12.2] - 2026-11-04

### Fixed

- Postman collections containing empty pre-request or test hooks now import
  successfully. Missing or whitespace-only script sources are ignored instead
  of rejecting the entire collection. Actual Postman scripts and external
  script references remain unsupported and produce an import error.

## [1.12.1] - 2026-11-03

Improved desktop responsiveness during startup, persistence and large-body
editing, with measured performance results and fixes for dialog layout.

### Changed

- The saved theme appears in a loading window before feature initialization.
  Settings still load before the first frame to avoid a theme flash; media
  playback initializes only when needed.
- Desktop feature persistence runs in a dedicated worker, including record
  decoding, migrations and serialization. Workspace file processing, large
  response text decoding and large import/export work also use workers.
  Pending saves are flushed when closing the app.
- Large RAW and GraphQL request bodies prepare in background workers on
  desktop. Large request editors and **Beautify** prepare their lines
  asynchronously, preserving undo and newer edits made while work is pending.
- Code-editor lines longer than 8,192 characters skip syntax and variable
  coloring. Lines longer than 16,384 characters display a prefix and an
  ellipsis; the complete text remains available to copy, save and send.
- **Find** in documents with oversized lines searches the complete text and
  displays a small region around each match. Close search or press **Esc** to
  return to editing. Selected text prefills this search only up to 1,024
  characters.

### Fixed

- Avoid long UI stalls when opening or searching very large minified bodies.
- Prevent obsolete asynchronous editor loads and formatting results from
  overwriting newer edits or touching disposed controllers.
- Keep dialogs within their intended width in the Glass theme, and present
  **SCRIPT HELP** in readable, scrollable sections.

### Performance measurements

On an Apple M3 Max running macOS in release mode with synthetic data, median
UI event-loop gaps during large GraphQL preparation fell from 80.2 ms to
3.4 ms, and RAW preparation from 13.1 ms to 5.2 ms (five rounds each). Opening
search on a very large single line fell from 505 ms to 6 ms in the measured
before/after samples.

These are scenario measurements, not a guarantee of zero stalls. Opening the
200,004-line fixture still showed a roughly 50 ms gap; the final optimization
round showed no consistent Dart startup improvement. Desktop workers do not
automatically provide parallelism on the web. See
[the performance report](https://github.com/thiagomiranda3/Getman/blob/v1.12.1/docs/PERFORMANCE.md)
for inputs, raw results and limits.

## [1.12.0] - 2026-10-30

Requests now support JavaScript automation with an isolated QuickJS runtime,
including JWT payload decoding, variable capture, request preparation and tests.

### Added

- **SCRIPTS** with **PRE-REQUEST** and **POST-RESPONSE** editors, per-stage
  enable controls, executable examples and built-in API help.
- **`gm` scripting API** for temporary and environment variables, request
  URL/method/body/header changes, response JSON and JSONPath access, JWT payload
  decoding, UTF-8 Base64 helpers, assertions and synchronous/asynchronous tests.
  JWT decoding reads claims; it does not verify signatures or expiration.
- **TESTS** and **CONSOLE** results with bounded logs, secret-value masking and
  clickable diagnostics that open the failing stage and source location.
- **Isolated execution** through native QuickJS workers on desktop and bundled
  QuickJS/WASM workers on the web. Scripts run offline with time, memory and
  output limits; cancellation and request ownership prevent late results from
  updating a superseded or closed request.
- **Explicit trust review** for imported or externally changed scripts.
  Script source persists with requests and git workspaces; local trust does not
  travel with shared or exported requests.

### Changed

- Request automation and assertions now use JavaScript. The unused declarative
  **Rules** workflow has been removed without migrating legacy rule data.

### Fixed

- JSON field autocomplete accepts names typed without an opening quote and
  inserts the required quotes when a suggestion is selected. Existing quotes
  are preserved without duplication.
- Sending again preserves the selected response tab when there is no script
  error. Script failures still open **CONSOLE** immediately.
- Copying or saving while JSON formatting is pending uses the current raw
  response, avoiding empty content or a previous response. Once formatting
  finishes, the full displayed text is used.

## [1.11.1] - 2026-10-29

### Fixed

- **Autocomplete on macOS now uses Option+Space**, avoiding the Spotlight
  conflict with Cmd+Space. This applies to **Complete body** and variable
  completion in the URL and other fields. Windows/Linux keep **Ctrl+Space**.
  The in-app shortcut reference and documentation reflect the new binding.
- **UPDATE NOW on macOS closes Getman after opening the installer download
  in the default browser.** Getman waits for the operating system to accept
  the link, saves open tabs, then quits. A failed browser launch or a fallback
  to the release page keeps the app open. Repeated update commands cannot
  open duplicate downloads while the handoff or shutdown is in progress.

## [1.11.0] - 2026-10-29

Body editing gains learned JSON field completion, easier variable insertion,
and live syntax feedback. This release also improves large-response handling
and fixes request cancellation, redirects, and concurrent history updates.

### Added

- **Persistent JSON field autocomplete** in JSON RAW bodies and GraphQL
  **VARIABLES (JSON)**. Getman learns property names from nested objects and
  arrays, stores local usage counts, and ranks matching suggestions by
  frequency. Only names and counts are learned, never field values.
- **Complete body** with **Cmd+Space** on macOS or **Ctrl+Space** on
  Windows/Linux. Suggestions also appear while typing; use arrow keys to
  navigate, Enter or Tab to accept, and Esc to dismiss.
- **Body variable completion** for `{{variables}}`, including environment,
  collection, and dynamic variables, with secret previews masked. Completion
  preserves existing quotes, paired braces, and surrounding JSON or GraphQL.
- **Live JSON syntax feedback** with a clickable error message showing line
  and column. Complete variable placeholders are accepted as template values;
  syntax warnings remain advisory and do not block sending.

### Changed

- Large JSON responses use a virtualized text preview, with formatting and
  search work moved off the UI thread where supported. Copy and save retain
  the complete response even when the preview is shortened.
- Response comparison performs formatting and exact line diff work in a
  background worker, with bounded memory and complexity. Responses beyond
  the inline limit still show their status and header comparison.
- CSV previews parse in chunks, retain the header and first 500 body rows,
  and count all logical rows. Rebuilds reuse the parse, and replacing a
  response immediately hides stale rows.
- Native gzip/deflate response decoding runs in a worker and stops when
  decompressed output exceeds the response buffer limit.

### Fixed

- Redirects now strip explicit credential headers whenever the scheme,
  hostname, or effective port changes, including HTTPS-to-HTTP redirects.
- Cancelled, superseded, or closed-tab executions cannot publish late rule
  results or variable captures. Cancellation during decompression also
  prevents history recording and rule evaluation.
- Identical captures from successive sends are each written back once.
- Concurrent history additions, deletes, clears, and undo operations are
  serialized, preserving deduplication and recovering after failed writes.

## [1.10.2] - 2026-09-02

A bugfix release for request headers and code generation. The `Content-Type`
header now always shows up — and follows the body type — in the HEADERS tab,
in imported requests, and in every generated snippet, so a cURL command
generated by Getman imports into Bruno or Postman with the right body mode.
The HEADERS tab also lists the headers the HTTP client adds on its own.

### Added

- **Content-Type follows the body type.** The HEADERS tab's `Content-Type`
  row is rewritten when you switch RAW / FORM / MULTIPART / BINARY / GRAPHQL
  (`application/json`, `application/x-www-form-urlencoded`,
  `multipart/form-data`, `application/octet-stream`); NONE removes it. A
  value you typed yourself is never touched.
- **Auto-generated headers** in the HEADERS tab (Postman-style): a read-only
  list of what the HTTP client adds at send time — `Host`, `Content-Length`,
  `User-Agent`, `Accept-Encoding`, the AUTH tab's header, and the implied
  `Content-Type` when no row sets one — each with an **ADD** button to turn
  it into an editable row.
- Postman, cURL and OpenAPI imports now materialize the `Content-Type` row
  their sources leave implicit (Postman's `options.raw.language` hint is
  honoured: json / xml / html / javascript / text).

### Fixed

- **Generated code shipped without `Content-Type`** for raw and multipart
  bodies whenever the request had no explicit row (typical for imported
  Postman collections), so curl defaulted to form-urlencoded and Bruno /
  Postman imported the body as plain text. Every target now mirrors what
  Getman actually sends: raw carries `application/json` unless you set one;
  multipart carries `multipart/form-data` for cURL (curl appends the
  boundary) and axios, and is left to the form encoder for fetch, requests
  and net/http.

## [1.10.1] - 2026-08-19

A stability release. A whole-codebase bug hunt — a subsystem audit followed by
an adversarial review campaign and a final verification wave — fixed roughly a
hundred verified bugs. No new features; everything below is existing behavior
that now works the way it always should have. The test suite grew from ~2,900
to 3,593 unit tests alongside the 143-flow macOS integration suite.

### Fixed

- **Request tabs**
  - Switching between request tabs could show the **wrong section content**
    (PARAMS / AUTH / HEADERS / BODY / RULES) even though the correct section
    tab stayed highlighted.
  - **Cmd/Ctrl+Enter sent a stale snapshot** of the tab — edits made just
    before the shortcut could be silently left out of the request.
  - **Enter on the numeric keypad** now triggers everything the main Enter
    key does, including URL-bar Enter-to-send.

- **Never lose work**
  - **Quitting inside a save-debounce window lost the last edits** and the
    just-received response. Pending tab, collection, **and workspace-mirror**
    writes are all flushed on exit now — previously a quit right after a tree
    edit could even get that edit deleted by the next launch's disk import.
  - Closing a tab while its WebSocket/SSE/MCP connection was still being
    established **leaked the connection**, which kept streaming into a ghost
    session until app exit.

- **Git workspace collaboration** — a cluster of data-loss fixes:
  - Launching Getman after teammates' changes arrived via `git pull` **no
    longer deletes their new files** from the workspace: disk is imported
    before the first mirror write of a session.
  - On case-insensitive filesystems (macOS/Windows), a case-only rename no
    longer makes the mirror **delete the very file that received the
    write**; saved root ordering also survives case drift now.
  - A workspace read failure (a malformed file, a missing root folder) no
    longer masquerades as an *empty* workspace — that used to wipe the
    in-app tree and then delete the files on disk too.
  - A `git pull` halted on conflicts is now impossible to lose track of: a
    durable **REBASE PAUSED** chip keeps RESOLVE CONFLICTS… and ABORT REBASE
    reachable even after an app restart, a conflicted autostash re-apply no
    longer exits "successfully" with conflict markers in your files, and
    conflict resolution no longer silently reverts a request's description
    or protocol kind.
  - Git failure messages now actually reach the screen in production
    (several were silently written to a debug log instead), and choosing a
    NEW workspace folder is no longer blocked when the OLD one has become
    unwritable.

- **Networking correctness**
  - **Cookies no longer leak across hosts** when a redirect hops domains.
  - Downloads *typed* as gzip (e.g. `.tar.gz`) are no longer decompressed a
    second time and corrupted; on the web build, Brotli/zstd responses the
    browser already decoded are no longer replaced with an "unsupported
    encoding" placeholder.
  - WebSocket close codes, SSE `\r` line endings and oversized streams, MCP
    request/response id matching, per-request timeouts, and network-settings
    parity (proxy/TLS) for MCP connects are all handled correctly now.

- **Importers hardened against hostile input** — cURL import understands
  short-flag bundles (`-Is`, `-sXPOST`), `--json`, `--next` chains, and
  ~110 flags it previously tripped on; Postman collections with
  string-shorthand or loosely-typed fields import instead of erroring; bulk
  key-value edit round-trips values containing newlines and backslashes via
  escape sequences.

- **Response viewing** — the JSON TREE filter no longer hides matches nested
  under a matched container, the existing >3 MB pretty-print cap is now
  disclosed in the viewer instead of silently showing raw text, plus a batch
  of editor caret, selection, and index-drift fixes.

- **App-wide sweep** — concurrency races in seven BLoCs, environment/
  variable resolution in code generation and export, stale titles after
  renames, filtered-tree exports serializing only the visible subtree,
  theme and widget-lifecycle glitches, and dozens of similar edge cases.

### Internal

- `docs/architecture/testing.md` gained mandatory first-frame,
  boundary-class, and offstage-lifecycle test conventions born from the
  hunt, and the adversarial-review findings each landed with red→green
  regression tests.

## [1.10.0] - 2026-07-27

### Added

- **In-app update install on Windows & Linux** — **UPDATE NOW** now installs
  the update end-to-end: after a **CLOSE AND UPDATE?** confirmation, the
  installer downloads to your Downloads folder behind a **DOWNLOADING
  UPDATE…** dialog, then launches automatically and Getman closes itself
  (unsaved tabs are flushed first). If the download or the launch fails, the
  app stays open and tells you where the downloaded file is. macOS keeps the
  open-in-browser hand-off, since an in-app download would re-trigger the
  Gatekeeper "damaged" quarantine issue on this unsigned build.

- **Request editor**
  - **Per-row enable/disable checkboxes for params and headers** — untick a
    row to keep it in the request but skip it when sending (also skipped in
    code generation and WebSocket/SSE/MCP connects). Disabled rows round-trip
    through Postman import/export and the git workspace mirror, and the bulk
    editor represents them with a `//` prefix.
  - **Drag-to-reorder and duplicate rows** in the params, headers, and
    environment-variable editors.
  - **Auth secrets are masked** — Bearer tokens, Basic passwords, and API
    keys render obscured with a reveal toggle.
  - **URL autocomplete** — the URL bar suggests matching URLs from your
    history and saved collection requests as you type.
  - **Plain Enter in the URL field sends the request** (HTTP requests only;
    no-op while a send is already in flight). Everywhere else stays
    Cmd/Ctrl+Enter.

- **Never lose work**
  - **Instant delete with UNDO** — deleting a single request, saved example,
    or history row no longer asks for confirmation; it happens immediately
    with a 5-second **UNDO** snackbar. Folders, collections, and environments
    keep the confirmation dialog and gain UNDO too.
  - **Reopen closed tab (Cmd/Ctrl+Shift+T)** — restores the last 10 closed
    tabs with their content, response, and panel; discarded dirty edits are
    recoverable.
  - **Save all (Cmd/Ctrl+Alt+S)** and a **CLOSE SAVED TABS** action; dirty
    tabs linked to a saved request offer **REVERT CHANGES**.

- **Response reading**
  - **Find works everywhere** — a visible find button, searching in PRETTY
    and RAW body views, filter bars on HEADERS and COOKIES, a filter plus
    expand/collapse-all in the JSON TREE, and fast windowed search in very
    large plain-text bodies.
  - **Copyable header and cookie rows** with a **COPY ALL** action, and a
    **word-wrap toggle** for the body.
  - **Media responses** (image/video/audio/PDF/CSV/HTML) gain **SAVE**,
    **COMPARE**, and **SAVE AS EXAMPLE** (plus **COPY** for CSV/HTML).
  - **COPY AS BUG REPORT** — copies a ready-to-paste bundle of the request as
    cURL plus the response, with secrets masked and large bodies truncated.

- **Navigation & discoverability**
  - **OPEN TABS dropdown** on desktop — a searchable list of every open tab,
    grouped by panel.
  - **Collections tree**: search now also matches the HTTP method, a
    **collapse-all** button, **right-click opens the node context menu at the
    cursor** (same actions as the "⋮" button), and **double-clicking the tab
    strip's empty area opens a new tab**.
  - **History management** — entries show when they were sent, grouped under
    day headers (TODAY / YESTERDAY / …), with per-row delete and **CLEAR
    ALL** (both undoable) and a proper first-run empty state.
  - **Keyboard-shortcuts cheat sheet (Cmd/Ctrl+/)** listing every shortcut;
    tooltips on buttons now show their shortcut hints.
  - **Unresolved-variable warning** — a pre-send warning chip appears when
    the request still contains `{{variables}}` the active environment can't
    resolve (it never blocks the send).

### Fixed

- **Find bar (Cmd/Ctrl+F) pre-selects the query** — reopening find over a
  previous query now select-alls it, so typing or pasting replaces it instead
  of appending.

### Internal

- Major maintainability pass with no user-facing behavior change: a
  navigation refactor of the docs and code headers, unit/widget test coverage
  raised from 86.6% to 94.8% (3,244 tests), and the macOS integration suite
  expanded to 143 flows.

## [1.9.0] - 2026-07-16

### Added

- **Git-native collaboration for collections** (desktop) — work with your API
  collections through real git: no account, no cloud workspace. Builds on the
  git-friendly workspace mirror, and Getman never stores a credential or edits
  your global git config. Four parts:
  - **Review & commit** — a **REVIEW CHANGES** dialog in the collections header
    lists every changed request/folder with a field-level *semantic* diff
    (method, URL, headers, body, auth — secret values are never printed),
    per-node stage checkboxes, a commit-message box, and inline error
    surfacing. Commits use a Getman-owned identity you configure in settings.
  - **Branch & sync** — a branch chip shows the current branch with
    ahead/behind counts and a menu to switch or create branches,
    **PULL (REBASE)**, **PUSH** (sets the upstream on a first push), and manage
    stashes (list / pop / drop). Switching with uncommitted changes prompts to
    review or stash first, and the tree reloads automatically after git
    changes the disk.
  - **Pull requests** — via the GitHub CLI (`gh`): list the repo's open PRs
    (draft tag + CI check status, tap to open in the browser) and create one
    from the current branch — the branch is pushed first, so a never-pushed
    branch opens a PR in one step. Auth rides entirely on your existing
    `gh` login.
  - **Conflict resolution & auto-fetch** — a pull that hits conflicts opens a
    field-by-field resolver instead of bouncing you to the command line.
    Fields only one side changed merge automatically; for true overlaps pick
    **Take Incoming** / **Keep Yours** (with inline edit for text fields),
    then **RESOLVE & CONTINUE** — or cancel to restore the exact pre-pull
    state. A background fetch (~5 min) keeps the ahead/behind counts fresh
    without ever touching your collections.

### Fixed

An app-wide hardening pass — roughly 75 small, surgical fixes, each with a
regression test. Highlights:

- **Networking & cookies** — the redirect loop now captures each hop's
  `Set-Cookie` (a login 302's cookie is re-sent on the next hop), applies
  RFC 6265 host-only semantics, strips `Authorization` when a redirect crosses
  hosts, and follows 301/302/303 vs 307/308 method semantics correctly.
  `Set-Cookie` domains that don't cover the request host are rejected.
  Response charset handling fixed, and the HTTP adapter is only rebuilt when
  an adapter-relevant setting actually changed.
- **Realtime** — SSE connections now honor the network settings (verify SSL /
  proxy / mTLS) and the cookie jar, and a non-2xx connect surfaces as an
  `HTTP <code>` error frame instead of silently streaming the error body. The
  Connecting/Streaming frame reaches late subscribers, and connect buttons
  resolve `{{variables}}` at press time.
- **Tabs & panels** — bulk close (Close Others / Close to the Right) cancels
  in-flight sends and prompts for dirty tabs; URL/method edits no longer
  revert newer config edits; response time-travel keeps the newest entry's
  full body; chaining write-back works from tabs in non-active panels; the
  PARAMS/HEADERS/BODY section selection is global across tabs.
- **Collections & workspace** — a failed workspace read is never treated as an
  empty workspace (no more wiping collections on a transient read error);
  app-only data (saved examples, favorites) survives workspace disk reloads;
  request kind and node descriptions persist in the mirror; drag-and-drop and
  tree mutations hardened; git sync autostashes conflicts correctly.
- **Import / export / code generation / cURL** — Postman import/export
  round-trips auth, descriptions, and secret flags without double-encoding
  query params; OpenAPI and API-docs exports fixed (including shared
  parameters); generated code escapes URLs, form fields, header keys, and
  binary file paths, and urlencoded bodies are actually form-encoded; the
  cURL parser handles glued short options (`-XPOST`), ANSI-C quoting
  (`$'...'`), `@file` semantics, and TLS flags.
- **Chaining & environments** — assertion/extraction engines handle null
  leaves, regex alternations, and negative ranges; capture write-back is an
  atomic merge so concurrent captures don't clobber each other; the variable
  name grammar accepts spaces and symbols; environments sort alphabetically;
  URL normalization no longer mangles `{{$dynamic}}` tokens.
- **History** — the dedup signature now covers body shape (GraphQL variables,
  binary file path, multipart fields), so distinct sends aren't collapsed
  into one entry.
- **Settings, updates & misc UI** — numeric settings commit on blur/submit;
  failed update checks are surfaced (and releases without notes still
  prompt); JSON Beautify preserves big integers; the command palette keeps
  the arrow-key selection in view; Cmd/Ctrl+N is dead while a dialog is open;
  plus assorted widget fixes.

### Contributors

Thanks to everyone who contributed since v1.8.1:

- [@ThiagoCortez81](https://github.com/ThiagoCortez81) (Thiago Cortez) —
  the git-native collaboration initiative (review & commit, branch & sync,
  pull requests, conflict resolution) and the PR-Agent CI review gate.
- [@thiagomiranda3](https://github.com/thiagomiranda3) (Thiago Miranda) —
  the app-wide bug-hunt hardening pass (~75 fixes).

## [1.8.1] - 2026-07-02

### Fixed

- **Send the request with `Cmd/Ctrl + Enter` from inside the request editor** —
  the shortcut previously did nothing while the body editor held focus (the
  keystroke was captured as a newline) and only worked from elsewhere in the
  app. It now sends the request as expected. Plain `Enter`, `Shift + Enter`, and
  numpad `Enter` still insert newlines in the editor.
- **The app window now remembers its size and position across restarts
  (macOS)** — Getman no longer reopens at the default small size after you
  resize the window; it restores whatever size and position you left it at.
- **Dropping a request onto an item inside an open folder keeps it in that
  folder** — dragging a request onto another request that lives inside a folder
  now places it in that folder (beside the target) instead of incorrectly
  moving it out to the top level. Dropping onto a folder, or onto empty space
  for the root, is unchanged.

## [1.8.0] - 2026-06-26

### Added

- **MCP client support** — connect to **Model Context Protocol** servers over
  HTTP and call their tools right from Getman. Pick **MCP** in the request-kind
  selector, enter the server URL, and press **CONNECT** to list the available
  tools; fill in a tool's arguments — with `{{variable}}` resolution, just like
  requests — and call it to see the JSON-rendered result. The MCP protocol is
  labelled alongside the request in the collections tree.

### Changed

- **Large JSON responses are much more responsive** — the **TREE** view now
  parses lazily and off the UI thread, so opening a big JSON response no longer
  blocks the interface. Variable highlighting in editors does a single pass and
  skips lines with no `{{…}}` tokens, and a response's size is computed once
  instead of on every rebuild.
- **Very large responses stay smooth** — bodies above ~3 MiB now render as fast
  plain text instead of attempting full syntax highlighting, keeping scrolling
  and editing fluid.

### Fixed

- **PDF responses no longer crash on platforms without PDF rendering support** —
  the viewer now detects unsupported platforms up front and shows the "Cannot
  render PDF" fallback instead of throwing.

## [1.7.0] - 2026-06-25

### Added

- **Rich response viewers** — responses are now rendered by content type instead
  of always falling back to raw text:
  - **Images** preview inline.
  - **Video & audio** play in an embedded player.
  - **PDF** renders inline with page navigation.
  - **CSV** displays as a sortable table.
  - **HTML** shows the source with an **open-in-browser** action (source-only on
    the web build).
  - Other **binary** payloads get a dedicated viewer.

  A new **PREVIEW** mode sits alongside **RAW** so you can always drop back to the
  bytes/text. (Media bytes are captured for the live response only — they are not
  written to history.)
- **Export collections as API documentation** — export a collection to
  **OpenAPI 3.0.3** (JSON or YAML) or **Markdown** from the collection node menu.
  The export dialog lets you pick the format and the environment to resolve
  `{{variables}}` against.
- **Active request highlighted in the collections tree** — the request linked to
  the current tab is now highlighted with an accent bar and revealed (its parent
  folders expand) so you can always see where the open request lives.

### Changed

- **Liquid Glass — dialogs now render as a frosted, blurred card**, matching the
  rest of the theme's glass surfaces.

### Fixed

- **Find-in-editor panel** — searching the request body / response is faster, and
  **Enter** now steps to the next match.
- **Keyboard shortcuts use the platform-correct modifier** — ⌘ on macOS, Ctrl
  elsewhere — and **Save (⌘/Ctrl+S)** now works correctly while you're typing in a
  code editor (the editor no longer swallows or misfires the shortcut).
- **AURIS** — corrected the favorite-folder icon color and the request-tab hover
  color.

## [1.6.1] - 2026-06-23

### Added

- **Variable autocomplete & highlighting in more places** — type `{{` to get
  `{{var}}` suggestions, and see resolved/unresolved tokens colored live, in the
  request **body** (including the GraphQL VARIABLES pane), **auth** fields, and
  **form-data** values — matching the existing URL, params, and headers
  behavior.

### Changed

- **Calmer theme motion** — the animated effects have been toned down
  considerably: button presses are now a single subtle effect, and the per-send
  "ritual", the in-flight panel frame, status-code reactions, request/tab
  open-close transitions, and per-click background ripples have been removed.
  The gentle ambient drift, parallax, and idle breathing are kept.
- **The previous response now stays visible while a request re-sends**, instead
  of clearing to a loading state.

### Removed

- **THEME SOUNDS** and **REDUCE VISUAL EFFECTS** settings toggles (and the
  underlying audio subsystem) — the toned-down motion no longer needs them.

### Fixed

- Assorted UI fixes; the code-editor caret and selection now use the theme
  accent color so they stay visible on dark themes such as AURIS.

## [1.4.1] - 2026-06-19

### Fixed

- **macOS: "Update now" no longer produces an app that won't open** — the
  in-app updater used to download the `.dmg` itself, but a file written by the
  sandboxed app is flagged by macOS in a way that makes the dragged-out app get
  blocked as "damaged" on this un-notarized build (the download was never
  actually corrupted — it is byte-identical to the release). **Update now** now
  opens the download in your default browser instead, which installs cleanly.
  As before, on first launch allow it via right-click → Open.
- **Paste cURL on Windows and the web** — pasting a multi-line `curl` command
  (one that uses `\` line continuations) into the URL bar now fills in the
  method, headers, and body on every platform. Previously only the URL was
  populated on Windows and the web build: the single-line URL field collapses
  the pasted newlines to spaces, and the parser mistook each collapsed `\`
  continuation for an escaped space and dropped the flags that followed. The
  parser now treats a collapsed continuation the same as a real newline.

## [1.4.0] - 2026-06-18

### Added

- **Automatic updates** — Getman now checks GitHub for a newer release on
  startup and offers **Update now**, **Skip this version**, or **Later**. A
  toggle and a **CHECK FOR UPDATES** button live in **Settings → General**.
  Updates install from per-platform packages: a `.dmg` on macOS, an Inno Setup
  `.exe` on Windows, and an `AppImage` on Linux.

### Fixed

- **Auto-update reliability** — the detected version and changelog are no longer
  cleared by intermediate progress updates; download failures now surface an
  error instead of failing silently; and the update prompt reliably reads the
  latest release version (timing fix).
- **macOS: keep the App Sandbox enabled** — the updater now launches the
  downloaded installer through `NSWorkspace` (sandbox-safe) and then quits,
  instead of disabling the sandbox. Disabling it had relocated the app's data
  directory (making saved collections/history/environments look lost) and broke
  file import/export; with the sandbox restored, your data and file dialogs work
  as before and updates still install.

## [1.0.0] - 2026-06-15

First stable release. Getman is a high-performance, local-only HTTP client built
with Flutter, featuring a Neo-Brutalist design and a tabbed, keyboard-driven
workflow. Runs on macOS, Windows, and Linux.

### Requests

- **Tabbed request UI** — multiple concurrent requests, each with its own state,
  response cache, and in-flight cancellation.
- **Common HTTP methods** — GET, POST, PUT, DELETE, PATCH.
- **URL bar** with live query-parameter editing and `{{variable}}` highlighting.
- **Body types** — none, raw, `x-www-form-urlencoded`, `multipart/form-data`
  (with file uploads), and binary.
- **Headers & params editors** with reusable key/value rows.
- **JSON syntax highlighting** in both the request body and the response, plus
  one-key **beautify/prettify** (Cmd/Ctrl+B).
- **Paste a cURL command** into the URL bar to populate method, URL, headers,
  and body automatically.
- **Request cancellation** mid-flight.

### Authentication

- **None, inherit, Bearer token, Basic, and API-key** auth, applied at send time.

### Response viewer

- **Body** (pretty/raw toggle), **headers**, **cookies**, **tests**, and
  **metadata** (status code, elapsed time, size) tabs.
- **Large-response handling** — a fast plain-text viewer for big payloads, with
  an optional "always prettify large responses" setting.
- **Copy** and **save-to-file** (`.json` / `.txt`) for the verbatim response body.

### Collections

- **Tree of folders and requests** with drag-and-drop reordering and moving.
- **Favorites** and deterministic sorting (favorites → folders → leaves,
  alphabetical).
- **Free-text descriptions** on folders and requests.
- **Saved examples** — capture request+response snapshots on a request and reopen
  them as read-only tabs.
- **Postman v2.1 import/export** for collections (including `multipart` and
  `urlencoded` form bodies).
- **Git-friendly workspace mirror** for version-controlling collections.

### Environments & variables

- **Multiple environments** with `{{variable}}` substitution across URL, query
  values, header values, and body.
- **Active-environment selector** (with a "No Environment" option).
- **Dynamic variables** resolved at send time — `{{$guid}}` / `{{$randomUUID}}`,
  `{{$timestamp}}`, `{{$isoTimestamp}}`, `{{$randomInt}}`.
- **Secret/masked variables** — per-variable lock with a reveal toggle; masked on
  export.
- **Variable highlighting** distinguishing resolved vs. unresolved tokens.

### Chaining (no-code)

- **Post-response assertions** to validate status, headers, and body.
- **Variable extraction** that writes captured values back into the active
  environment after a send.

### History

- **Automatic request history** (newest-first), de-duplicated by method + URL +
  body, with a configurable size limit. History stores the templated (unresolved)
  request so it can be re-sent under any environment.

### Cookies

- **Cookie jar** persisted locally, applied automatically on the live client.
- **Cookie manager** to inspect and delete individual cookies by domain.

### Realtime

- **WebSocket** connections.
- **Server-Sent Events (SSE)** streaming.

### Code generation

- Export any request as **cURL**, **JavaScript fetch**, **Node axios**,
  **Python requests**, **Go net/http**, or **Java OkHttp**.

### Networking

- **Configurable max-redirects** limit.
- **Client-certificate (mTLS)** support via PEM cert/key + passphrase.

### Productivity & theming

- **Command palette** (Cmd/Ctrl+K) for fuzzy-jumping to a saved request,
  environment, or theme.
- **Three themes** — Brutalist, Editorial, and RPG ("Arcane Quest") — each with
  light/dark and compact modes.
- **Responsive layouts** — split-pane on desktop, unified panel on narrow widths.
- **Keyboard shortcuts** — new tab (Cmd/Ctrl+N), close tab (+W), save (+S), send
  (+Enter), beautify (+B), command palette (+K), focus URL (+L), next/prev tab
  (Ctrl+Tab / Ctrl+Shift+Tab), and jump-to-tab (Cmd/Ctrl+1–9).

### Persistence & platforms

- **Local-only persistence** (Hive) — no account, no cloud, nothing leaves the
  machine.
- Ships for **macOS**, **Windows**, and **Linux** desktop.

[1.13.1]: https://github.com/thiagomiranda3/Getman/releases/tag/v1.13.1
[1.13.0]: https://github.com/thiagomiranda3/Getman/releases/tag/v1.13.0
[1.12.2]: https://github.com/thiagomiranda3/Getman/releases/tag/v1.12.2
[1.12.1]: https://github.com/thiagomiranda3/Getman/releases/tag/v1.12.1
[1.12.0]: https://github.com/thiagomiranda3/Getman/releases/tag/v1.12.0
[1.11.1]: https://github.com/thiagomiranda3/Getman/releases/tag/v1.11.1
[1.11.0]: https://github.com/thiagomiranda3/Getman/releases/tag/v1.11.0
[1.8.0]: https://github.com/thiagomiranda3/Getman/releases/tag/v1.8.0
[1.7.0]: https://github.com/thiagomiranda3/Getman/releases/tag/v1.7.0
[1.0.0]: https://github.com/thiagomiranda3/Getman/releases/tag/1.0.0
