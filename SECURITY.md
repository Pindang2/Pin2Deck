# Security

## Environment

- Use the Windows host and mobile client on a trusted private network. If you need to allow TCP and UDP port 41520, apply the rules only to the **Private** profile in Windows Firewall. Do not open the port on the Public profile or set up router port forwarding.
- The host ID is a public identifier used to discover the device. Pairing uses a one-time key in the QR code and the TLS certificate fingerprint.
- Keep the Windows host and editor updated together. Run them under the same Windows account. The host's editor authentication key and TLS private key are protected by Windows DPAPI. Other programs running under the same account can also access that account's DPAPI data. For administrator deployments, use an installation folder that standard users cannot write to.
- If you lose your phone, unlink that device in **Phone Connections** in the editor. If you suspect the host key has been exposed, schedule a **Renew certificate/key** operation in the same window, then restart the host. Each registered phone must scan a new QR code.
- Nano for Android 4.0 uses older libraries compatible with API 14. This combination does not receive the latest OS security patches, and Nano's pairing key is stored in app-specific storage. Use it on a trusted home LAN, and do not install it on a device with sensitive accounts.
- User-specified WebView pages can run JavaScript. Keep Android System WebView, or Chrome if it provides WebView on the device, updated, and use HTTPS URLs. The widget's **Allowed origins** restricts top-level navigation on the phone and Nano. Site and browser policies apply to subresources loaded by the page.

## Shared Files

Treat Windows actions included in presets and backups like code: review them. Actions are excluded by default when importing. If you include them, verify the execution path and arguments, and separately approve the macro for that button in the Windows editor. **Copy AI review prompt** copies the action to the clipboard, so check for secrets and personal information before pasting it.

The host image store allows up to 256 MiB or 8,192 files. Because images may be needed during editing before a backup or save, the host does not automatically delete existing images.

## Reporting Vulnerabilities

Please report vulnerabilities privately through **Security → Report a vulnerability** in the public repository. Include the affected versions, execution environment, steps to reach the issue, expected impact, and information needed to verify it safely. Remove personal information, authentication keys, and tokens.
