# Windows 11 capture probe

Manual checks on standard GitHub-hosted runners in this public repository. Dispatch on the `capture` branch. The default `arm64` option selects `windows-11-arm` and supports `gui`, `win-e`, `win-v`, `win-d`, and `win-l`. The `x64` option selects `windows-latest` and permits only `gui`. GitHub currently maps that label to Windows Server 2025. The script checks the actual Windows build, installation type and native architecture. A Server capture is labelled `gui-server-diagnostic` and is ineligible for a Windows 11 demonstration. Inspect the real recording before running another stage.

The workflow uses fictitious text in a real WinForms window and captures the actual desktop. The lock test ends without unlocking. A black, frozen or missing view of the lock screen does not qualify.

## Preparing the desktop for `gui`

The Windows 11 ARM64 image can present the first-sign-in privacy experience over the interactive desktop. The image-level fix is to enable Microsoft's `DisablePrivacyExperience` policy before the runner user's first sign-in. This manual workflow starts after sign-in. On a disposable runner it attempts the documented policy to prevent a new launch and may terminate the current foreground privacy host once, after confirming the exact prompt, window class, session, system path and Microsoft signature. The policy alone does not close an existing window.

The exact privacy heading must be visible in the raw UI Automation tree of the verified foreground window or a native child belonging to the same process. Diagnostics distinguish an unavailable root, missing heading, hidden heading and query error. The window title alone is insufficient. Windows Server diagnostics perform the same graphical focus and click check and skip Windows 11-specific desktop preparation.

The preparation can also dismiss the verified Start menu with Escape and close either of the two identified performance dialogs. Other windows, including OneDrive or Windows Terminal, are left alone. An unidentified or persistent overlay can fail the test. The script does not use a pending setup screen as evidence of a working desktop.

The WinForms button must be the actual target at its screen coordinates. Before video capture begins, a real click must activate the fixture and increment its counter. A second verified click changes the visible counter during recording. Success also requires a decodable MP4 and visual confirmation that the fixture appeared and that the recorded click reached it. Check the encrypted diagnostics if no recording was started.

[Runner image issue](https://github.com/actions/runner-images/issues/14069) · [Electron workaround](https://github.com/electron/electron/pull/54535) · [Microsoft policy](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-privacy#disableprivacyexperience)

## Evidence and visibility

Configure the repository variable `CAPTURE_RECIPIENT_PUBLIC_KEY` with Base64 DER SubjectPublicKeyInfo for an RSA key of at least 3072 bits. The dispatch form does not accept a replacement key. Keep the matching private key in protected storage outside GitHub and the runner. Check the public key fingerprint against that key before dispatching.

The runner encrypts recordings, timing marks and diagnostics using AES-256-GCM and wraps the random AES key using RSA-OAEP-SHA256. It saves only `evidence.enc.json` in a draft release named `capture-<stage>-<run-id>-<attempt>`. Drafts are for authorized repository operators. Keep them as drafts. Public Actions logs retain the workflow commands and run metadata.

Before trusting a download, check the draft, run ID, attempt, reviewed commit and workflow in GitHub, and compare the asset SHA-256 with the published asset metadata returned to the operator by the API. Authenticated encryption verifies integrity of the envelope, independently of who supplied it. Use `scripts/Unprotect-Evidence.ps1` locally to recover the ZIP and inspect the MP4. After verifying the required private copy, delete the draft and remove the run logs when they are no longer needed. Deletion does not withdraw copies already downloaded.

The job uses only the built-in token of this repository for draft storage. There are no Actions artifact uploads, cache uploads, external credentials, or larger runners. Each manual job has a five-minute timeout.

[Standard GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) · [GitHub Releases](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases)
