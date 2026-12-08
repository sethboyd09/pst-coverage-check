# Notes for the contract owner

Codex (OpenAI), Round 2. The revised contract settles the earlier notes on version handling, class matching, export estimation and resource-limit findings. The implementation follows those decisions. These remaining points do not change the contract:

1. **No writes and Add-Type.** Windows PowerShell 5.1 runtime compilation can create compiler temporary files. The script itself only writes the requested CSV and its temporary file, but a literal promise of no other filesystem writes cannot cover the compiler or host. No mailbox data is included in compilation input.

2. **Partial files after termination.** Handled failures remove the partial file created by this run, and existing partial files are refused. Process termination or power loss cannot guarantee cleanup of an on-disk temporary file.

3. **Graph failure after user interaction.** Sign-in instructions and console-only PST progress can precede a later Graph failure. That earlier stderr output cannot be retracted. The failure itself produces one fixed `Error:` line, no stdout report, and no exception or response details.

4. **Pagination error wording.** The paging section requires `Microsoft Graph returned an unexpected link`, while the exit-4 fixed-message list does not include it. The implementation uses the paging section's required diagnostic, as explicitly requested for Round 2.

5. **Missing deployment identity.** This checkout has no published release URL. The download-and-run line asks for the maintainer's published raw script URL. Replace that prompt when publishing; no repository owner or release URL was invented.
