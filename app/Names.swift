// Names.swift: the one small table that turns a process into words Marko can read. Extend it here, nowhere else.
// Applications are named by their own display name (Info.plist); this table is for everything that is not an app.
import Foundation

enum Names {
    /// executable name (lower case) -> what it is, in plain words
    static let exe: [String: String] = [
        "rclone": "Drive upload (rclone)",
        "ffmpeg": "ffmpeg (video and sound)",
        "ffprobe": "ffprobe (file check)",
        "yt-dlp": "Download (yt-dlp)",
        "windowserver": "Screen drawing (WindowServer)",
        "coreaudiod": "Sound system (coreaudiod)",
        "kernel_task": "Mac system (kernel_task)",
        "mds": "Spotlight search", "mds_stores": "Spotlight search", "mdworker_shared": "Spotlight search",
        "mdworker": "Spotlight search",
        "backupd": "Time Machine",
        "tailscaled": "Tailscale",
        "hidd": "Keyboard and mouse (hidd)",
        "bluetoothd": "Bluetooth",
        "launchd": "Mac system (launchd)",
        "swift-frontend": "Swift compiler", "swiftc": "Swift compiler",
        "gh": "GitHub (gh)", "curl": "Download (curl)",
        "ssh": "ssh (cloud connection)", "scp": "Copy to the cloud (scp)", "rsync": "Copy (rsync)",
    ]
    /// executables that are only a carrier: the script they run is the name
    static let interpreters: [String] = ["python", "node", "ruby", "perl", "bash", "sh", "zsh", "deno", "bun", "java"]
    /// who (exe or app name, lower case) runs with one of these arguments -> name
    static let withArgs: [(who: String, args: [String], name: String)] = [
        ("blender", ["-b", "--background"], "Blender render"),
    ]
    /// script file name -> name (otherwise "<script> (python)")
    static let scripts: [String: String] = [:]
}
