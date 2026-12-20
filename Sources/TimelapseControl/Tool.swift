import Foundation

/// What assistants can do. The helper lists these without starting the app.
public struct Tool {
    public var name: String
    var title: String
    var description: String
    var properties: [String: [String: Any]] = [:]
    var required: [String] = []
    var readOnly = false

    var schema: [String: Any] { ["type": "object", "properties": properties, "required": required, "additionalProperties": false] }
    var listing: [String: Any] {
        ["name": name, "title": title, "description": description, "inputSchema": schema,
         "annotations": ["title": title, "readOnlyHint": readOnly, "destructiveHint": false, "openWorldHint": false]]
    }

    /// The choices an argument allows.
    public func options(_ property: String) -> [String] { properties[property]?["enum"] as? [String] ?? [] }

    private static func number(_ text: String, _ low: Double, _ high: Double) -> [String: Any] { ["type": "number", "description": text, "minimum": low, "maximum": high] }
    private static func flag(_ text: String) -> [String: Any] { ["type": "boolean", "description": text] }
    private static func string(_ text: String) -> [String: Any] { ["type": "string", "description": text] }
    private static func choice(_ text: String, _ options: [String]) -> [String: Any] { ["type": "string", "description": text, "enum": options] }
    private static func object(_ text: String, _ p: [String: [String: Any]]) -> [String: Any] { ["type": "object", "description": text, "properties": p, "additionalProperties": false] }
    private static func frame(_ text: String) -> [String: Any] {
        ["description": text + " A frame number counted from 1, or a file name.", "anyOf": [["type": "integer"], ["type": "string"]]]
    }
    private static let crop: [String: [String: Any]] = [
        "x": number("Left edge, as a fraction of the photo's width.", 0, 1), "y": number("Top edge, as a fraction of the photo's height.", 0, 1),
        "width": number("Width as a fraction of the photo's. The height follows from the video's shape.", 0.05, 1)]

    public static let all: [Tool] = [
        Tool(name: "get_status", title: "Get status",
             description: "The open project, its settings and keyframes, problems found in the folder, and progress of brightness measuring and export. Use wait_seconds to wait for running work instead of asking repeatedly.",
             properties: ["wait_seconds": number("Wait up to this long for measuring or an export to finish.", 0, 50)], readOnly: true),
        Tool(name: "list_projects", title: "List projects", description: "Projects the app remembers, most recent first.", readOnly: true),
        Tool(name: "open_folder", title: "Open a folder of photos",
             description: "Opens a folder of exported JPEG, TIFF, HEIC or PNG photos, replacing what is open in the app (that is saved first). Makes a project, or reopens the folder's existing one. Brightness measuring then runs in the background.",
             properties: ["path": string("Full path of the folder."), "leave_out_duplicates": flag("For a new project, leave out photos identical to the one before. Default true.")], required: ["path"]),
        Tool(name: "open_project", title: "Open a project", description: "Opens a project from list_projects, replacing what is open in the app (that is saved first).",
             properties: ["project": string("The project's id or name.")], required: ["project"]),
        Tool(name: "check_sequence", title: "Check the sequence for jumps",
             description: "Looks for flicker and sudden changes: brightness jumps before and after the app's corrections, colour jumps (which deflicker can't fix), missing shots, duplicates and unreadable photos. Sizes are in EV. Many jumps usually mean the Lightroom edits differ between photos.",
             readOnly: true),
        Tool(name: "get_frame", title: "Look at a frame", description: "A picture of one frame, as it will look in the video or as the original photo. Doesn't move the playhead in the app.",
             properties: ["frame": frame("Which frame."), "original": flag("Show the whole photo without corrections, ramp or pan. Default false.")], required: ["frame"], readOnly: true),
        Tool(name: "update_settings", title: "Change settings", description: "Changes only what is given, as one undo step.",
             properties: [
                "deflicker": object("Evens out brightness between frames.", [
                    "enabled": flag("On or off."), "strength": number("0 leaves the flicker, 1 removes the most.", 0, 1),
                    "window": ["type": "integer", "description": "How many frames to smooth over. Odd.", "minimum": 3.0, "maximum": 151.0] ]),
                "pan": object("A slow move or zoom between two crops.", [
                    "enabled": flag("On or off."), "start": object("Crop at the first frame.", crop), "end": object("Crop at the last frame.", crop),
                    "easing": choice("How the move starts and stops.", ["linear", "easeIn", "easeOut", "easeInOut"])]),
                "size": choice("Video size.", ["1080p", "4K UHD", "5K", "6K", "8K UHD", "DCI 4K", "Vertical 1080", "Vertical 4K", "Portrait 4:5", "Square"]),
                "codec": choice("Video format.", ["hevc10", "h264", "proRes422HQ", "proRes4444"]),
                "fps": ["type": "integer", "description": "Frames per second.", "enum": [24, 25, 30, 60]],
                "first_frame": frame("Where the video starts."), "last_frame": frame("Where the video ends."),
                "leave_out": ["type": "array", "items": ["type": "string"], "description": "File names to leave out of the sequence. The files are not touched."],
                "put_back": ["type": "array", "items": ["type": "string"], "description": "File names to put back after leaving them out."]]),
        Tool(name: "set_keyframe", title: "Set a keyframe",
             description: "Adds or changes an exposure and white balance keyframe. Values blend between keyframes. Anything not given keeps its value, or for a new keyframe, the look already at that frame.",
             properties: ["frame": frame("Which frame."), "exposure": number("In EV.", -4, 4), "temperature": number("In kelvin. 6500 is neutral.", 3000, 10000),
                          "tint": number("Negative is greener, positive more magenta.", -50, 50), "curve": choice("Shape of the blend to the next keyframe.", ["linear", "ease", "smooth"])], required: ["frame"]),
        Tool(name: "remove_keyframe", title: "Remove a keyframe", description: "Removes the keyframe at a frame. Can be undone.", properties: ["frame": frame("Which frame.")], required: ["frame"]),
        Tool(name: "undo", title: "Undo", description: "Undoes the last change in the app, whether the user or an assistant made it."),
        Tool(name: "redo", title: "Redo", description: "Redoes the last undone change."),
        Tool(name: "export_video", title: "Export the video",
             description: "Starts exporting with the current settings and returns at once. Follow it with get_status. Never replaces an existing file.",
             properties: ["name": string("File name without extension. Default: the project's name, numbered if taken."), "folder": string("Full path of the folder to save in. Default: the one last used in the app.")]),
        Tool(name: "cancel_export", title: "Cancel the export", description: "Stops the running export and deletes the unfinished video. Only use this when the user asks."),
    ]
}
