# Riff-Raff security and privacy audit

Reviewed the clean `v0.5.1` source tree at `300901e`, the Git history available locally, and the locally retained v0.5.1 Developer ID release ZIP. The review covered credential handling, local storage, commands and workflows, network diagnostics, test isolation, and release permissions.

## Secret scan and release verification

- A local redacted scan examined 291 distinct Git blob versions, 37 commit and tag objects, and the decompressed artwork archive. It found zero matches for private key blocks, common token formats, credentials in URLs or headers, and high-diversity credential assignments. No credential-bearing filenames matched in tracked paths or local history. This signature-based scan has incomplete coverage for custom or encoded secrets and history unavailable locally.
- The release ZIP matches the locally recorded SHA-256. The app reports version 0.5.1, and its Developer ID signature, hardened runtime flag and signing timestamp verified. A targeted check of the executable found zero credential-pattern matches. The ZIP name inventory contained no app histories, configuration files, embedded key files, or Git metadata. The distributed signature lacks the debugger entitlement.
- Image metadata inspection found editing-tool metadata in app icons and the artwork preview. The README screenshots had no detected author or location fields. Tracked Xcode user state exposes a developer account name in a path.
- Xcode's Analyse action succeeded. A synthetic Foundation write under a standard `022` umask produced a `0755` directory and a `0644` JSON file. Inspection was limited to repository data, release artefacts and synthetic fixtures. Automatic review blocked downloading and executing a third-party scanner, so the scan used local tools.

## Findings

### High · Workflow values can become shell code

File paths, the typed argument and previous step output enter shell templates through general-purpose string substitution. The expanded string then reaches the in-app shell or Terminal. A user who runs a configured workflow on a selected file or on output produced by another tool can trigger shell interpretation of data the workflow intended to use as an argument. Keyword shell templates also support raw expansion as an explicit shell-input feature.

Define a shell-specific substitution contract that treats dynamic values as arguments. Preserve intentional raw shell input through an explicit, separately documented mode. Cover filenames with spaces and nontrivial characters, multiline output, and both execution routes in the migration tests. [Workflow expansion and execution](../RiffRaff/Commands/WorkflowRunnerService.swift#L154), [placeholder replacement](../RiffRaff/Commands/WorkflowRunnerService.swift#L251), [keyword expansion](../RiffRaff/Config/RiffRaffConfig.swift#L159).

### High · Clipboard capture and derived output persist as plaintext

Clipboard history is enabled by default and saves unmarked text and source app names. Some apps place credentials on the clipboard without concealment or transient markers. The drawer's ordinary **Copy** action also writes a normal string, so copied HTTP headers, Git diffs and shell output are eligible for capture. Password generation and the explicit Regex, Diff and conversion copy paths already use transient or concealed items. Clearing history schedules a delayed write, so an immediate app exit can leave the previous on-disk history in place.

Make persistent capture an explicit choice. Use transient items for sensitive drawer output, and make a clear operation durable before reporting completion. Protect config and histories with owner-only permissions, including existing files. The reproduced POSIX modes apply where parent directory permissions permit access. Owner-only modes still leave plaintext visible to the owning user and their backups. [Default setting](../RiffRaff/Config/RiffRaffConfig.swift#L443), [clipboard capture and save](../RiffRaff/Search/ClipboardHistoryService.swift#L118), [drawer copy](../RiffRaff/Commands/CommandRunnerService.swift#L201).

### Medium · Git previews inherit repository configuration

The Git preview disables lazy network fetches, optional locks, hooks, external diffs, text conversion and the configured clean filter drivers it discovers. The installed Git CLI still reads repository configuration and its includes. Those overrides are useful hardening, but the audit could not establish a general filesystem or process-execution boundary for an untrusted local Git directory.

Treat local repository metadata as a trust boundary. Verify helper execution and external file access against fixtures, then isolate the Git subprocess or constrain the preview to inputs with a defined trust model. [Git runner](../RiffRaff/Commands/GitWorktree.swift#L24), [filter handling](../RiffRaff/Commands/GitWorktree.swift#L99), [Git security guidance](https://git-scm.com/docs/git#_security).

### Medium · Command output and conversions can exhaust local resources

Workflow output grows in an unlinked file, then the app reads it in full and accumulates output across steps. The drawer caps the final display after those allocations. The direct shell runner also has an unbounded final pipe read, which can wait for an inherited writer after the original shell exits. Base64 conversions operate on whole files, and clipboard history limits entry count without limiting bytes per entry.

Bound captured bytes at the source, including workflow output used by later steps. Give the shell runner a bounded drain and enforce limits before allocating conversion or clipboard buffers. Report truncation explicitly where later steps depend on complete data. [Workflow temporary file and read](../RiffRaff/Commands/ManagedWorkflowShell.swift#L24), [shell final read](../RiffRaff/Commands/CommandRunnerService.swift#L101), [Base64 handling](../RiffRaff/Commands/ConversionTools.swift#L69), [clipboard recording](../RiffRaff/Search/ClipboardHistoryService.swift#L88).

### Medium · Hosted tests can touch live user state

The test target loads the app executable. The app delegate constructs the normal Application Support stores and enables clipboard monitoring during startup. Individual tests and screenshot views use fixtures, but their host can still load the real stores and observe clipboard changes. That path is visible in the startup code. The audit avoided starting another suite while checking it.

Give hosted tests a fixture-only startup path that skips the normal clipboard monitor, global hotkey registration and personal stores. Exercise that isolation before running screenshot capture in a developer session. [Test host configuration](../RiffRaff.xcodeproj/project.xcproj#L128), [production store initialisation](../RiffRaff/App/AppDelegate.swift#L7), [startup monitoring](../RiffRaff/App/AppDelegate.swift#L106).

### Medium · Shell text has a longer lifetime than the drawer

The in-app shell receives the command as a process argument. Terminal hand-off writes command text to a temporary script that deletes itself when it runs. An accepted hand-off whose script never starts can leave the file behind. Closing the in-app drawer releases the preview copy handler and clears headers, but retains the command title and body in memory until a later command replaces them.

Keep credentials in the user's credential mechanism. For launcher-owned data, clear retained text when the drawer closes and give Terminal hand-off files restrictive creation permissions and bounded cleanup. [Drawer close](../RiffRaff/Commands/CommandRunnerService.swift#L210), [Terminal hand-off](../RiffRaff/Commands/CommandRunnerService.swift#L240), [shell arguments](../RiffRaff/Commands/CommandRunnerService.swift#L289).

### Low · Release entitlements and error logs disclose more than needed

The verified release declares Contacts, Calendars and Location resource entitlements. The review found no corresponding call sites, and access to those resources depends on macOS authorisation. The Finder Automation entitlement supports an existing feature. Trash failures log the full target path, and storage failures pass through error descriptions that can contain paths.

Remove unused declarations and verify the exported app's entitlement keys. Keep error logs to operation names and error codes where a full path adds no diagnostic value. Consider removing the tracked Xcode user state and stripping editing metadata from exported art. [Project entitlements](../RiffRaff.xcodeproj/project.xcproj#L53), [trash failure log](../RiffRaff/Actions/MicroSidebarBuilder.swift#L875), [clipboard error logs](../RiffRaff/Search/ClipboardHistoryService.swift#L139).

## Controls verified by inspection

- Network diagnostics and public IP lookup use explicit launcher actions. HTTP previews enforce a deadline and output limits, stop at the first response, and restrict HTTPS to an ephemeral session with credential storage, cookies and caching disabled. The plaintext HTTP URL is passed through stdin to a fixed executable.
- Certificate inspection uses the macOS trust result, including hostname evaluation. The release uses Keychain-backed notarisation credentials and checks signing, Gatekeeper and the notarisation ticket before publication.
- Launcher history records shell executable names and SSH hosts and ports. The reviewed paths do not save shell arguments or SSH usernames in ranked history. The app has no third-party package dependencies declared in its Xcode project.
