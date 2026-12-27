# Setu

Joins the phone and a Windows PC: clipboard both ways, screenshots and one-time codes to the PC.

- `setud` runs on the phone as `mobile`, outside SpringBoard, and hooks nothing. It waits on port 47815 and uses no power while no PC is there.
- `pc/` is the Windows program: one small file, compiled with the C# compiler that Windows brings along. It looks for the phone on the cable first (through Apple's driver), then on the same Wi-Fi.
- `SetuWire.h` describes the connection: both sides prove that they have the same key, then every message is encrypted (AES-256-CTR) and signed (HMAC-SHA256) with keys for that connection only. The key is made on the phone and handed over by cable. Nothing goes through the internet.
- What an app marks as "this device only" is never sent. On the PC, what a password manager marks as private is not sent either.
- Screenshots are PNG files that appear in the photo library's newest folder; they are saved to `Pictures\Setu`.

The log has kinds and sizes, never contents.
