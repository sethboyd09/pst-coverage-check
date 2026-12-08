# Security and privacy

PST Coverage Check inspects potentially damaged Outlook exports. It opens the PST with read access and shared read/write access, never modifies it, and never invokes Outlook, COM, or MAPI. It does not repair files. Close Outlook before checking an export so it is not changing during the scan.

The reader validates the supported header, CRCs and block identifiers, checks disk ranges before reading, and limits allocations, traversal depth, cycles, retained metadata, and total work. A failed message is counted as unreadable while the scan continues. These checks reduce the risk from crafted input; live tests and review remain necessary before relying on a new release. Unusual valid files can exceed safety limits and be reported as damaged.

## Network access

Without `-Mailbox`, the tool makes no network requests. With `-Mailbox`, it uses Microsoft's device-code sign-in service at `login.microsoftonline.com` and the signed-in user's mail metadata at `graph.microsoft.com`. It requires TLS 1.2 or later, disables HTTP redirects, and restricts pagination to the permitted Graph resources and metadata fields.

Microsoft receives the public client ID, requested scopes, tenant, device-code or refresh-token authentication parameters, bearer access token, Graph resource paths, and pagination/query parameters. Microsoft Graph receives requests for your account identity, folders, and basic message metadata. No PST bytes, paths, message IDs, subjects, senders, dates, or counts from the PST are sent to Microsoft or to the project maintainers.

All mailbox resource requests are GETs. Authentication uses POST. The requested `Mail.ReadBasic` permission does not authorize changing messages or reading bodies and attachments. `offline_access` allows token refresh during the running comparison. The tool does not request write permissions. Organizational consent and sign-in policies still apply.

For offline conformance testing only, `PSTCC_GRAPH_BASE` can replace both service bases with a server whose host is `127.0.0.1`; `PSTCC_TEST_TOKEN` supplies its access token and skips sign-in. Other hosts are rejected as usage errors. The local hook can use HTTP. Do not set these variables during a real mailbox check or put a real Microsoft token in the test variable.

## Tokens and local output

Access and refresh tokens are kept only in process memory. The tool does not persist them, print them, or create a token cache. Token references are cleared at completion; managed memory is not guaranteed to be immediately overwritten. Device-code sign-in instructions are deliberately displayed on stderr so you can authenticate. Never share the code while it is active.

Reports may contain your account name, PST path, folder names, message subjects, sender details, dates, and counts. JSON and CSV do not include message IDs, access tokens, refresh tokens, bodies, or attachments. Treat reports as mailbox data. Text reports replace control characters; CSV cells that begin with Excel formula triggers are escaped with an apostrophe.

The tool writes only a newly requested `-MissingCsv` output and its temporary `.partial` file. It refuses existing files and promotes the temporary file without overwriting the destination. Handled failures remove the temporary file it created. Forced termination and power loss can leave a partial CSV containing private metadata. PowerShell's runtime C# compilation may also use its own compiler temporary files; these contain code, not mailbox data. Download commands and explicitly redirected output are separate user-directed writes.

Errors use fixed messages. Server error bodies, caught exception text, and stack traces are not displayed. The script has no telemetry or remote logging. Host tools, session transcripts, endpoint protection, crash dumps, or operating-system paging can retain data independently of this script.

## Reporting a security issue

Contact the project maintainer through the repository's private security-reporting channel if available. If the maintainer has not published a private contact, open an issue asking for one and describe only the general class of issue.

Do not attach real PST files, mailbox exports, authentication codes, tokens, reports, or CSVs to public issues. Send a minimal synthetic example, the tool version, Windows and PowerShell versions, and reproduction steps. Use invented addresses and subjects. Share a sensitive reproduction only after agreeing on a private channel with the maintainer.
