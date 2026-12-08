# Implementation handoff

Implemented the v0.1 tool, offline tests, and end-user/security documentation. `docs/SPEC.md` and everything under `conformance/` were left unchanged. There is no configured git remote in this checkout and nothing was pushed.

**Commit blocked by workspace permissions.** Both `git add` and the requested `git -c user.name="Codex (OpenAI)" -c user.email=noreply@openai.com commit -m "Implement PST coverage reader, mailbox comparison and offline tests"` failed with permission denied creating `.git/index.lock`. The managed filesystem grants `.git` read access only, and escalation is unavailable. All six new source/documentation files remain in the working directory, untracked; no commit was created. They can be staged and committed after the repository metadata is writable.

## Source map

| Location | What it implements |
| --- | --- |
| `PstCoverageCheck.ps1:1` | Process stdout UTF-8 without a BOM; manual argument binding rather than a PowerShell param block |
| `PstCoverageCheck.ps1:5` | Guarded `Add-Type`, namespace `PstCc010`, C# 5 source embedded in the only required distribution file |
| `PstCoverageCheck.ps1:42` | Indexed mailbox-wide matching: normalized IDs, duplicate queues, fallback preference/order, export buckets, and cached-export inference |
| `PstCoverageCheck.ps1:115` | Read-only stream reader; byte-array entry point for unit tests |
| `PstCoverageCheck.ps1:127` | Per-node block and per-property size ceilings |
| `PstCoverageCheck.ps1:241` | File-size-based operation budget and item ceiling |
| `PstCoverageCheck.ps1:301` | XBLOCK/XXBLOCK traversal with CRC-checked internal blocks, counts, totals, depth, and cycle checks |
| `PstCoverageCheck.ps1:312` | SLBLOCK/SIBLOCK lookup within the containing node |
| `PstCoverageCheck.ps1:329` | BTH traversal over heap allocations, with cycle/depth bounds |
| `PstCoverageCheck.ps1:366` | Table row index plus heap/subnode row matrix; physical row order and whole-row block packing |
| `PstCoverageCheck.ps1:409` | Aggregate retained-text budget, including distinct non-mail class names |
| `PstCoverageCheck.ps1:413` | Per-message recovery, class filtering, dates through `FromFileTimeUtc`, required property reads, inventory updates only after successful reads |
| `PstCoverageCheck.ps1:441` | IPM-subtree traversal, `(top)` handling, empty folders, search-folder exclusion, global folder cycle detection |
| `PstCoverageCheck.ps1:505` | Filesystem path resolution |
| `PstCoverageCheck.ps1:517` | Usage validation, dependencies, CSV preflight, literal-loopback Graph test hook |
| `PstCoverageCheck.ps1:566` | Invariant local date formatting and Graph date parsing |
| `PstCoverageCheck.ps1:610` | Injectable HTTP transport: HttpWebRequest, redirects disabled, timeouts, bounded JSON response reads, error-body suppression for Graph |
| `PstCoverageCheck.ps1:654` | Graph context with injectable transport and sleep functions; tokens retained only in memory |
| `PstCoverageCheck.ps1:686` | Device-code flow, pending/slow-down handling, service expiry capped at 15 minutes |
| `PstCoverageCheck.ps1:721` | Pagination URL origin, resource, and metadata-selection restrictions |
| `PstCoverageCheck.ps1:755` | Eight throttling retries, three other-server retries, and at most one token refresh per listing request |
| `PstCoverageCheck.ps1:787` | Paginated values with repeated-link and page/item bounds |
| `PstCoverageCheck.ps1:804` | Folder and message listing, depth first; changed-count warnings |
| `PstCoverageCheck.ps1:858` | Mailbox JSON projection; per-folder missing counts and 50-message sample without IDs |
| `PstCoverageCheck.ps1:876` | Formula escaping, BOM CSV, exclusive CreateNew temporary file, no-overwrite rename and owned-partial cleanup |
| `PstCoverageCheck.ps1:911` | Contract finding order and fixed messages |
| `PstCoverageCheck.ps1:944` | Verdict/exit-code precedence |
| `PstCoverageCheck.ps1:955` | Control-character cleaning and Unicode-aware truncation |
| `PstCoverageCheck.ps1:965` | 120-character tables and oldest-year merging into `<YYYY` |
| `PstCoverageCheck.ps1:1005` | Text report, samples, counts and final verdict |
| `PstCoverageCheck.ps1:1038` | Entry point, TLS 1.2+, stdout-only report/JSON, fixed stderr failures, token-reference clearing |
| `tests/Run-Tests.ps1:1` | Offline harness, strict mode, repeated dot-source/type-load checks, pass count and failing exit |
| `tests/Run-Tests.ps1:43` | Independent tiny in-memory PST fixture, bitwise CRC oracle, all three encodings and corruption/cycle variants |
| `tests/Run-Tests.ps1:171` | Argument/path/matching/CSV cases |
| `tests/Run-Tests.ps1:284` | Fake-transport retries, refresh, device-code, pagination and mailbox projection cases |
| `tests/Run-Tests.ps1:382` | Table/year merging, Unicode/control handling, finding precedence, reader checks and output projection |
| `README.md:1` | Plain-language usage, prompted download-and-run line, sign-in, reports, exits, limitations and privacy; Tested with remains TBD by Claude |
| `SECURITY.md:1` | Read-only boundaries, Microsoft traffic, token handling, local output, private issue reporting |
| `docs/SPEC_NOTES.md:1` | Contract ambiguities/disagreements and publishing follow-up |

## Validation performed here

Read the complete contract and both acceptance scripts, and reviewed the reference writer's structures. Cross-checked the Microsoft definitions for header/version, permutation/cyclic encoding, BTH, TCINFO, row packing, subnode entries and entry-ID/NID mapping.

Reviewed the source twice for C# 5 and PowerShell 5.1 issues, including null comparison direction, pipeline arrays, dictionary access, generic-list enumeration, integer ranges, literal/regex strings, two-argument Join-Path, invariant dates, JSON depth, and cleanup ownership.

Extracted the embedded production C# and the test-fixture C# into temporary files within this repository and compiled both with Windows .NET Framework `csc.exe /langversion:5 /target:library`. Both compiled without diagnostics. The review sources and DLLs were removed. These were compilation checks only: no reader fixtures or production scans were executed.

PowerShell and Python were not run for validation, as requested. **No unit-test, conformance, PSScriptAnalyzer, live Graph, architecture, or performance pass is claimed.** The tests and the existing CI matrix are ready for Claude to run in both shells. `README.md` deliberately retains `TBD by Claude` under Tested with.

## Points needing live verification

- All offline tests under both Windows PowerShell 5.1 and PowerShell 7.4+, including constructor/method overload binding, empty/single-element collections, and stdout encoding through redirected process handles.
- The complete independent conformance suite, especially deep multi-block heaps, table matrices and values in subnodes, cyclic encoding, lock handling, and the 20,000-item time limit.
- Real supported Outlook exports, including actual Unicode version words and MAPI string types. The reader only accepts version 23 because the contract requires that gate.
- Actual Microsoft device-code consent for work/school and personal accounts, organizational policy denials, refresh, and real nextLink formats. Tests inject transport/sleep and use synthetic tokens; there was no live sign-in.
- The 50 GB / 500,000-message design target and 100,000-in-three-minutes performance target. Lookup/page caches are bounded; message metadata stays in memory. No benchmark was run.
- Windows 10/11 x64 and ARM64 runtime behavior and antivirus/locked-output interactions.

## Boundaries and choices

The reader uses lazy B-tree lookups and bounded page/block caches rather than loading the complete NBT/BBT or PST. Data-tree descriptors are bounded and heap blocks are read on demand. Unneeded message bodies and attachments are not materialized. Only required properties are decoded; their values may come from either heap allocations or subnodes.

Safety ceilings: depth below 64, 8,192-byte physical blocks, 1,048,576 block references per node, 1,048,576 bytes per requested property, two million contents entries/items, 100,000 folders, 16,384-character paths, and 134,217,728 retained text characters. The reader operation budget is `min(500,000,000, max(4,096, file_size / 8))`. Counts and disk ranges are also checked against file size. Crossing these limits produces damage findings and preserves whatever inventory was already read. An unreadable table contributes one unreadable placeholder because the number of lost rows cannot safely be established.

Graph has separate depth, two-million-message, 100,000-folder/page and 16 MB response ceilings, repeated-link detection, fixed transport timeouts, and URL validation before sending credentials. A malformed or out-of-bounds service response ends with the fixed `cannot reach Microsoft` failure. Pagination must retain the six permitted selected message fields. Folder IDs can contain encoded characters.

CSV does not reserve or write any file during argument preflight. At completion it exclusively creates `FILE.partial`, writes and flushes it, closes it, then uses the two-argument `File.Move` that refuses overwriting. Existing partials are preserved. Cleanup after a forced process kill cannot be guaranteed; see SPEC_NOTES.

Each Graph message carries an internal folder index as well as its display path, so equal-looking paths do not merge counts. Matching order still uses the specified display path and subject. These internal IDs/indexes are omitted from report JSON.

No deployment URL or private security contact was invented. Fill those in when the repository is published. Proposed spec corrections are confined to `docs/SPEC_NOTES.md`.

## Round 2

Author: **Codex (OpenAI)**, 2026-12-08. This section supersedes the earlier source line numbers and behavior descriptions where they differ. Read `git diff HEAD~1 -- docs/SPEC.md conformance/` before rereading the complete revised contract. Codex did not edit `docs/SPEC.md` or `conformance/`.

Implemented the reported acceptance failures and all nine additional review requirements:

- The reader no longer reads `0x0E08`. Unexpected text/time property types return absent values before dereferencing their payloads. Zero, negative, out-of-range and post-year-9000 FILETIMEs mean no date, allowing submit-time fallback. Subject prefix markers are removed. STRING8 uses Windows-1252 with ISO-8859-1 fallback.
- Every readable PST item enters matching; only mail contributes to mail counts, oldest/newest mail dates and unmatched `only_in_pst`. Production comparison receives the PST file's `LastWriteTimeUtc` and estimates export time from eligible mail dates at or before that timestamp plus one day.
- Version 36/37 OST and WIP protection are named unsupported reasons, checked before CRCs. Open failures distinguish sharing violation (Win32 32) from permission denial (Win32 5).
- A spec edit arrived externally during the final review: opens now use `FileShare.Read`, refusing Outlook-style shared writers without a read/write-sharing retry. Structural damage with no unreadable messages identifies the header, folder tree or B-trees instead of saying "0 unreadable items". Added regressions for shared writers, concurrent readers and structure-specific diagnostics; preserved the external spec edit without modifying it.
- Pagination validates only scheme, host, port, absence of user information and absence of a fragment. Graph owns nextLink paths and query strings; rejected links fail with the required unexpected-link diagnostic before transport. Constructed message URLs retain the exact five specified selected fields and escaped folder IDs.
- Both device-code and refresh requests use `Mail.ReadBasic`, `User.Read`, and `offline_access`. `/me` is optional: any failed status or transport failure yields a null account while folder listing continues.
- Folder and message values are piped directly into processing. Message counts accrue per page; raw folder-wide message arrays are gone. Every folder's childFolders is requested even with a missing or zero childFolderCount. A bounded dedicated C# JSON reader preserves all string values, including ISO-like subjects, in both shells.
- Requests use system proxy credentials, a 100-second timeout and read/write timeout, plus a disposable C# abort timer covering slow response bodies. Status-zero connection failures and thrown transport failures get the same three 2/4/8-second retries as other 5xx failures. Existing throttling and one-refresh behavior is retained.
- Decoded block bytes have an overflow-safe `16 * file_size + 256 MB` budget. Each block materialization is charged, including shared blocks every time. Data-tree cycles are checked along the active traversal path so legitimate shared leaves remain possible. Work, item, allocation and retained-text ceilings propagate past per-item/per-folder recovery and yield `PST_LIMIT`, incomplete counts and exit 2. Previously read metadata remains available for comparison; the stopped item is not marked unreadable. Existing structural damage remains a separate finding.
- Text sizes choose B/KB/MB/GB with one decimal, and summary, findings, tables and comparison counts use invariant thousands separators. README and SECURITY describe the changed scopes, optional account identity, matching, export estimation, pagination, retries, streaming and limit behavior. SPEC_NOTES drops the settled disagreements.

`tests/Run-Tests.ps1` adds or updates regressions for every item above. The in-memory fixture now includes odd property types, STRING8, prefix markers, extreme dates, a non-mail class, ignored I8 sizes and two-message partial scans. Private reader limits are lowered by test reflection rather than production environment hooks. Injected transports check projection before requesting the next page, hidden children, alternate Graph paths, foreign-port rejection without a request, optional identity, refresh scopes and retry timing. Request configuration and a synthetic request test cover the deadline and proxy settings.

Validation here: extracted production and fixture C# compiled without diagnostics using Windows .NET Framework `csc.exe /langversion:5`. The final temporary executable exercised 209 assertions successfully across all three encodings, property variants, corruption cases, format gates, open-error classification, export/class matching, exact JSON strings, shared-block charging and partial-limit inventories, including real Windows shared-writer refusal and concurrent-reader acceptance. Its sources and executable are removed after review. `git diff --check` passed. These checks do **not** establish a PowerShell unit-suite or conformance pass. No PowerShell test, Python, live Microsoft sign-in, performance or architecture run was performed; Claude still needs to run both supported shells, particularly JSON/hashtable enumeration, pipeline scopes, reflection binding and mock transport cases. README's Tested with remains `TBD by Claude`.

Workspace documentation: consulted the parent AGENTS.md, vault working rules, development-log tail and Top 50 Apps tool overview. The vault's project status is stale (Outlook still says not started), but the managed writable root is this repository and the vault files are outside it. This section records the task locally; the vault log/project-note updates and Python vault tidy cannot be performed in this session. No plugins or external services were used.

Final review: the initial `git diff --name-only -- docs/SPEC.md conformance/` returned no paths; subsequent checks detected the external two-line spec revision described above and external conformance changes adding `locked_like_outlook` and rejecting "0 unreadable" findings. Read those diffs and preserved them without editing the contract or acceptance files. Temporary C# review artifacts were removed. Both `git add` and `git -c user.name="Codex (OpenAI)" -c user.email=noreply@openai.com commit -m "Fix Round 2 PST parsing, Graph paging and resource limits"` failed because the sandbox denies creation of `.git/index.lock`. No commit was created; all six Codex Round 2 files remain modified and uncommitted, alongside the preserved external spec/conformance edits.

## Round 3

Author: **Codex (OpenAI)**, 2026-12-08. The Owner reports that Round 2 passed 64/64 unit tests, 40/40 conformance on Windows PowerShell 5.1, and an Outlook-exported 3.1 GB, 37,456-item PST matched Outlook's per-folder counts. Those are supplied results, not new runs by Codex. Read the requested `git diff HEAD~1 -- docs/SPEC.md conformance/` first, then the whole revised contract. No changes to `docs/SPEC.md` or `conformance/`, and no new contract disagreements. Preserved Claude's FAIL-reason/line reporting and `New-TestReader` PSObject stream unwrapping.

Implemented:

- Contents and hierarchy table failures record the folder path and the failed structure without increasing either unreadable counter. Previously read items remain counted, and damaged folders remain listed. Structural reasons accumulate in a list, charged against the retained-text budget, so multiple failures and header damage survive together. Findings combine every structural reason with the unreadable count and use singular `1 unreadable item`.
- Malformed text/time payloads are absent values rather than unreadable messages. Oversized sender name, SMTP address and legacy address values are also absent. A dedicated `ValueLimitException` derives from `LimitException` to distinguish the local per-value ceiling from global work/memory limits; global limits still propagate to `PST_LIMIT`. Sender address precedence remains `0x5D01`, then `0x0C1F`.
- Every unsupported encryption byte is rejected before CRC checking with `PST_UNSUPPORTED`; unknown methods name their two-digit hex value. Existing ANSI, OST and WIP reasons remain distinct.
- JSON and text use `Write-Output`. `Invoke-PstCcMain` takes a separate `[ref]` exit-code parameter, keeping numeric exit codes out of the success stream. The script entry path streams the report, restores process settings in `finally`, then exits. Console encoding and TLS setters/getters/restoration are guarded, including ISE failures; dot-sourcing changes neither setting. C# warning suppression is scoped to the WebRequest deadline helper and uses syntax accepted by C# 5.
- OAuth and Graph share one request-retry helper: status 0, thrown transport failures/timeouts and non-503 5xx responses receive three 2/4/8-second retries. HTTP 429/503 receive eight bounded Retry-After retries. Each device-code request, token poll and refresh gets its own retry budget. OAuth pending, slow-down, declined and expired responses return immediately to the device-flow state machine. The optional account lookup still continues immediately on failure, and Graph refresh remains limited to once per listing request.
- README documents leading-dash PST paths (`.\-backup.pst`), success-stream capture/piping/redirection, process UTF-8 versus in-session redirection encoding, structural damage, malformed senders and sign-in retries. SECURITY describes the same boundaries. README's Tested with section remains for Claude.

Added 13 unit cases, plus independent in-memory fixture variants, for warning-free reader compilation; dot-source side effects; both OAuth endpoints' retry recovery/exhaustion/throttling; multi-poll phone sign-in recovery; immediate declined/expired responses; unknown encryption; failed tables; combined structural/item damage and singular wording; malformed/oversized senders with SMTP precedence; other malformed message properties; and in-session script capture, JSON parsing/piping, redirection, text, Unicode and restoration after success/usage failure. The Unicode fixture has a Hebrew folder name plus an emoji. The oversized fixtures use a subnode/XBLOCK with shared leaves exceeding 1 MB, exercising the actual per-value limit without allocating that value.

Validation performed here: extracted production and fixture C# compiled with the Windows .NET Framework compiler using `/langversion:5 /warn:4 /warnaserror`. A temporary native C# executable passed **316 assertions**, covering all three encodings, existing and new property/corruption variants, oversized sender fallback, unsupported encryption before CRCs, Hebrew/emoji folder paths, short invalid inputs and bounded damage diagnostics. Compilation and C# execution do not establish PowerShell or conformance results. No PowerShell test suite, Python, live Microsoft request, ISE, performance or architecture run was performed. Claude should run the updated unit suite and all 43 conformance cases in both shells, particularly success-stream/exit-code binding, process UTF-8 redirection, process-setting restoration and mock OAuth retry timing. Temporary native review artifacts are removed before handoff.

Consulted the parent AGENTS.md, vault map, working rules, development-log tail and Top 50 Apps tool overview. The parent vault still marks Outlook as not started. Its log/project notes are outside the managed writable root; updates and the Python vault tidy cannot be performed here. This section records the work locally. No plugins, sub-agents or external services were used.

Final checks: `git diff --check` passed; `git diff --name-only -- docs/SPEC.md conformance/` returned no paths. Removed all temporary C# sources/binaries and their empty directory. The initial compiler invocation did not resolve forward-slash source paths; compiling from the review directory corrected it. Recursive cleanup was rejected by automatic review, so cleanup used the five exact known file paths followed by removal of the empty directory.

**Commit blocked by the sandbox.** Both staging the five changed files and the requested `git -c user.name="Codex (OpenAI)" -c user.email=noreply@openai.com commit -m "Fix Round 3 PST damage reporting, output streams and sign-in retries"` failed with permission denied creating `.git/index.lock`. Repository metadata is read-only in this session, and escalation is unavailable. All five Round 3 files remain modified and uncommitted; no commit was created.

## Round 4

Author: **Codex (OpenAI)**, 2026-12-08. The Owner reports Round 3 passed 77/77 unit tests and 43/43 conformance on Windows PowerShell 5.1, with working in-session capture and a fresh 3.1 GB Outlook export matching Outlook's counts. The Owner also supplies Claude's diagnosis of lost Inbox and Important contents after Outlook rewrote their tables: a widened subnode NID contained `0x00033705_0000003F`, and the reader compared all 64 bits. These are supplied results and diagnosis, not runs performed here. Read `git diff HEAD~1 -- docs/SPEC.md conformance/`, then the spec's new "NIDs are 32 bits" rule. No edits to `docs/SPEC.md` or `conformance/`.

Implemented:

- `Reader.Find` reads the low DWORD of NBTENTRY `nid` and NBT BTENTRY `btkey` for key ordering, child selection and leaf equality at every depth. NBT lookups originate from `GetNode(uint nid)`. The shared BBT traversal still reads and compares its full 64-bit BID keys.
- `Reader.Subnode` reads SLENTRY and SIENTRY keys as `uint`, including ordering and child selection; leaf equality also compares only the low DWORD. Entry strides and the 64-bit data/subnode BIDs are preserved.
- Audited the complete reader's `U64` calls, `ulong` values and validation conditions. All other 64-bit values represent BIDs, BREF offsets, file length or safe size arithmetic. Other NIDs, HNIDs, row IDs and folder/message identity sets already use 32 bits. There were no separate zero-value checks on `dwPadding`, `wPadding`, reserved fields or unused bytes to remove. The widened-NID comparisons were the implicit checks on unused high DWORDs. CRC, size, signature/type, real key ordering, cycle and resource checks remain.

Added nine unit cases (86 total expected, execution pending) with independent in-memory fixture builders:

- SLENTRY junk alone, SIENTRY junk alone, and both together. High DWORDs descend while low DWORDs ascend; branch junk differs from leaf junk. Tests read a contents-table row matrix from the first leaf and sender, ID and subject values spanning both leaves, checking item counts and actual metadata. Subnode block `dwPadding` is also nonzero.
- NBTENTRY junk in flat and indexed trees, NBT BTENTRY junk alone, and junk in both levels together. A split NBT forces reads of both leaf pages, with descending high DWORDs including bit 63.
- Flat and indexed BBTs whose distinct BIDs all have the same low DWORD, verifying full-width key ordering, lookup, equality, node data references and block trailer BID comparisons.
- Nonzero header/ROOT padding and reserved fields, NBTENTRY/BBTENTRY padding, page padding, unused page bytes and block alignment bytes, with required CRCs recomputed.
- Duplicate and descending low DWORDs in NBT and subnode keys still produce damage, preserving the meaningful ordering check.

Validation here is static review only: `git diff --check` passed, and `git diff --name-only -- docs/SPEC.md conformance/` returned no paths. No PowerShell, Python, compiler, unit test, conformance, performance or real-PST execution was performed, per the Owner's instruction that Claude runs everything. Claude should run the full unit suite and all 44 conformance cases, especially `deep_subnode_nid_junk` (expected 302 items and an ok verdict), then rescan the Outlook-opened PST that exposed the loss. The new code uses C# 5 syntax and existing PS 5.1/StrictMode 2 test patterns; runtime compatibility remains for Claude to verify.

Consulted the parent AGENTS.md, vault working rules/map, development-log tail and Top 50 Apps overview. Parent vault notes still mark Outlook as not started and are outside the managed writable root. This handoff records the task locally; vault log/project-note edits cannot be made here, and the Owner forbids the Python vault tidy. No plugins, sub-agents or external services were used.

**Commit blocked by the sandbox.** Staging the three changed files and the requested `git -c user.name="Codex (OpenAI)" -c user.email=noreply@openai.com commit -m "Fix widened NID comparisons and add Round 4 PST regressions"` both failed with permission denied creating `.git/index.lock`. No commit was created. The three Round 4 files remain modified and uncommitted; escalation is unavailable.
