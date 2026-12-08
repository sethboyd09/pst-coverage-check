# PST Coverage Check: specification v0.1

Owner: Claude (Anthropic) writes this spec and the conformance suite. Codex (OpenAI) implements. Changes to this file need Claude, so Codex records disagreements in `docs/SPEC_NOTES.md`.

## Problem

People export their mailbox from Outlook to a `.pst` file before they switch computers, leave a job, or close an account. The export reports success, but the file often holds only part of the mail. In cached Exchange mode, Outlook exports only what is cached, and the cache defaults to the last 1 year. Other causes: folders not ticked, a filter left on, or an export that ran while the mailbox was still syncing. People find out when the mailbox is already gone.

This tool answers two questions:
1. What is in this PST, by folder and by year? (offline, read-only)
2. Optionally, what is in my mailbox that is NOT in this PST? (read-only Microsoft Graph, with the user's own sign-in)

## Deliverable

One file, `PstCoverageCheck.ps1`.
- Runs on Windows PowerShell 5.1 and PowerShell 7.4+, on Windows 10 22H2 and Windows 11, x64 and ARM64.
- No modules and no admin. Outlook does not need to be installed: the tool reads the PST file format itself.
- The PST reader may be C# compiled at run time with `Add-Type` (for speed). It must compile on Windows PowerShell 5.1 (C# 5, .NET Framework 4.x) and on PowerShell 7.
- Network only with `-Mailbox`, and only to `login.microsoftonline.com` and `graph.microsoft.com`.
- It never writes, except `-MissingCsv`, which creates one new file.

Supported Outlook versions: PST files written by classic Outlook for Microsoft 365, Outlook 2024 and Outlook 2021, and by new Outlook for Windows (whose PST export uses the classic engine). All of these write Unicode PST. ANSI PST (Outlook 2002 and older) is refused with a clear message.

## Command line

```
PstCoverageCheck.ps1 -Pst FILE [-Json] [-Mailbox [-Tenant TEXT] [-MissingCsv FILE]]
```

- **`-Pst FILE`** (required): the PST to read. Resolve relative paths against the current folder, `\` or `/` against the current drive's root, `~` against the home folder (as in Bedrock World Finder). A missing file is a usage error.
- **`-Json`:** print one JSON object (schema below) instead of text. Nothing else goes to stdout. The sign-in prompt goes to stderr.
- **`-Mailbox`:** also compare against the signed-in user's mailbox through Microsoft Graph (see "Mailbox comparison").
- **`-Tenant TEXT`:** `common` (default), `organizations`, `consumers`, or a tenant id or domain. Only valid with `-Mailbox`.
- **`-MissingCsv FILE`:** write every missing message to a new UTF-8 CSV (with BOM, so Excel opens it). Only valid with `-Mailbox`. If FILE exists, exit 3 and write nothing. Write to `FILE.partial`, then rename; never leave a partial file. Columns: `Folder,Received,From,Subject`; `Received` is ISO 8601 local time with offset; `From` is `Name <address>` (or whichever part exists). Rows newest first. Prefix any cell that starts with `=`, `+`, `-`, `@`, tab or carriage return with `'`, so Excel never runs it as a formula.
- **Errors:** unknown or duplicate options, a missing argument, or an option that needs `-Mailbox` without it: exit 3, one stderr line starting `Error:`, no stdout.

## Reading the PST

Follow [MS-PST]. Requirements:

- **Open read-only** with `FileShare.ReadWrite`. If the file is locked (Outlook has it open), exit 2 with the finding `PST_LOCKED`: "Outlook has this file open. Close Outlook, or remove the file from Outlook's folder list, and run again."
- **Header:** magic `!BDN`, `wMagicClient` `SM`. `wVer` 23 is Unicode PST (what every supported Outlook writes); 14 or 15 is ANSI → `PST_UNSUPPORTED` ("ANSI PST from Outlook 2002 or older is not supported"). Anything else, or a bad magic, → `NOT_A_PST`. Check the header CRC (`dwCRCPartial`); a mismatch is `PST_DAMAGED`.
- **Encryption:** `bCryptMethod` 0 (none), 1 (permute) and 2 (cyclic) are all supported.
- **NDB:** NBT and BBT B-trees of any depth; data blocks, XBLOCK and XXBLOCK; subnode trees (SLBLOCK, SIBLOCK). Verify each block's trailer CRC (computed over the stored, still-encoded bytes) and `bid`. Encoding applies only to data blocks (BID internal bit 0x2 clear); XBLOCK, XXBLOCK, SLBLOCK and SIBLOCK are never encoded. The cyclic key is the low 32 bits of the block's BID.
- **LTP:** heap-on-node over several blocks, BTH of any depth, property context, table context, including a row matrix stored in a subnode. Values stored by HNID (in the heap or in a subnode).
- **Folders:** start at the message store's `PidTagIpmSubTreeEntryId` (store PC, NID 0x21). Walk the hierarchy tables from there. Folder path = display names joined by `/` from below the IPM subtree, e.g. `Inbox/Receipts`. The IPM subtree folder itself is listed as `(top)` only when it holds items. Deleted Items is a normal child of the IPM subtree and is counted like any folder. Skip search folders (NID type 0x03) without reading them. Every folder below the IPM subtree is listed, even when empty.
- **Messages:** for each row of a folder's contents table, open the message's PC (NID = row id) and read:

| property | tag | use |
|---|---|---|
| message class | 0x001A | a class that starts (case-insensitive) with `IPM.Note`, `IPM.Schedule.Meeting`, `IPM.Post` or `REPORT.` is mail; everything else (calendar, contacts, tasks, notes) is counted by class only. A missing class counts as `IPM.Note` |
| subject | 0x0037 | reports and CSV |
| delivery time | 0x0E06 | year columns; matching fallback |
| submit time | 0x0039 | when delivery time is missing (sent items, drafts) |
| internet message id | 0x1035 | matching |
| sender name / email | 0x0C1A / 0x0C1F (or 0x5D01) | reports and CSV |
| size | 0x0E08 | totals |

  A message whose PC cannot be read (bad CRC, missing block) is counted as unreadable in its folder, with `PST_DAMAGED`. The scan carries on.
- **Years** use the item's date in **local time**. An item with no date counts under `unknown`.
- **Streaming:** never load the whole file. Cope with 50 GB files and 500,000 messages. Target: 100,000 messages in under 3 minutes on PowerShell 5.1 on an ordinary laptop SSD. Print progress to stderr at most once a second, and only when stderr is a console.
- **Untrusted input:** a crafted or damaged PST must not hang, crash, or allocate unbounded memory. Detect cycles in B-trees and folder trees. Bound every count and size by the file size. Bound recursion depth at 64.

## Mailbox comparison (`-Mailbox`)

### Sign-in

OAuth 2.0 device code flow, with no app registration needed:
- client id `14d82eec-204b-4c2f-b7e8-296a70dab67e` (Microsoft Graph Command Line Tools, a public client that works for work, school and personal accounts);
- endpoint `https://login.microsoftonline.com/<tenant>/oauth2/v2.0/devicecode`, then poll `/token`;
- scopes `https://graph.microsoft.com/Mail.ReadBasic offline_access` (read-only: no message bodies or attachments).
- Write the service's `message` (code and URL) to stderr. Poll at `interval`, add 5 seconds on `slow_down`, and keep waiting on `authorization_pending`. Stop on `authorization_declined`, `expired_token`, or after 15 minutes, with exit 4.
- Keep tokens in memory only. Never print, log, or write them. On a 401 during listing, refresh once with the refresh token, then fail with exit 4.

### Listing

- `GET /v1.0/me` → `userPrincipalName` or `mail` for the report.
- Folders: `GET /v1.0/me/mailFolders?includeHiddenFolders=true&$top=100`, then each folder's `childFolders` recursively. Follow `@odata.nextLink`. Path = display names joined by `/`.
- Messages per folder: `GET /v1.0/me/mailFolders/{id}/messages?$select=internetMessageId,receivedDateTime,sentDateTime,subject,from,isDraft&$top=500`, following `@odata.nextLink`.
- Throttling: on 429 or 503, wait `Retry-After` seconds (default 10, max 120), up to 8 times per request; then exit 4. Other 5xx: retry 3 times with 2, 4 and 8 second waits.
- Record `snapshot_utc` (when listing started). A folder whose message count changed from its `totalItemCount` while being listed gets `MAILBOX_CHANGED`.
- Test hook: if env `PSTCC_GRAPH_BASE` is set and its host is `127.0.0.1`, use it in place of both service hosts, and use env `PSTCC_TEST_TOKEN` as the access token (skip sign-in). Any other host in `PSTCC_GRAPH_BASE` is a usage error (exit 3). The hook exists for the conformance suite only.

### Matching

1. **Key:** the internet message id, with whitespace and enclosing `<>` trimmed, compared case-insensitively.
2. **Fallback key:** subject (trimmed, case-insensitive; missing = empty) + time truncated to the whole second, in UTC. PST time: delivery time, else submit time. Graph time: `receivedDateTime`, else `sentDateTime`. No time = no fallback key.
3. **Order:**
   1. Pair mailbox and PST items that both have an id, by id, one-for-one (duplicates pair by count).
   2. Then, for each still-unpaired mailbox item in order of (time, folder path, subject): if it has an id, pair it by fallback key with an unpaired PST item that has **no** id; if it has no id, pair it with an unpaired PST item with the same fallback key, preferring one with no id.
   Two items that both have ids but different ids never pair.
4. Matching is mailbox-wide, not per folder: a message moved to another folder is not missing.
5. Each mailbox message ends in exactly one bucket:
   - `in_pst`: matched;
   - `after_export`: not matched, and its time is later than the newest mail item's time in the PST (an empty PST has none, so nothing is `after_export`). These arrived after the export, so they are not counted as missing;
   - `missing`: everything else.
6. PST mail items not matched to any mailbox message are `only_in_pst` (deleted from the mailbox since, or from another account). This is information, not a problem.
7. Only mail is compared. Graph lists only mail folders, and only PST mail items (by class, above) enter matching.

## Findings

| code | severity | when | message must contain |
|---|---|---|---|
| `NOT_A_PST` | error | bad magic or unknown version | `not an Outlook data file` |
| `PST_UNSUPPORTED` | error | ANSI PST | `ANSI` |
| `PST_LOCKED` | error | file cannot be opened for reading | `Close Outlook` |
| `PST_DAMAGED` | error | header CRC bad, or one or more unreadable items | the number of unreadable items, and `scanpst` (Inbox Repair Tool) as the fix, run on a copy |
| `MISSING_MAIL` | error | `-Mailbox` and missing > 0 | the count, and the oldest and newest missing date |
| `CACHED_EXPORT_LIKELY` | warning | `-Mailbox`, missing > 0, and every missing message is older than the oldest mail item in the PST | `cached`, and the advice: in Outlook, Account Settings → change "Download email for the past" to All, wait for sync, export again |
| `MAILBOX_CHANGED` | warning | a folder changed while being listed | the folder path |
| `NO_MAIL` | warning | the PST has no mail items | `no mail` |
| `PST_SUMMARY` | info | always, when the PST was read | item count, folder count, oldest and newest mail date |
| `COMPLETE` | info | `-Mailbox` and missing = 0 | `every message` |
| `AFTER_EXPORT` | info | `after_export` > 0 | the count |
| `ONLY_IN_PST` | info | `only_in_pst` > 0 | the count |

Order: errors, warnings, info; within one severity, table order.

**Verdict and exit code**, first rule that applies:
1. any of `NOT_A_PST`, `PST_UNSUPPORTED`, `PST_LOCKED`, `PST_DAMAGED` → `action`, exit 2;
2. `MISSING_MAIL` → `missing`, exit 1;
3. any warning → `check`, exit 1;
4. otherwise `ok`, exit 0.

With `NOT_A_PST`, `PST_UNSUPPORTED` or `PST_LOCKED` there is nothing to compare: skip sign-in, and print the report (or JSON) with `pst` holding only `path` and `size_bytes`, and `mailbox` null. With `PST_DAMAGED`, carry on with what could be read, including the comparison.

| exit | meaning |
|---|---|
| 0 | read fine; with `-Mailbox`, nothing missing |
| 1 | read fine; mail is missing from the PST, or a warning |
| 2 | the PST could not be read fully (`NOT_A_PST`, `PST_UNSUPPORTED`, `PST_LOCKED`, `PST_DAMAGED`) |
| 3 | usage error (one `Error:` line on stderr, no stdout) |
| 4 | sign-in or Graph failure (one `Error:` line on stderr, no stdout). Never print exception text or server error bodies. Fixed messages only: `sign-in was declined`, `sign-in code expired`, `Microsoft Graph refused the request (HTTP <code>)`, `cannot reach Microsoft`. |

## JSON (`-Json`)

```json
{
  "tool": "PstCoverageCheck",
  "version": "0.1.0",
  "verdict": "ok | check | missing | action",
  "pst": {
    "path": "C:\\full\\path.pst",
    "size_bytes": 0,
    "format": "unicode",
    "encryption": "none | permute | cyclic",
    "display_name": "",
    "items": 0, "mail_items": 0, "unreadable_items": 0,
    "oldest_mail": "ISO 8601 local with offset, or null",
    "newest_mail": "...",
    "folders": [
      { "path": "Inbox", "items": 0, "mail_items": 0, "unreadable": 0,
        "by_year": { "2024": 0, "unknown": 0 },
        "classes": { "IPM.Note": 0 } }
    ]
  },
  "mailbox": null | {
    "account": "user@example.com",
    "snapshot_utc": "...",
    "messages": 0,
    "in_pst": 0, "missing": 0, "after_export": 0, "only_in_pst": 0,
    "folders": [ { "path": "Inbox", "messages": 0, "missing": 0, "by_year_missing": { "2019": 0 } } ],
    "missing_sample": [ { "folder": "", "date": "", "from": "", "subject": "" } ]
  },
  "findings": [ { "code": "", "severity": "error | warning | info", "message": "" } ]
}
```

- Folders in tree order (hierarchy-table order, depth first). `by_year` keys sorted ascending, `unknown` last; only years with items appear.
- `missing_sample`: the 50 newest missing messages, newest first.
- The JSON never contains message ids, tokens, or anything from the Graph response other than the fields listed.

## Text report

```
PST Coverage Check 0.1.0
PST: C:\path\backup.pst (1.2 GB, Unicode, 12,345 items, 34 folders)
Mail from 2019-03-02 to 2026-12-01

Folder            2019  2020  2021  ...  Total
Inbox               12   340   ...       4,210
Inbox/Receipts       0     4   ...          88
...
```
- Year columns: only years that have items anywhere in the PST; `?` column for unknown dates when any exist. Columns fit 120 characters; with too many years, merge the oldest into `<YYYY` (older than).
- With `-Mailbox`: a second table "Missing from the PST" with the same layout over mailbox folders, then up to 20 newest missing messages (date, folder, from, subject cut to fit), then counts for in PST / missing / arrived after export / only in PST.
- Then findings, one per line: `[ERROR]`, `[WARN]`, `[INFO]`.
- Last line: `Verdict: <verdict>`.

## Safety rules

- Never write to the PST. Never call Outlook (no COM, no MAPI).
- Never send PST content anywhere. Graph requests are GETs, and the only things sent are the token and the query strings listed above.
- Never print stack traces or exception text.
- Handle any Unicode in folder names, subjects and sender names, including emoji, right-to-left text and control characters (replace C0 controls with a space in text output).

## Non-goals (v0.1)

- OST files, ANSI PSTs, Exchange Online Archive, shared mailboxes.
- Calendar, contacts and tasks comparison (they are counted by class in the PST only).
- Exporting or repairing mail. Pointing out what's missing is the job; scanpst and Outlook export do the fixing.
- macOS Outlook (`.olm`).
