# Windows Portable Devices identity probe (not connected/tested on hardware)

This separate development utility (probe.cpp, WpdRecipeProbe.exe) is not
launched by the Windows recipe app. It is distinct from download.cpp
(WpdDownload.exe), the app's explicitly confirmed C1–C4 download helper
documented in ../README.md. The identity probe remains read-only.
The only operation available with hardware is a read-only WPD identity query;
no vendor commands, settings writes, selector changes, photo reads or uploads.
It refuses ambiguous matches and requires the observed X-M5 USB VID/PID and
firmware 1.30; differing device identity is a stop condition.

Build from a VS2022 x64 dev shell in a separate output directory:

    cl /nologo /EHsc /W4 /std:c++17 <repo>\Windows\WpdProbe\probe.cpp /Fe:WpdRecipeProbe.exe /link PortableDeviceGuids.lib ole32.lib

Run only --self-test today. This tests the device ID filter with synthetic
strings; it never creates a COM apartment or enumerates devices.
--inspect-xm5 must only be run with the owner's explicit physical-test approval
and camera connected. No automatic retries or fallback to write access.
Set a bounded parent-process timeout; if it times out, stop and check device
state before proceeding. No identifiers or serial numbers should be logged.

Future physical acceptance gate:
1. Confirm exact X-M5, correct USB mode and displayed firmware. Close competing
   camera apps; connect with owner's permission. No camera changes.
2. Open the WPD probe with read-only access; validate its identity and close.
   If unsupported, investigate driver/transport rather than changing settings.
3. Confirm vendor extension capability. Windows WPD extension commands are not
   a guarantee that standard PTP GetDeviceInfo (0x1001) or the proprietary
   Fujifilm bank commands can be sent. Do not fabricate transaction responses.
4. Reuse the shared verified PTP decoding, recipe planning and restoration
   logic only after validating the actual transport response semantics.
5. Independently approve and test selector restoration and download. Preserve
   original settings and verified backup before considering upload.
6. No blind retries or writing to a different slot; verify baseline, explicit
   slot approval, readback and rollback with the owner.

API references:
- https://learn.microsoft.com/en-us/windows/win32/api/portabledeviceapi/nf-portabledeviceapi-iportabledevice-open
- https://learn.microsoft.com/en-us/windows/win32/api/portabledeviceapi/nf-portabledeviceapi-iportabledeviceproperties-getvalues
- https://learn.microsoft.com/en-us/windows/win32/wpd_sdk/device-object
- https://learn.microsoft.com/en-us/windows/win32/wpd_sdk/mtp-extension-commands

The installed Windows SDK header WpdMtpExtensions.h documents the vendor-specific
extension contract. The current probe only queries documented WPD properties
and does not call any extension operation.
