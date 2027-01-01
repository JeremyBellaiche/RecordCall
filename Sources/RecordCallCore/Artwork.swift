import Foundation

/// The images shipped with the app.
public enum Artwork {
    /// The concrete room behind the main window (`scripts/render-room.py`).
    /// In the assembled app it is in the main bundle; otherwise, in the package's bundle.
    public static var room: URL? {
        Bundle.main.url(forResource: "room", withExtension: "jpg") ?? Bundle.module.url(forResource: "room", withExtension: "jpg")
    }
}
