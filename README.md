# Reach Out (open edition)

Reach Out is a remote support program for Windows: one person gets help, the
other gives it. The helped PC shows a 9-digit ID and asks before anything is
shared; the helper sees the screen and, when allowed, controls it. Sessions
are end-to-end encrypted (ECDH P-256 + AES-256-GCM) and go directly between
the two PCs when possible, otherwise through a Reach Out server (relay).

This repository is the **open edition** of the Reach Out client (Reach.exe).
It is the same program as the free download, without the Pro parts.

| | Open edition (this source) | Reach Out Pro (arnoldit.nl) |
|---|---|---|
| Screen sharing, control, consent, pause/stop | yes | yes |
| Chat, clipboard, file transfer, several screens, sound | yes | yes |
| Restart and reconnect, sign-in screen, support service | yes | yes |
| Address book with sync, history, session reports | yes | yes |
| IT menu: health checks, clean-up, scripts | - | yes |
| PC Move (move settings to a new PC) | - | yes |

What the server allows (number of PCs, speed, paid licence keys, branding)
is decided by the Reach Out server the program connects to, not by this
client. The server (Reach Out Relay server and its Manager) is not part of
this repository; it is a free download from arnoldit.nl.

## Building

See [BUILDING.md](BUILDING.md).

## Licence

Copyright (C) 2025-2026 Jonker IT.

Reach Out open edition is free software: you can redistribute it and/or
modify it under the terms of the **GNU Affero General Public License,
version 3** ([LICENSE](LICENSE), SPDX: `AGPL-3.0-only`). It comes with
no warranty. A commercial licence without the AGPL terms is available from
Jonker IT; contributions are welcome under [CONTRIBUTING.md](CONTRIBUTING.md).
Third-party parts and their licences are listed in
[THIRD-PARTY.md](THIRD-PARTY.md). "Reach Out" and its logo are the name and
mark of Jonker IT; a changed build you publish must use another name.

## How the open and Pro editions fit together

`Source\ReachExtensions.pas` (and a few hooks in `ReachSession.pas` and
`ReachCapture.pas`) are where the closed Pro units plug in. In this edition
the hooks are empty, so the IT menu stays hidden and a helper asking for IT
checks or scripts is told they are not part of this build.

## Protocol

`Docs\PROTOCOL.md` describes the relay and PC-to-PC protocol.
