import Foundation

/// The images shipped with the app.
public enum Artwork {
    /// The concrete room behind the main window (`scripts/render-room.py`).
    /// In the assembled app it is in the main bundle; otherwise, in the package's bundle.
    public static var room: URL? { image("room") }

    /// The same room in daylight, behind the window when the Mac is in light appearance
    /// (`scripts/render-room.py --light`).
    public static var roomLight: URL? { image("room-light") }

    private static func image(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "jpg") ?? Bundle.module.url(forResource: name, withExtension: "jpg")
    }
}
