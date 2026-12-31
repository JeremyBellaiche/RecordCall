import Foundation

/// Les images embarquées avec l'app.
public enum Artwork {
    /// La pièce en béton derrière la fenêtre principale (`scripts/render-room.py`).
    /// Dans l'app assemblée elle est dans le bundle principal ; sinon, dans celui du paquet.
    public static var room: URL? {
        Bundle.main.url(forResource: "room", withExtension: "jpg") ?? Bundle.module.url(forResource: "room", withExtension: "jpg")
    }
}
