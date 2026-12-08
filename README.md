# PST Coverage Check

Check an Outlook export before you lose access to the original mailbox. Outlook can report a successful export even when it exports only the mail cached on your computer.

PST Coverage Check lists the contents of a `.pst` by folder and year. With `-Mailbox`, it signs you in to Microsoft and checks which messages in your mailbox are absent from the export. A message moved to a different folder can still match.

It opens the PST read-only. It needs no Outlook installation, modules, administrator access, or app registration.

## Download and run

Use Windows PowerShell 5.1 or PowerShell 7.4 or later on Windows 10 22H2 or Windows 11. Download `PstCoverageCheck.ps1` from this project's published release. The following single line asks for the published script's raw download URL and your PST path, downloads the script into the current folder, and runs it:

```powershell
Invoke-WebRequest -UseBasicParsing -Uri (Read-Host 'Published PstCoverageCheck.ps1 download URL') -OutFile .\PstCoverageCheck.ps1; if ($?) { powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\PstCoverageCheck.ps1 -Pst (Read-Host 'PST path') }
```

The repository has no publishing URL configured yet; use the URL supplied by the project maintainer. Review downloaded scripts before running them. The download command writes the script itself; checking a PST writes nothing unless you request a CSV.

## Examples

Check a PST without making any network requests:

```powershell
.\PstCoverageCheck.ps1 -Pst 'C:\Backups\mail.pst'
```

Compare it with your signed-in mailbox and save the missing messages' metadata to a new CSV:

```powershell
.\PstCoverageCheck.ps1 -Pst 'C:\Backups\mail.pst' -Mailbox -MissingCsv '.\missing.csv'
```

Produce JSON for another tool:

```powershell
pwsh -NoProfile -File .\PstCoverageCheck.ps1 -Pst '.\mail.pst' -Mailbox -Json
```

Use `-Tenant organizations`, `-Tenant consumers`, or your tenant ID or domain if you need to restrict sign-in. `-Tenant` and `-MissingCsv` require `-Mailbox`. Relative paths use your current folder; `~` uses your home folder; a single leading slash uses the current drive's root. Quote paths containing spaces.

If the `-Pst` value starts with `-`, prefix it with `.\`: use `-Pst '.\-backup.pst'`. Quoting `'-backup.pst'` alone still looks like an option to the argument parser.

JSON and text use PowerShell's success stream, so in-session capture, pipelines and redirection work:

```powershell
$report = & .\PstCoverageCheck.ps1 -Pst '.\mail.pst' -Json | ConvertFrom-Json
.\PstCoverageCheck.ps1 -Pst '.\mail.pst' -Json > .\report.json
```

Process output from `powershell -File` uses UTF-8, including Unicode folder names. In-session `>` uses your shell's normal file encoding (UTF-16LE in Windows PowerShell 5.1; UTF-8 in PowerShell 7). Dot-sourcing loads functions without changing console encoding or TLS settings; running the script restores both settings before returning.

## Microsoft sign-in

With `-Mailbox`, Microsoft gives you a code and a sign-in address. Open that address, enter the code, and choose the account whose mailbox you exported. Sign-in instructions go to stderr, including when you request JSON.

The consent screen names **Microsoft Graph Command Line Tools**, the Microsoft public client specified for this tool. It requests `Mail.ReadBasic` to read basic mail metadata, `User.Read` to show your account name, and `offline_access` to refresh the session during a long listing. Refresh requests send the same scopes. It does not request permission to modify mail or read message bodies or attachments. Your organization's policies may prevent consent or device-code sign-in.

Access and refresh tokens stay in process memory and are discarded when the run finishes. There is no saved sign-in cache. Each new run signs in again.

If the account-name lookup fails, comparison continues and JSON reports `mailbox.account` as `null`. The connection uses the system proxy with default credentials. Sign-in requests (the initial device code and each token poll), token refresh and Graph listing requests retry connection failures, 100-second request timeouts and other 5xx responses three times, waiting 2, 4 and 8 seconds. HTTP 429 and 503 instead use `Retry-After` (default 10 seconds, capped at 120), up to eight retries per request. Declined and expired sign-in responses stop immediately. The optional account-name lookup carries on immediately after any failure.

## Reading the report

The first table counts readable PST items by folder and local calendar year, including calendar and contact items. Every readable item can match a Graph message, including sharing invitations that Outlook assigns a different class. Classes decide mail totals and the only-in-PST count. An unknown date appears under `?`; if many years exist, `<YYYY` combines years before that year. Empty folders are listed. Search folders are skipped. Deleted Items is included.

With `-Mailbox`, the report adds a missing-mail table, up to 20 recent examples, and four counts:

- **In PST:** matched anywhere in the file, first by message ID, then by subject and timestamp under the fallback rules.
- **Missing:** mailbox mail that could not be matched and was not dated after the export estimate.
- **Arrived after export:** unmatched mail newer than the newest PST mail date at or before the file's last-write time plus one day. This ignores junk far-future dates. Without an eligible PST mail date, nothing enters this bucket. Message dates and file modification times do not establish the actual export-completion time.
- **Only in PST:** unmatched PST mail, which may have been deleted from the mailbox or come from another account.

Findings follow the tables. A likely cached export means every missing message predates the oldest PST mail. In Outlook, open Account Settings, change **Download email for the past** to **All**, wait for synchronization to finish, and export again. If the PST is damaged, run **scanpst (Inbox Repair Tool) on a copy** and check that copy again. An unreadable message is counted separately; the tool keeps scanning. Failed contents and hierarchy tables name the folder without adding an unreadable item. If both structures and messages failed, the finding includes both. Close Outlook before scanning: a PST open for writing is reported as `PST_LOCKED`, even if its writer allows shared access.

The final verdict is `ok`, `check`, `missing`, or `action`. An offline `ok` means the PST was read successfully; a mailbox comparison supplies the evidence about missing mailbox mail. A changing mailbox can produce a warning, so check again after activity settles if needed.

The optional CSV contains every missing message's folder, received or sent timestamp, sender, and subject, newest first. It uses UTF-8 with a BOM for Excel. Formula-like cells are prefixed with an apostrophe. Existing destination and `.partial` files are refused. The tool creates its own `.partial` file and renames it after completion, removing it on a handled failure. A terminated process or power loss can leave that temporary file; inspect or remove it before trying the same name again.

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | PST read successfully; with comparison, nothing missing and no warnings |
| 1 | Missing mail or a warning; review the findings |
| 2 | Unsupported, locked, inaccessible, damaged, invalid, or limit-stopped PST; counts may be incomplete |
| 3 | Invalid arguments, missing file, or unusable CSV destination |
| 4 | Microsoft sign-in or Graph request failed |

Usage and Graph failures produce a fixed `Error:` line on stderr and no report on stdout. JSON contains no message IDs or authentication tokens. Its missing sample contains at most 50 messages.

## Limits and privacy

Version 0.1 reads version-23 Unicode PST files with none, permute, or cyclic encoding. ANSI PST, OST (including version 36/37), Windows Information Protection protected PST, unknown encryption methods, `.olm`, shared mailboxes, Exchange Online Archive, and a separate calendar/contact/task comparison are outside its scope. Missing, unexpected or malformed property values are treated as absent, including oversized display-only sender fields; invalid or post-year-9000 dates appear as unknown. Sender addresses prefer the SMTP property, falling back to the legacy sender address. A fallback subject-and-second match is less precise than a message ID. Matching duplicate IDs uses their counts.

The reader streams disk blocks and keeps matching metadata in memory. Its design targets 50 GB files and 500,000 messages. Measured: a 3.1 GB PST with 37,456 items scans in about 5 seconds with a peak of about 160 MB of memory; larger files have not been measured. Safety limits include a depth of 64, 8 KB physical blocks, one million block references per node, 1 MB per requested property value, two million items, 100,000 folders, folder paths of 16,384 characters, and 134,217,728 retained text characters. Decoded blocks have a work budget of 16 times the file size plus 256 MB; shared blocks count on every read. Work or memory ceilings stop the scan with `PST_LIMIT`, exit 2, and partial counts that can still be compared. Graph pages are processed as they arrive, retaining only matching and report metadata. The Graph listing also has depth, page, folder, item, and response-size limits.

PST contents are never uploaded. Offline checks make no network requests. Mailbox checks send authentication requests to Microsoft sign-in and GET requests to Microsoft Graph; they never send PST subjects, senders, dates, IDs, or file paths. Reports and CSVs contain private metadata: store and share them accordingly. See [SECURITY.md](SECURITY.md) for details.

For contributors, dot-sourcing the script loads its functions without starting a scan. Run `tests/Run-Tests.ps1` in each supported shell for offline unit tests. The independently maintained `conformance/` suite exercises broader PST layouts and a local mock Graph server. Environment variables `PSTCC_GRAPH_BASE` and `PSTCC_TEST_TOKEN` are reserved for that suite. The override accepts only host `127.0.0.1`; clear those variables for normal use.

## Tested with

| What | Versions | How |
|---|---|---|
| Windows PowerShell | 5.1 | unit tests, conformance suite, real PSTs (locally and in CI) |
| PowerShell | 7.7 locally; the runner's PowerShell 7 in CI | unit tests, conformance suite, real PSTs |
| Windows | 11 (x64 locally); Windows 11 Arm, Server 2025 and Server 2022 in CI | all of the above |
| Outlook | classic Outlook for Microsoft 365, Current Channel (build 16.0.20625.20174, x64) | real PSTs |

Real files, December 2026:

- A 3.1 GB PST of 37,456 items exported with Outlook's Import/Export wizard from an IMAP mailbox. Per-folder item counts and message classes matched Outlook's own counts exactly. The file was unchanged afterwards (SHA-256 checked).
- The same PST after Outlook had opened and browsed it. Outlook rewrites large folders' contents tables, with values that an earlier build misread; this build reads it with the same counts.
- The same PST while Outlook still had it open: `PST_LOCKED`.
- An ANSI (Outlook 97-2002 format) PST written by Outlook: `PST_UNSUPPORTED`.

Outlook 2016, 2019, 2021 and 2024 write the same Unicode PST format (version 23) as Microsoft 365 but were not tested directly. The mailbox comparison (`-Mailbox`) is covered by the conformance suite's mock Microsoft Graph server; it has not yet been run against a real Microsoft 365 or Outlook.com mailbox.

Conformance suite: 44 cases written independently of the reader from the public [MS-PST] specification, covering all three encodings, deep B-trees, multi-block heaps, subnode trees, damaged and hostile files, a 20,000-message file, and Graph paging, throttling and failures.
