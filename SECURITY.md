# Security and privacy

PST Coverage Check inspects potentially damaged Outlook exports. It opens the PST with read access and `FileShare.Read`, allowing other readers while refusing files open for writing. It never retries with read/write sharing, never modifies the PST, and never invokes Outlook, COM, or MAPI. It does not repair files. Close Outlook before checking an export.

The reader validates the supported header, CRCs and block identifiers, checks disk ranges before reading, and limits allocations, traversal depth, cycles, retained metadata, and total work. Unknown encryption methods are reported as unsupported with their hex value. A failed message PC is counted as unreadable while the scan continues. Failed folder tables are reported by structure and folder path; they do not add an unreadable item, and their reasons remain visible alongside any unreadable count. Unexpected property types, malformed values and invalid dates are treated as absent. Oversized display-only sender values are discarded; global work and memory limits still apply. Decoded bytes cannot exceed 16 times the file size plus 256 MB, counting each read of shared blocks. Work or memory ceilings stop the scan with `PST_LIMIT` and partial counts, rather than marking the stopped item as damaged. These checks reduce the risk from crafted input; live tests and review remain necessary before relying on a new release.

## Network access

Without `-Mailbox`, the tool makes no network requests. With `-Mailbox`, it uses Microsoft's device-code sign-in service at `login.microsoftonline.com` and the signed-in user's mail metadata at `graph.microsoft.com`. It requires TLS 1.2 or later, disables HTTP redirects, and uses the system proxy with default credentials. Pagination links must have the same scheme, host and port as the Graph base, with no user information or fragment. Graph controls the path and query of its links; URLs built by the tool use fixed metadata queries and escaped folder IDs. Rejected links are never requested. Each request has a 100-second deadline, including reading its response body. Device-code requests, each token poll, token refresh and Graph listing requests retry connection failures, timeouts and other 5xx responses three times with 2/4/8-second waits. HTTP 429 and 503 use up to eight retries with `Retry-After` (default 10 seconds, capped at 120). Declined and expired sign-in responses stop immediately. The optional account-name lookup continues immediately on any failure.

Microsoft receives the public client ID, requested scopes, tenant, device-code or refresh-token authentication parameters, bearer access token, Graph resource paths, and pagination/query parameters. Microsoft Graph receives requests for your account identity, folders, and basic message metadata. No PST bytes, paths, message IDs, subjects, senders, dates, or counts from the PST are sent to Microsoft or to the project maintainers.

All mailbox resource requests are GETs. Authentication uses POST. The requested `Mail.ReadBasic` permission does not authorize changing messages or reading bodies and attachments. `User.Read` supplies the account name; if `/me` fails, comparison continues with a null account. `offline_access` allows token refresh during the running comparison, using the same scopes. The tool does not request write permissions. Organizational consent and sign-in policies still apply.

Response JSON is parsed without converting date-like strings into dates. Each page is processed as it arrives, and raw message objects are discarded after projecting the fields needed for matching and missing-message reports. Every folder's children are requested, including when its reported child count is zero.

For offline conformance testing only, `PSTCC_GRAPH_BASE` can replace both service bases with a server whose host is `127.0.0.1`; `PSTCC_TEST_TOKEN` supplies its access token and skips sign-in. Other hosts are rejected as usage errors. The local hook can use HTTP. Do not set these variables during a real mailbox check or put a real Microsoft token in the test variable.

## Tokens and local output

Access and refresh tokens are kept only in process memory. The tool does not persist them, print them, or create a token cache. Token references are cleared at completion; managed memory is not guaranteed to be immediately overwritten. Device-code sign-in instructions are deliberately displayed on stderr so you can authenticate. Never share the code while it is active.

Reports may contain your account name, PST path, folder names, message subjects, sender details, dates, and counts. JSON and CSV do not include message IDs, access tokens, refresh tokens, bodies, or attachments. Treat reports as mailbox data. Text reports replace control characters; CSV cells that begin with Excel formula triggers are escaped with an apostrophe.

Reports and JSON use the PowerShell success stream, so capturing, piping and redirecting them works inside a session. Errors and sign-in instructions use stderr. Only the script entry path temporarily changes console output encoding to UTF-8 and enables TLS 1.2 or newer; both process settings are restored before returning, including after handled failures. Dot-sourcing changes neither setting.

The tool writes only a newly requested `-MissingCsv` output and its temporary `.partial` file. It refuses existing files and promotes the temporary file without overwriting the destination. Handled failures remove the temporary file it created. Forced termination and power loss can leave a partial CSV containing private metadata. PowerShell's runtime C# compilation may also use its own compiler temporary files; these contain code, not mailbox data. Download commands and explicitly redirected output are separate user-directed writes.

Errors use fixed messages. Server error bodies, caught exception text, and stack traces are not displayed. The script has no telemetry or remote logging. Host tools, session transcripts, endpoint protection, crash dumps, or operating-system paging can retain data independently of this script.

## Reporting a security issue

Contact the project maintainer through the repository's private security-reporting channel if available. If the maintainer has not published a private contact, open an issue asking for one and describe only the general class of issue.

Do not attach real PST files, mailbox exports, authentication codes, tokens, reports, or CSVs to public issues. Send a minimal synthetic example, the tool version, Windows and PowerShell versions, and reproduction steps. Use invented addresses and subjects. Share a sensitive reproduction only after agreeing on a private channel with the maintainer.
