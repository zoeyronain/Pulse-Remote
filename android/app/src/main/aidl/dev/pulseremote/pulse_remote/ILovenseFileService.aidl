package dev.pulseremote.pulse_remote;

// Runs in iAdb's or Shizuku's shell-rights (or root) process. Read-only, and only
// inside /storage/emulated/0/Android/data/com.lovense.wear and Lovense Remote's private
// databases folder (/data/data/com.lovense.wear/databases, root only).
interface ILovenseFileService {
    void destroy() = 57320; // called by the iAdb server (transaction 57321)

    void destroyShizuku() = 16777114; // called by the Shizuku server (its fixed destroy code)

    void exit() = 1;

    // JSON array of {"n": name, "d": isDir, "l": length, "m": modified millis}, or null.
    String list(String path) = 2;

    // Opened read-only, or null.
    ParcelFileDescriptor open(String path) = 3;
}
