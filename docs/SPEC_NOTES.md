# Notes for the contract owner

The implementation follows `docs/SPEC.md` v0.1. The points below need the owner's decision; they do not change that contract.

1. **Unicode version gate.** The contract accepts only `wVer == 23` and calls all other non-ANSI versions `NOT_A_PST`. Microsoft [MS-PST HEADER](https://learn.microsoft.com/en-us/openspecs/office_file_formats/ms-pst/c9876f5a-664b-46a3-9887-ba63f113abf5) describes Unicode versions as greater than or equal to 23 and specifically discusses version 37 and WIP encoding. The tool deliberately implements the narrower contract. The statement that every supported Outlook export writes version 23 needs live verification.

2. **What is counted by year.** The properties table calls class filtering mail-specific, while the JSON and table wording use all items. The reference inventory counts all readable items by year and by class; the implementation does the same. Only mail enters date bounds and matching.

3. **Export time is inferred.** The newest dated mail item is not the export-completion time. A failed export can omit a recent range that the algorithm labels `after_export`. The implementation follows the specified rule, and the README explains the estimate.

4. **No writes and Add-Type.** On Windows PowerShell 5.1, runtime compilation can create compiler temporary files. The script itself only writes the requested CSV and its temporary file, but a literal promise of no other filesystem writes cannot cover the compiler or host. No mailbox data is included in compilation input.

5. **Partial files after termination.** The tool removes the partial file it creates on success and handled failure, and refuses an existing partial file. A process kill or power loss cannot guarantee cleanup of an on-disk temporary file. Existing partial files are preserved rather than deleted as though the current run owned them.

6. **Resource limits.** The contract requires bounded hostile-input handling without specifying absolute memory limits. The implementation has explicit ceilings documented in README and the handoff. A structurally valid file exceeding them gets `PST_DAMAGED`. Large-file performance and the adequacy of these limits need measurement on the owner's real PSTs.

7. **Graph failure after user interaction.** The contract asks for one stderr error line on exit 4, and separately requires sign-in instructions and console-only PST progress. Earlier interactive stderr output cannot be retracted if Graph later fails. Failures themselves produce exactly one fixed `Error:` line, no stdout report, and no exception or response details.

8. **Missing deployment identity.** This checkout has no git remote or release URL. The download-and-run line asks for the maintainer's published raw script URL. Replace that prompt with the final project's trusted release URL when publishing. No unverified repository owner or URL was invented.
