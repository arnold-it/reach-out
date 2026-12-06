# Building Reach Out (open edition)

You need **Embarcadero Delphi 13** (Florence) for Windows. The free
Delphi Community Edition works; check its licence terms for commercial use.
Nothing else is needed: the program uses only the Delphi RTL/VCL, Indy (which
comes with Delphi) and Windows itself (CNG for cryptography, Media Foundation
for H.264 video, WinHTTP).

1. Open `Source\Reach.dproj` in Delphi.
2. Choose the **Release** configuration and the **Win32** or **Win64**
   platform.
3. Project > **Build** Reach (Build, not Compile, so `Changes.rc` is compiled
   into `Changes.res`).
4. The program is `Source\Win32\Release\Reach.exe` (or `Win64\Release`).

Reach.exe is one file and needs no installation. At its first start it asks
for the address of a Reach Out server (or uses the one on the same PC).

The Community Edition has no command-line compiler. With a Professional or
higher edition you can also build with `msbuild Source\Reach.dproj
/p:Config=Release /p:Platform=Win32` from a RAD Studio command prompt.

## Optional: the support service

`Reach.exe /install` (as administrator) installs the "Reach Support Agent"
service, which lets an active, consented session work with UAC prompts and the
Windows sign-in screen. `Reach.exe /uninstall` removes it.
