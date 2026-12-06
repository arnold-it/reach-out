# Third-party software

Reach Out (open edition) is written in Delphi and links only these parts that
are not its own:

| Part | Used for | Licence |
|---|---|---|
| Embarcadero Delphi RTL and VCL | runtime library, windows | Embarcadero licence; compiled programs may be distributed freely. These are the compiler's system libraries. |
| Indy (Internet Direct), ships with Delphi | UDP and TCP sockets | dual: Indy Modified BSD licence or MPL 1.1 (https://www.indyproject.org/license/) |
| Windows APIs: CNG (bcrypt.dll), Media Foundation, WinHTTP, DPAPI | cryptography, H.264 video, WebSocket, protecting stored secrets | part of Windows |

No third-party source code is included in this repository.
